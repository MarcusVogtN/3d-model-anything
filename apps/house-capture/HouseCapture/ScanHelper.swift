import ARKit
import RoomPlan
import SceneKit
import SwiftUI

/// Camera speed from consecutive ARFrame poses, smoothed over ~0.3 s
struct MotionMeter {
  /// "Move slower" above these
  static let maxAngular: Float = 60 * .pi / 180 // rad/s
  static let maxLinear: Float = 0.6 // m/s
  static let smoothing: Double = 0.3 // s
  private(set) var angular: Float = 0
  private(set) var linear: Float = 0
  private var last: (time: TimeInterval, transform: simd_float4x4)?

  var tooFast: Bool { angular > Self.maxAngular || linear > Self.maxLinear }

  mutating func update(time: TimeInterval, transform: simd_float4x4) {
    let previous = last
    last = (time, transform)
    guard let previous else { return }
    let dt = time - previous.time
    guard dt > 0 else { return }
    guard dt < 0.5 else { // a gap (pause, lost frames): start over
      angular = 0
      linear = 0
      return
    }
    let q0 = simd_quatf(previous.transform), q1 = simd_quatf(transform)
    let dq = q0.inverse * q1
    let angle: Float = 2 * acos(min(1, abs(dq.real)))
    let moved: Float = simd_distance(previous.transform.columns.3, transform.columns.3)
    let a = Float(1 - exp(-dt / Self.smoothing))
    let w = angle / Float(dt), v = moved / Float(dt)
    angular += (w - angular) * a
    linear += (v - linear) * a
  }
}

/// Light thresholds (checked every ~0.5 s)
enum LightCheck {
  static let interval: TimeInterval = 0.5
  /// too dark: ambient intensity under this (lumen-ish, 1000 = well lit) ...
  static let darkAmbient: Float = 250
  /// ... or the camera ISO over this, for darkHold seconds
  static let darkISO: Float = 800
  static let darkHold: TimeInterval = 2
  /// glare: more than glareFraction of the luma samples at or above glareLuma
  static let glareLuma: UInt8 = 250
  static let glareFraction: Float = 0.08
  static let lumaStep = 12

  /// fraction of sampled Y (luma) pixels at or above glareLuma
  static func brightFraction(_ image: CVPixelBuffer) -> Float {
    guard CVPixelBufferGetPlaneCount(image) >= 1 else { return 0 }
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return 0 }
    let w = CVPixelBufferGetWidthOfPlane(image, 0), h = CVPixelBufferGetHeightOfPlane(image, 0)
    let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
    var total = 0, bright = 0
    var y = lumaStep / 2
    while y < h {
      let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
      var x = lumaStep / 2
      while x < w {
        total += 1
        if line[x] >= glareLuma { bright += 1 }
        x += lumaStep
      }
      y += lumaStep
    }
    return total > 0 ? Float(bright) / Float(total) : 0
  }
}

/// One depth frame, subsampled (every HardAreas.pixelStep pixel), for the helper queue
struct HelperDepth {
  var depth: [Float32]
  var confidence: [UInt8]
  var width: Int
  var height: Int
  var step: Int
  /// intrinsics at the depth map's full resolution
  var fx: Float, fy: Float, cx: Float, cy: Float
  var transform: simd_float4x4

  static func sample(_ frame: ARFrame) -> HelperDepth? {
    guard let sd = frame.sceneDepth, let conf = sd.confidenceMap else { return nil }
    let depth = sd.depthMap
    CVPixelBufferLockBaseAddress(depth, .readOnly)
    CVPixelBufferLockBaseAddress(conf, .readOnly)
    defer {
      CVPixelBufferUnlockBaseAddress(conf, .readOnly)
      CVPixelBufferUnlockBaseAddress(depth, .readOnly)
    }
    let w = CVPixelBufferGetWidth(depth), h = CVPixelBufferGetHeight(depth)
    guard CVPixelBufferGetWidth(conf) == w, CVPixelBufferGetHeight(conf) == h,
          let db = CVPixelBufferGetBaseAddress(depth), let cb = CVPixelBufferGetBaseAddress(conf) else { return nil }
    let dRow = CVPixelBufferGetBytesPerRow(depth), cRow = CVPixelBufferGetBytesPerRow(conf)
    let step = HardAreas.pixelStep
    let sw = w / step, sh = h / step
    var d = [Float32](), c = [UInt8]()
    d.reserveCapacity(sw * sh)
    c.reserveCapacity(sw * sh)
    for j in 0..<sh {
      let drow = db.advanced(by: j * step * dRow).assumingMemoryBound(to: Float32.self)
      let crow = cb.advanced(by: j * step * cRow).assumingMemoryBound(to: UInt8.self)
      for i in 0..<sw {
        d.append(drow[i * step])
        c.append(crow[i * step])
      }
    }
    let scale = Float(w) / Float(frame.camera.imageResolution.width)
    let k = frame.camera.intrinsics
    return HelperDepth(
      depth: d, confidence: c, width: sw, height: sh, step: step,
      fx: k.columns.0.x * scale, fy: k.columns.1.y * scale, cx: k.columns.2.x * scale, cy: k.columns.2.y * scale,
      transform: frame.camera.transform)
  }
}

/// The hard-area voxels and clusters, on their own serial queue (all state queue-only)
final class HardAreaWorker: @unchecked Sendable {
  struct Overlay {
    var positions: Data
    var colors: Data
    var indices: Data
    var vertexCount: Int
    var triangleCount: Int
  }
  struct Result {
    var generation: Int
    var clusters: [HardAreas.Cluster]
    var floorY: Float?
    var objects: [ObjectCheck.Result]
    /// the running pull-it-out pass
    var pass: ObjectCheck.Pass?
    var overlay: Overlay?
  }

  private let queue = DispatchQueue(label: "scan-helper", qos: .utility)
  private let lock = NSLock()
  private var _depthBusy = false
  private var _refreshBusy = false

  private var generation = 0
  private var grid = HardAreas.Grid()
  private var walls: [HardAreas.Wall] = []
  private var outline: [SIMD2<Float>] = []
  private var roomFloor: Float?
  private var floorGuess: Float = .infinity
  private var photos: [HardAreas.View] = []
  private var obstacles: Set<HardAreas.Cell> = []
  /// tall mesh only (ObjectCheck.orbitObstacleMinHeight..): blocks a walk-around
  private var tallObstacles: Set<HardAreas.Cell> = []
  private var items: [ObjectCheck.Item] = []
  private var pass: ObjectCheck.Pass?
  /// finished or cancelled passes, and pull-outs the user skipped
  private var passes: [UUID: ObjectCheck.Pass] = [:]
  private var skipped: Set<UUID> = []

  /// most voxels drawn in the AR view
  static let maxDrawnVoxels = 3000
  /// object rings: distance out from the box edge, width, gap between arcs (rad), pieces per arc
  static let ringOffset: Float = 0.3
  static let ringWidth: Float = 0.08
  static let ringGap: Float = 0.06
  static let ringSteps = 6

  var depthBusy: Bool { lock.withLock { _depthBusy } }

  func reset(generation g: Int) {
    queue.async {
      self.generation = g
      self.grid = HardAreas.Grid()
      self.walls = []
      self.outline = []
      self.roomFloor = nil
      self.floorGuess = .infinity
      self.photos = []
      self.obstacles = []
      self.tallObstacles = []
      self.items = []
      self.pass = nil
      self.passes = [:]
      self.skipped = []
    }
  }

  func setRoom(walls: [HardAreas.Wall], outline: [SIMD2<Float>], floorY: Float?, items: [ObjectCheck.Item]) {
    queue.async {
      self.items = items
      self.walls = walls
      self.outline = outline
      self.roomFloor = floorY
    }
  }

  func addPhoto(_ v: HardAreas.View) {
    queue.async {
      self.photos.append(v)
      if self.pass?.stage == .walk { self.pass?.views.append(v) }
    }
  }

  /// Start "pull it out" for an object of the live room
  func startPass(id: UUID) {
    queue.async {
      guard self.pass == nil, let item = self.items.first(where: { $0.id == id }) else { return }
      self.skipped.remove(id)
      self.pass = ObjectCheck.Pass(item: item)
    }
  }

  /// The pass buttons: on to a stage by hand ("It's out", "Done", "It's back", "Cancel")
  func setPassStage(_ stage: ObjectCheck.PassStage) {
    queue.async {
      guard var p = self.pass else { return }
      p.stage = stage
      self.storePass(p)
    }
  }

  func skipPullOut(id: UUID) {
    queue.async { self.skipped.insert(id) }
  }

  func setObstacles(_ cells: Set<HardAreas.Cell>) {
    queue.async { self.obstacles = cells }
  }

  func setTallObstacles(_ cells: Set<HardAreas.Cell>) {
    queue.async { self.tallObstacles = cells }
  }

  /// false (frame dropped) while the previous frame is still being integrated
  @discardableResult
  func add(_ frame: HelperDepth) -> Bool {
    let accepted = lock.withLock { () -> Bool in
      if _depthBusy { return false }
      _depthBusy = true
      return true
    }
    guard accepted else { return false }
    queue.async {
      self.integrate(frame)
      self.lock.withLock { self._depthBusy = false }
    }
    return true
  }

  /// Recompute clusters + angles (+ the overlay); skipped while a refresh is still running
  func refresh(done: @escaping (Result) -> Void) {
    let accepted = lock.withLock { () -> Bool in
      if _refreshBusy { return false }
      _refreshBusy = true
      return true
    }
    guard accepted else { return }
    queue.async {
      let (clusters, keys) = self.compute()
      self.updatePass()
      let objects = self.computeObjects()
      let overlay = Self.overlay(clusters: clusters, keys: keys, objects: objects, pass: self.pass, floorY: self.floorY)
      let result = Result(generation: self.generation, clusters: clusters, floorY: self.floorY, objects: objects, pass: self.pass, overlay: overlay)
      self.lock.withLock { self._refreshBusy = false }
      done(result)
    }
  }

  /// Writes helper/hard_areas.json (same content to every URL); done(true) when all were written
  func export(room: Int, warnings: HardAreas.File.Warnings, to urls: [URL], done: @escaping (Bool) -> Void) {
    queue.async {
      let (clusters, _) = self.compute()
      let file = HardAreas.file(room: room, clusters: clusters, warnings: warnings)
      let e = JSONEncoder()
      e.outputFormatting = [.prettyPrinted, .sortedKeys]
      var ok = false
      if let data = try? e.encode(file) {
        ok = true
        for url in urls {
          do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
          } catch {
            ok = false
          }
        }
      }
      done(ok)
    }
  }

  /// Writes helper/room-N-objects.json (the object check); done(true) when written
  func exportObjects(room: Int, to url: URL, done: @escaping (Bool) -> Void) {
    queue.async {
      let file = ObjectCheck.file(room: room, results: self.computeObjects())
      let e = JSONEncoder()
      e.outputFormatting = [.prettyPrinted, .sortedKeys]
      guard let data = try? e.encode(file) else { return done(false) }
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        done(true)
      } catch {
        done(false)
      }
    }
  }

  // MARK: queue only

  private var floorY: Float? {
    if let roomFloor { return roomFloor }
    return floorGuess.isFinite ? floorGuess : nil
  }

  private func integrate(_ f: HelperDepth) {
    var heights: [Float] = []
    heights.reserveCapacity(f.depth.count / 8 + 1)
    let t = f.transform
    for j in 0..<f.height {
      let v = Float(j * f.step) + 0.5
      let yFactor = -(v - f.cy) / f.fy
      for i in 0..<f.width {
        let index = j * f.width + i
        let z = f.depth[index]
        guard z.isFinite, z >= HardAreas.minDepth, z <= HardAreas.maxDepth else { continue }
        let u = Float(i * f.step) + 0.5
        let xc = (u - f.cx) / f.fx * z
        let yc = yFactor * z
        let world = t * SIMD4<Float>(xc, yc, -z, 1)
        let p = SIMD3<Float>(world.x, world.y, world.z)
        // ARConfidenceLevel: 0 low, 1 medium, 2 high; low/medium = unsure
        grid.add(p, unsure: f.confidence[index] < 2)
        if index % 8 == 0 { heights.append(p.y) }
      }
    }
    // no RoomPlan floor yet: the lowest few percent of what the depth sees
    if heights.count > 200 {
      heights.sort()
      floorGuess = min(floorGuess, heights[heights.count / 50])
    }
  }

  private func compute() -> ([HardAreas.Cluster], [[HardAreas.Key]]) {
    let floor = floorY
    let keys = grid.hardKeys(walls: walls, floorY: floor)
    let groups = HardAreas.components(keys)
    var clusters: [HardAreas.Cluster] = []
    clusters.reserveCapacity(groups.count)
    for g in groups {
      var c = HardAreas.cluster(g)
      let reachable = HardAreas.reachability(c.center, outline: outline, obstacles: obstacles)
      c.angles = HardAreas.observe(c, photos: photos, floorY: floor, reachable: reachable)
      c.status = HardAreas.status(c, c.angles, floorY: floor)
      clusters.append(c)
    }
    return (clusters, groups)
  }

  /// a running pass follows its object, checks the walk-around photos and moves on by itself
  private func updatePass() {
    guard var p = pass else { return }
    if let now = ObjectCheck.track(p, items: items) {
      p.current = now
      p.moved = ObjectCheck.centreDistance(now, p.home)
    }
    if p.stage == .walk || p.status != nil {
      let reachable = ObjectCheck.reachability(p.current, outline: outline, obstacles: tallObstacles)
      p.status = ObjectCheck.status(p.current, need: .orbit, views: p.views, floorY: floorY, reachable: reachable, detail: true)
    }
    p.stage = ObjectCheck.advance(p)
    storePass(p)
  }

  private func storePass(_ p: ObjectCheck.Pass) {
    if p.stage == .done || p.stage == .cancelled {
      passes[p.id] = p
      pass = nil
    } else {
      pass = p
    }
  }

  private func computeObjects() -> [ObjectCheck.Result] {
    let floor = floorY
    let boxes = items.map { ObjectCheck.Box(transform: $0.transform, dimensions: $0.dimensions) }
    var out: [ObjectCheck.Result] = []
    out.reserveCapacity(items.count)
    for (n, item) in items.enumerated() {
      let box = boxes[n]
      // during a pass the moved object (maybe under a new RoomPlan id) is the pass's, not a new thing
      if let p = pass, item.id != p.id, ObjectCheck.centreDistance(box, p.current) < 0.05 { continue }
      let unsure = ObjectCheck.unsure(box, grid: grid)
      var r = ObjectCheck.Result(item: item, box: box, unsure: unsure, status: nil)
      var others = boxes
      others.remove(at: n)
      let pull = ObjectCheck.pullOut(item, unsure: unsure, box: box, others: others)
      r.pullOut = pull.ask && !skipped.contains(item.id)
      r.blocked = pull.blocked
      r.pass = pass?.id == item.id ? pass : passes[item.id]
      if let need = ObjectCheck.need(item, unsure: unsure) {
        let cells = need == .orbit ? tallObstacles : obstacles
        let reachable = ObjectCheck.reachability(box, outline: outline, obstacles: cells)
        let detail = ObjectCheck.needsDetail(need, unsure: unsure)
        r.status = ObjectCheck.status(box, need: need, views: photos, floorY: floor, reachable: reachable, detail: detail)
      }
      if let done = passes[item.id], done.stage == .done { // its walk-around happened in the pass
        r.status?.done = true
        r.status?.missing = []
      }
      out.append(r)
    }
    return out
  }

  /// translucent cubes: purple = hard, green = cluster done; object rings on the floor:
  /// one arc per side, green = photographed, orange = still needed, grey = can't be reached
  private static func overlay(clusters: [HardAreas.Cluster], keys: [[HardAreas.Key]], objects: [ObjectCheck.Result], pass: ObjectCheck.Pass?, floorY: Float?) -> Overlay? {
    var positions: [Float] = []
    var colors: [Float] = []
    var indices: [UInt32] = []
    let half: Float = HardAreas.voxelSize * 0.4
    let corners: [SIMD3<Float>] = [
      SIMD3(-1, -1, -1), SIMD3(1, -1, -1), SIMD3(1, 1, -1), SIMD3(-1, 1, -1),
      SIMD3(-1, -1, 1), SIMD3(1, -1, 1), SIMD3(1, 1, 1), SIMD3(-1, 1, 1),
    ]
    let faces: [UInt32] = [
      0, 2, 1, 0, 3, 2, // -z
      4, 5, 6, 4, 6, 7, // +z
      0, 1, 5, 0, 5, 4, // -y
      3, 7, 6, 3, 6, 2, // +y
      0, 4, 7, 0, 7, 3, // -x
      1, 2, 6, 1, 6, 5, // +x
    ]
    let purple: [Float] = [1.0, 0.69, 0.13, 1] // "look here" is amber now
    let green: [Float] = [0.24, 0.86, 0.59, 1]
    var drawn = 0
    for (n, group) in keys.enumerated() where n < clusters.count {
      let color = clusters[n].status.done ? green : purple
      for k in group {
        guard drawn < maxDrawnVoxels else { break }
        drawn += 1
        let c = HardAreas.center(k)
        let first = UInt32(positions.count / 3)
        for corner in corners {
          let p = c + corner * half
          positions.append(contentsOf: [p.x, p.y, p.z])
          colors.append(contentsOf: color)
        }
        for f in faces { indices.append(first + f) }
      }
    }
    let orange: [Float] = [1.0, 0.69, 0.13, 1]
    let grey: [Float] = [0.6, 0.6, 0.6, 0.5]
    let blue: [Float] = [1.0, 1.0, 1.0, 1] // the "put it back here" ring is white
    func ring(_ box: ObjectCheck.Box, _ color: (Int) -> [Float]) {
      let y: Float = (floorY ?? box.bottom) + 0.02
      for sector in 0..<ObjectCheck.sectorCount {
        let c = color(sector)
        let mid = HardAreas.sectorDirection(sector)
        let midAngle: Float = atan2(mid.y, mid.x)
        let halfArc: Float = Float.pi / Float(ObjectCheck.sectorCount) - ringGap
        let a0: Float = midAngle - halfArc
        let step: Float = 2 * halfArc / Float(ringSteps)
        for k in 0..<ringSteps {
          let first = UInt32(positions.count / 3)
          let start: Float = a0 + step * Float(k)
          for a in [start, start + step] {
            let d = SIMD2<Float>(cos(a), sin(a))
            let r: Float = box.edgeDistance(d) + ringOffset
            for wd in [r - ringWidth / 2, r + ringWidth / 2] {
              let px: Float = box.center.x + d.x * wd
              let pz: Float = box.center.z + d.y * wd
              positions.append(contentsOf: [px, y, pz])
              colors.append(contentsOf: c)
            }
          }
          // quad: inner0 outer0 inner1 outer1
          indices.append(contentsOf: [first, first + 1, first + 3, first, first + 3, first + 2])
          drawn += 1
        }
      }
    }
    for o in objects where o.item.id != pass?.id {
      guard let s = o.status else { continue }
      ring(o.box) { sector in s.full(sector) || s.done ? green : (s.reachable[sector] ? orange : grey) }
    }
    if let p = pass {
      switch p.stage {
      case .walk:
        let s = p.status
        ring(p.current) { sector in
          guard let s else { return orange }
          return s.full(sector) || s.done ? green : (s.reachable[sector] ? orange : grey)
        }
      case .putBack:
        ring(p.home) { _ in blue } // where it goes back
      default:
        ring(p.current) { _ in orange }
      }
    }
    guard drawn > 0 else { return nil }
    return Overlay(
      positions: positions.withUnsafeBufferPointer { Data(buffer: $0) },
      colors: colors.withUnsafeBufferPointer { Data(buffer: $0) },
      indices: indices.withUnsafeBufferPointer { Data(buffer: $0) },
      vertexCount: positions.count / 3,
      triangleCount: indices.count / 3)
  }
}

/// Live scan helper: hard areas (+ their angle checklist), "Move slower" and light warnings.
/// Guidance only: it never blocks saving (same policy as CaptureQuality). Heavy work runs on
/// HardAreaWorker's queue, and it backs off with CaptureBudget.
@MainActor
final class ScanHelper: ObservableObject {
  struct Chip: Equatable {
    var title: String
    var detail: String
  }
  struct Warning: Hashable {
    var text: String
    var icon: String
  }
  /// The one hint the HUD shows
  struct Hint: Equatable {
    var text: String
    var icon: String
    /// orange warning capsule (true) or purple hard-spot chip (false)
    var warning: Bool
  }

  @Published private(set) var chip: Chip?
  @Published private(set) var moveSlower = false
  @Published private(set) var tooDark = false
  @Published private(set) var glare = false
  @Published private(set) var hardSpots = 0
  @Published private(set) var doneSpots = 0
  /// "Show me": guiding to the nearest spot that isn't done
  @Published private(set) var guiding = false
  /// guide marker: on-screen point of the spot (view points), or the edge direction when off-screen
  @Published private(set) var guidePoint: CGPoint?
  @Published private(set) var guideAngle: Double?
  @Published private(set) var startTip = false
  /// objects (bed, chair, ...) that still need photos, by name
  @Published private(set) var openObjectNames: [String] = []
  /// movable things hidden by other furniture: the finish sheet asks to pull them out, one at a time
  struct PullOut: Identifiable, Equatable {
    var id: UUID
    var name: String
  }
  @Published private(set) var pullOuts: [PullOut] = []
  /// the running "pull it out" pass, for the pass card
  struct PassInfo: Equatable {
    var name: String
    var stage: ObjectCheck.PassStage
  }
  @Published private(set) var pass: PassInfo?
  private var passState: ObjectCheck.Pass?
  var openObjects: Int { openObjectNames.count }
  /// called once when guiding and every hard spot turned green
  var onAllDone: (() -> Void)?
  var openSpots: Int { max(0, hardSpots - doneSpots) }
  /// finishing with less photo detail than this offers "Show me" too
  static let finishGapPercent = 70
  private(set) var slowSeconds: Double = 0
  private(set) var darkSeconds: Double = 0
  private(set) var glareSeconds: Double = 0

  /// One instruction at a time, by priority: too dark > move slower > bright window > hard spot.
  /// (Tracking problems are shown by the capture screen instead of any hint; nil = the app's own hint.)
  var hint: Hint? {
    if startTip { return Hint(text: ScanHelperText.startDark, icon: "lightbulb.fill", warning: true) }
    if tooDark { return Hint(text: ScanHelperText.tooDark, icon: "lightbulb.fill", warning: true) }
    if moveSlower { return Hint(text: ScanHelperText.moveSlower, icon: "tortoise.fill", warning: true) }
    if glare { return Hint(text: ScanHelperText.glare, icon: "sun.max.fill", warning: true) }
    if let chip { return Hint(text: chip.title, icon: "cube.transparent.fill", warning: false) }
    return nil
  }

  let node = SCNNode()
  private let worker = HardAreaWorker()
  private let material: SCNMaterial = {
    let m = SCNMaterial()
    m.lightingModel = .constant
    m.diffuse.contents = UIColor.white // vertex colours carry amber / green
    m.transparency = 0.6
    m.blendMode = .alpha
    m.isDoubleSided = true
    m.readsFromDepthBuffer = true
    m.writesToDepthBuffer = false
    return m
  }()
  private var clusters: [HardAreas.Cluster] = []
  private var objects: [ObjectCheck.Result] = []
  private var floorY: Float?
  private var generation = 0
  private var motion = MotionMeter()
  private var lastTick: TimeInterval?
  private var lastDepth: TimeInterval = 0
  private var lastRefresh: TimeInterval = 0
  private var lastObstacles: TimeInterval = 0
  private var lastLight: TimeInterval = 0
  private var lastChip: TimeInterval = 0
  private var lastHaptic: TimeInterval = -.infinity
  private var lastRoomUpdate: TimeInterval = 0
  private var darkSince: TimeInterval?
  private let haptic = UIImpactFeedbackGenerator(style: .light)
  private weak var view: ARSCNView?
  private var roomStartedAt: TimeInterval?
  private var startTipShown = false
  private var startTipUntil: TimeInterval = 0
  private var lastGuide: TimeInterval = 0
  private var guideHadSpots = false
  /// the start check looks for darkness this long after a room starts (s)
  private static let startCheckSeconds: TimeInterval = 6
  private static let startTipSeconds: TimeInterval = 4

  /// the chip only shows for clusters inside this half-angle of the view
  private static let chipHalfAngle: Float = 35 * .pi / 180

  init() {
    node.renderingOrder = 6
  }

  func attach(to view: ARSCNView) {
    self.view = view
    if node.parent == nil { view.scene.rootNode.addChildNode(node) }
  }

  /// A new room: forget the last room's voxels, photos and warning times
  func startRoom() {
    generation += 1
    worker.reset(generation: generation)
    clusters = []
    objects = []
    openObjectNames = []
    pullOuts = []
    pass = nil
    passState = nil
    floorY = nil
    chip = nil
    moveSlower = false
    tooDark = false
    glare = false
    hardSpots = 0
    doneSpots = 0
    slowSeconds = 0
    darkSeconds = 0
    glareSeconds = 0
    motion = MotionMeter()
    lastTick = nil
    darkSince = nil
    lastRoomUpdate = 0
    node.geometry = nil
    roomStartedAt = nil
    startTipShown = false
    startTip = false
    stopGuide()
  }

  /// "Show me": guide to the nearest spot that isn't done, until all are green
  func startGuide() {
    guiding = true
    guideHadSpots = openSpots > 0 || openObjects > 0
    lastChip = 0
  }

  func stopGuide() {
    guiding = false
    guideHadSpots = false
    guidePoint = nil
    guideAngle = nil
  }

  // MARK: pull it out

  func startPass(_ id: UUID) {
    stopGuide()
    worker.startPass(id: id)
    lastRefresh = 0
    lastChip = 0
  }

  /// the pass card's main button: "It's out" → walk, "Done" → put back, "It's back" → done
  func passNext() {
    guard let stage = passState?.stage else { return }
    let next: ObjectCheck.PassStage
    switch stage {
    case .pullOut: next = .walk
    case .walk: next = .putBack
    default: next = .done
    }
    worker.setPassStage(next)
    lastRefresh = 0
    lastChip = 0
  }

  func cancelPass() {
    worker.setPassStage(.cancelled)
    lastRefresh = 0
    lastChip = 0
  }

  func skipPullOut(_ id: UUID) {
    worker.skipPullOut(id: id)
    pullOuts.removeAll { $0.id == id }
  }

  /// photos taken during a pass are tagged with the object and the stage
  var photoTag: (object: String, stage: String)? {
    guard let p = passState else { return nil }
    return (p.id.uuidString, p.stage.rawValue)
  }

  /// RoomPlan's live room (throttled): walls to ignore, the outline for reachability, the floor
  func setRoom(_ room: CapturedRoom?) {
    let now = CACurrentMediaTime()
    guard now - lastRoomUpdate > 2 else { return }
    lastRoomUpdate = now
    guard let room else { return }
    let walls = room.walls.map { HardAreas.Wall(transform: $0.transform, width: $0.dimensions.x, height: $0.dimensions.y) }
    let (outline, floor, _) = CoverageEngine.bounds(for: room)
    let items = room.objects.map(Self.item)
    worker.setRoom(walls: walls, outline: outline, floorY: floor > -9 ? floor : nil, items: items)
  }

  /// RoomPlan object → check item; category + attributes come from its JSON ({"chair":{}}, {"ChairArmType":"missing"})
  private static func item(_ o: CapturedRoom.Object) -> ObjectCheck.Item {
    var category = "\(o.category)"
    var attributes: [String: String] = [:]
    if let data = try? JSONEncoder().encode(o),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      if let c = json["category"] as? [String: Any], let key = c.keys.first { category = key }
      if let a = json["attributes"] as? [String: String] { attributes = a }
    }
    return ObjectCheck.Item(id: o.identifier, category: category, attributes: attributes, transform: o.transform, dimensions: o.dimensions)
  }

  /// A photo (auto or manual) was saved
  func photoSaved(position: SIMD3<Float>, forward: SIMD3<Float>, manual: Bool) {
    worker.addPhoto(HardAreas.View(position: position, forward: forward, manual: manual))
  }

  /// Every new ARFrame while scanning and capturing
  func tick(_ frame: ARFrame, budget: CaptureBudget, engine: CoverageEngine, iso: () -> Float?) {
    let ts = frame.timestamp
    if roomStartedAt == nil { roomStartedAt = ts }
    if startTip, ts >= startTipUntil { startTip = false }
    let dt = lastTick.map { min(0.1, max(0, ts - $0)) } ?? 0
    lastTick = ts

    motion.update(time: ts, transform: frame.camera.transform)
    let fast = motion.tooFast
    if fast != moveSlower { moveSlower = fast }
    if fast {
      slowSeconds += dt
      if ts - lastHaptic >= 3 {
        lastHaptic = ts
        haptic.impactOccurred()
      }
    }
    if tooDark { darkSeconds += dt }
    if glare { glareSeconds += dt }
    if ts - lastLight >= LightCheck.interval {
      lastLight = ts
      updateLight(frame, iso: iso())
    }

    guard !budget.critical else { return } // hot phone: warnings only
    if ts - lastDepth >= max(0.2, budget.depthInterval), !worker.depthBusy, let sample = HelperDepth.sample(frame) {
      if worker.add(sample) { lastDepth = ts }
    }
    if ts - lastRefresh >= (budget.constrained ? 2 : 1) {
      lastRefresh = ts
      worker.refresh { [weak self] result in
        Task { @MainActor in self?.apply(result) }
      }
    }
    if !clusters.isEmpty || !objects.isEmpty || passState != nil, let floor = floorY, ts - lastObstacles >= (budget.constrained ? 6 : 3) {
      lastObstacles = ts
      let worker = worker
      let top = floor + HardAreas.obstacleMaxHeight
      engine.occupiedCells(minY: floor + HardAreas.obstacleMinHeight, maxY: top, cell: HardAreas.obstacleCell) { cells in
        worker.setObstacles(cells)
      }
      if !objects.isEmpty || passState != nil {
        engine.occupiedCells(minY: floor + ObjectCheck.orbitObstacleMinHeight, maxY: top, cell: HardAreas.obstacleCell) { cells in
          worker.setTallObstacles(cells)
        }
      }
    }
    if ts - lastChip >= 0.5 {
      lastChip = ts
      updateChip(frame.camera.transform)
    }
    if guiding, ts - lastGuide >= 0.1 {
      lastGuide = ts
      updateGuideMarker(frame.camera.transform)
    }
  }

  /// Writes the room's hard_areas.json; true when written
  func export(room: Int, to urls: [URL]) async -> Bool {
    let warnings = HardAreas.File.Warnings(
      slowSeconds: (slowSeconds * 10).rounded() / 10,
      darkSeconds: (darkSeconds * 10).rounded() / 10,
      glareSeconds: (glareSeconds * 10).rounded() / 10)
    let worker = worker
    return await withCheckedContinuation { k in
      worker.export(room: room, warnings: warnings, to: urls) { k.resume(returning: $0) }
    }
  }

  /// Writes the room's objects.json (object check); true when written
  func exportObjects(room: Int, to url: URL) async -> Bool {
    let worker = worker
    return await withCheckedContinuation { k in
      worker.exportObjects(room: room, to: url) { k.resume(returning: $0) }
    }
  }

  /// The camera looks at a hard spot or an object that isn't done (within its view distance)
  func viewsOpenSpot(_ t: simd_float4x4) -> Bool {
    let v = PhotoView(transform: t)
    let view = HardAreas.View(position: v.position, forward: v.forward, manual: false)
    if clusters.contains(where: { !$0.status.done && HardAreas.sees(view, $0.center) }) { return true }
    if let p = passState, p.stage == .walk {
      return ObjectCheck.sees(p.current, view, maxDistance: ObjectCheck.orbitClose)
    }
    return objects.contains { o in
      guard let s = o.status, !s.done else { return false }
      return ObjectCheck.sees(o.box, view, maxDistance: ObjectCheck.maxDistance(s.need))
    }
  }

  /// A photo from here would add a missing angle (sector / from above / low) to a hard spot
  func addsNewAngle(_ t: simd_float4x4) -> Bool {
    guard !clusters.isEmpty || !objects.isEmpty || passState != nil else { return false }
    let v = PhotoView(transform: t)
    let view = HardAreas.View(position: v.position, forward: v.forward, manual: false)
    if let p = passState, p.stage == .walk {
      // the pass: anything new of the pulled-out object (before its status exists: any close view)
      guard let s = p.status else { return ObjectCheck.sees(p.current, view, maxDistance: ObjectCheck.orbitClose) }
      if ObjectCheck.adds(p.current, s, view: view) { return true }
    }
    let floor = floorY
    if clusters.contains(where: { HardAreas.addsAngle($0, view: view, floorY: floor) }) { return true }
    return objects.contains { o in o.status.map { ObjectCheck.adds(o.box, $0, view: view) } ?? false }
  }

  // MARK: private

  private func apply(_ result: HardAreaWorker.Result) {
    guard result.generation == generation else { return } // from the previous room
    clusters = result.clusters
    objects = result.objects
    floorY = result.floorY
    let done = clusters.filter { $0.status.done }.count
    if hardSpots != clusters.count { hardSpots = clusters.count }
    if doneSpots != done { doneSpots = done }
    let names = objects.compactMap { o -> String? in
      guard let s = o.status, !s.done, !(o.pullOut && o.pass == nil) else { return nil }
      return ObjectCheck.name(o.item.category)
    }
    if openObjectNames != names { openObjectNames = names }
    let pulls = objects.compactMap { o -> PullOut? in
      guard o.pullOut, o.pass == nil || o.pass?.stage == .cancelled else { return nil }
      return PullOut(id: o.item.id, name: ObjectCheck.name(o.item.category))
    }
    if pullOuts != pulls { pullOuts = pulls }
    passState = result.pass
    let info = result.pass.map { PassInfo(name: ObjectCheck.name($0.category), stage: $0.stage) }
    if pass != info { pass = info }
    if guiding, guideHadSpots, done == clusters.count, names.isEmpty {
      stopGuide()
      onAllDone?()
    }
    guard let o = result.overlay else {
      node.geometry = nil
      return
    }
    let vertices = SCNGeometrySource(
      data: o.positions, semantic: .vertex, vectorCount: o.vertexCount,
      usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
    let colors = SCNGeometrySource(
      data: o.colors, semantic: .color, vectorCount: o.vertexCount,
      usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
    let element = SCNGeometryElement(data: o.indices, primitiveType: .triangles, primitiveCount: o.triangleCount, bytesPerIndex: 4)
    let geometry = SCNGeometry(sources: [vertices, colors], elements: [element])
    geometry.materials = [material]
    node.geometry = geometry
  }

  private func updateLight(_ frame: ARFrame, iso: Float?) {
    let ts = frame.timestamp
    var darkNow = false
    if let e = frame.lightEstimate, Float(e.ambientIntensity) < LightCheck.darkAmbient { darkNow = true }
    if let iso, iso > LightCheck.darkISO { darkNow = true }
    if darkNow {
      if darkSince == nil { darkSince = ts }
    } else {
      darkSince = nil
    }
    // start check: dark in the first seconds of a room → one gentle tip, once
    if darkNow, !startTipShown, let start = roomStartedAt, ts - start < Self.startCheckSeconds {
      startTipShown = true
      startTip = true
      startTipUntil = ts + Self.startTipSeconds
    }
    let dark = !startTip && (darkSince.map { ts - $0 >= LightCheck.darkHold } ?? false)
    if dark != tooDark { tooDark = dark }
    let bright = LightCheck.brightFraction(frame.capturedImage) > LightCheck.glareFraction
    if bright != glare { glare = bright }
  }

  /// What the hint talks about: a hard spot or an object (bed, chair, ...)
  private enum Target {
    case spot(HardAreas.Cluster)
    case object(ObjectCheck.Result, ObjectCheck.Status)

    var center: SIMD3<Float> {
      switch self {
      case .spot(let c): return c.center
      case .object(let o, _): return o.box.center
      }
    }
  }

  /// the nearest open spot or object: while guiding anywhere; otherwise one in view
  private func target(_ t: simd_float4x4) -> (target: Target, inView: Bool)? {
    let camera = simd_make_float3(t.columns.3)
    let forward = -simd_normalize(simd_make_float3(t.columns.2))
    var best: (target: Target, inView: Bool)?
    var bestDistance = Float.infinity
    let limit = cos(Self.chipHalfAngle)
    for c in clusters where !c.status.done {
      let to = c.center - camera
      let d = simd_length(to)
      guard d > 0.05, d < bestDistance else { continue }
      let inView = d < HardAreas.chipDistance && simd_dot(to / d, forward) >= limit
      guard inView || guiding else { continue }
      best = (.spot(c), inView)
      bestDistance = d
    }
    for o in objects {
      guard let s = o.status, !s.done else { continue }
      let d = simd_distance(o.box.closest(camera), camera)
      let to = o.box.center - camera
      let n = simd_length(to)
      guard n > 0.05, d < bestDistance else { continue }
      let inView = d < ObjectCheck.chipDistance && simd_dot(to / n, forward) >= limit
      guard inView || guiding else { continue }
      best = (.object(o, s), inView)
      bestDistance = d
    }
    return best
  }

  private func updateChip(_ t: simd_float4x4) {
    let camera = simd_make_float3(t.columns.3)
    let forward = -simd_normalize(simd_make_float3(t.columns.2))
    if let p = passState {
      let name = ObjectCheck.name(p.category)
      var title: String
      switch p.stage {
      case .pullOut: title = ScanHelperText.passPullOut(name)
      case .putBack: title = ScanHelperText.passPutBack(name)
      default:
        title = ScanHelperText.object(name, ScanHelperText.orbitCloser)
        let here = HardAreas.sector(of: camera, around: p.current.center)
        if let s = p.status, let step = ObjectCheck.next(s, cameraSector: here) {
          let flat = simd_cross(forward, SIMD3<Float>(0, 1, 0))
          let right = simd_length(flat) > 1e-4 ? simd_normalize(flat) : simd_make_float3(t.columns.0)
          title = ScanHelperText.object(name, ObjectCheck.action(step, box: p.current, need: .orbit, camera: camera, right: right))
        }
      }
      let next = Chip(title: title, detail: "")
      if chip != next { chip = next }
      return
    }
    guard let found = target(t) else {
      if chip != nil { chip = nil }
      return
    }
    // right of the view, level (independent of how the phone is held)
    let flat = simd_cross(forward, SIMD3<Float>(0, 1, 0))
    let right = simd_length(flat) > 1e-4 ? simd_normalize(flat) : simd_make_float3(t.columns.0)
    let inView = found.inView
    var title: String
    switch found.target {
    case .spot(let c):
      var action = ScanHelperText.walkToSpot
      if inView, let step = HardAreas.next(c.status, cameraSector: HardAreas.sector(of: camera, around: c.center)) {
        action = HardAreas.action(step, cluster: c, camera: camera, right: right)
      }
      title = ScanHelperText.hardSpot(action)
    case .object(let o, let s):
      let name = ObjectCheck.name(o.item.category)
      title = ScanHelperText.walkTo(name)
      if inView, o.pullOut, o.pass == nil {
        title = ScanHelperText.pullOutLater(name)
      } else if inView, let step = ObjectCheck.next(s, cameraSector: HardAreas.sector(of: camera, around: o.box.center)) {
        title = ScanHelperText.object(name, ObjectCheck.action(step, box: o.box, need: s.need, camera: camera, right: right))
      }
    }
    // no counts: purple → green spots and the ring's arcs are the progress signal
    let next = Chip(title: title, detail: "")
    if chip != next { chip = next }
  }

  /// Guide marker: pulse on the spot when it's on screen, else a chevron at the screen edge
  private func updateGuideMarker(_ t: simd_float4x4) {
    guard let view, let found = target(t)?.target else {
      if guidePoint != nil { guidePoint = nil }
      if guideAngle != nil { guideAngle = nil }
      return
    }
    let camera = simd_make_float3(t.columns.3)
    let forward = -simd_normalize(simd_make_float3(t.columns.2))
    var p = found.center
    let ahead = simd_dot(p - camera, forward)
    let behind = ahead <= 0.05
    if behind { p -= forward * (2 * ahead - 0.5) } // mirror in front, same side
    let s = view.projectPoint(SCNVector3(p.x, p.y, p.z))
    let size = view.bounds.size
    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
    let margin: CGFloat = 40
    let onScreen = !behind && point.x > margin && point.x < size.width - margin && point.y > margin && point.y < size.height - margin
    if onScreen {
      guidePoint = point
      if guideAngle != nil { guideAngle = nil }
    } else {
      let dx = Double(point.x - size.width / 2), dy = Double(point.y - size.height / 2)
      guideAngle = (dx == 0 && dy == 0) ? Double.pi / 2 : atan2(dy, dx)
      if guidePoint != nil { guidePoint = nil }
    }
  }
}
