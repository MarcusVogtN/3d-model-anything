import Foundation
import simd

/// Pure logic of the "object check": which RoomPlan objects (bed, sofa, chair, cabinet, ...)
/// need more photos, and from which sides. No ARKit or RoomPlan here, so -selftest and the
/// CI parity test can check it.
///
/// - Soft or complex things (bed, sofa, upholstered chair) need a close walk-around ("orbit"):
///   photos from the room sweep alone can't give their shape. Each side you can reach needs
///   orbitPerSector sharp photos within orbitClose, plus one from above.
/// - Other big things need enough sides (like a hard spot: all reachable sides or minSectors).
/// - A "soft" thing the LiDAR is unsure about (a frame of thin bars, e.g. an exercise bike that
///   RoomPlan calls a chair) gets the side check instead: it is built from parts, not scanned.
///
/// Thresholds mirror tools/scancheck/object_check.py in the mit-rum repo; change both together.
enum ObjectCheck {
  static let sectorCount = HardAreas.sectorCount
  /// camera to the object's surface (m)
  static let minDistance: Float = 0.3
  static let sideMaxDistance: Float = 2.5
  /// orbit: photos this close count ...
  static let orbitClose: Float = 1.5
  /// ... and each reachable side needs this many
  static let orbitPerSector = 2
  /// the object is in the central ~60° of the view
  static let halfAngle: Float = 30 * .pi / 180
  static let aboveHeight: Float = 0.3
  static let abovePitch: Float = 25 * .pi / 180
  static let aboveNeededBelow: Float = 1.7
  /// stand points: this far out from the box edge (m)
  static let standGaps: [Float] = [0.4, 0.7, 1.0]
  /// for an orbit you can reach over low things (desk, mattress): only mesh above this blocks (m over the floor)
  static let orbitObstacleMinHeight: Float = 1.0
  /// the object's own mesh never blocks its stand points (m around the box)
  static let ownPad: Float = 0.15
  /// smaller things: no ask
  static let minSize: Float = 0.35
  /// other things get a side check from this size
  static let sideMinSize: Float = 0.5
  static let minSectors = 3
  /// LiDAR unsure about more than this share of the samples in the box = thin bars / shiny frame
  static let unsureFrame: Float = 0.2
  static let minBoxSamples: Int32 = 200
  /// detail photo: camera this close to the object's surface (m) ...
  static let closeupDistance: Float = 0.8
  /// ... from this many different sides (fewer when fewer can be reached)
  static let closeupSides = 2
  /// the HUD talks about objects closer than this (m)
  static let chipDistance: Float = 3

  enum Need: String, Codable {
    case orbit
    case sides
  }

  /// A RoomPlan object as the check needs it
  struct Item {
    var id: UUID
    /// RoomPlan category name: "bed", "sofa", "chair", "table", "storage", ...
    var category: String
    /// RoomPlan attributes (iOS 17+), e.g. ChairArmType: "missing"/"existing", ChairType: "dining"/"stool"/"swivel"
    var attributes: [String: String]
    var transform: simd_float4x4
    var dimensions: SIMD3<Float>
  }

  /// An object's box: centre, its horizontal axes and half sizes
  struct Box {
    var center: SIMD3<Float>
    var axisX: SIMD3<Float>
    var axisZ: SIMD3<Float>
    var half: SIMD3<Float>

    init(transform t: simd_float4x4, dimensions d: SIMD3<Float>) {
      center = simd_make_float3(t.columns.3)
      axisX = simd_normalize(simd_make_float3(t.columns.0))
      axisZ = simd_normalize(simd_make_float3(t.columns.2))
      half = d / 2
    }

    var top: Float { center.y + half.y }
    var bottom: Float { center.y - half.y }

    /// x/z in the box's own axes, from its centre
    func local(_ x: Float, _ z: Float) -> SIMD2<Float> {
      let d = SIMD3<Float>(x - center.x, 0, z - center.z)
      return SIMD2(simd_dot(d, axisX), simd_dot(d, axisZ))
    }

    func contains(_ p: SIMD3<Float>) -> Bool {
      let l = local(p.x, p.z)
      return abs(l.x) <= half.x && abs(l.y) <= half.z && p.y >= bottom && p.y <= top
    }

    func inside2(_ x: Float, _ z: Float, pad: Float) -> Bool {
      let l = local(x, z)
      return abs(l.x) <= half.x + pad && abs(l.y) <= half.z + pad
    }

    /// the point of the box closest to p
    func closest(_ p: SIMD3<Float>) -> SIMD3<Float> {
      let l = local(p.x, p.z)
      let u = Swift.max(-half.x, Swift.min(half.x, l.x))
      let w = Swift.max(-half.z, Swift.min(half.z, l.y))
      var q = center + axisX * u
      q += axisZ * w
      q.y = Swift.max(bottom, Swift.min(top, p.y))
      return q
    }

    /// distance from the centre to the footprint edge along a unit x/z direction
    func edgeDistance(_ d: SIMD2<Float>) -> Float {
      let u = abs(d.x * axisX.x + d.y * axisX.z)
      let w = abs(d.x * axisZ.x + d.y * axisZ.z)
      let tu: Float = u > 1e-6 ? half.x / u : 1e9
      let tw: Float = w > 1e-6 ? half.z / w : 1e9
      return Swift.min(tu, tw)
    }

    /// the 8 corners (world)
    var corners: [SIMD3<Float>] {
      var out: [SIMD3<Float>] = []
      for sx in [Float(-1), 1] {
        for sy in [Float(-1), 1] {
          for sz in [Float(-1), 1] {
            var p = center + axisX * (sx * half.x)
            p += axisZ * (sz * half.z)
            p.y = center.y + sy * half.y
            out.append(p)
          }
        }
      }
      return out
    }
  }

  // MARK: rules

  static func need(_ item: Item, unsure: Float?) -> Need? {
    let d = item.dimensions
    let footprint = Swift.max(d.x, d.z)
    if footprint < minSize && d.y < minSize { return nil }
    var soft = item.category == "bed" || item.category == "sofa"
    if item.category == "chair" {
      let armless = item.attributes["ChairArmType"] == "missing"
      let type = item.attributes["ChairType"]
      let plain = armless && (type == "dining" || type == "stool")
      soft = !plain
    }
    if soft, let unsure, unsure > unsureFrame { soft = false }
    if soft { return .orbit }
    if footprint >= sideMinSize || d.y >= sideMinSize { return .sides }
    return nil
  }

  /// Difficult objects need detail close-ups: walk-around things, and frames of bars the LiDAR is unsure of
  static func needsDetail(_ need: Need, unsure: Float?) -> Bool {
    if need == .orbit { return true }
    if let unsure { return unsure > unsureFrame }
    return false
  }

  /// Share of unsure depth samples in the voxels whose centre is inside the box (nil: too few samples)
  static func unsure(_ box: Box, grid: HardAreas.Grid) -> Float? {
    var lo = SIMD3<Float>(repeating: .infinity)
    var hi = SIMD3<Float>(repeating: -.infinity)
    for c in box.corners {
      lo = simd_min(lo, c)
      hi = simd_max(hi, c)
    }
    let klo = HardAreas.key(lo), khi = HardAreas.key(hi)
    var total: Int32 = 0, bad: Int32 = 0
    for x in klo.x...khi.x {
      for y in klo.y...khi.y {
        for z in klo.z...khi.z {
          let k = HardAreas.Key(x, y, z)
          guard let c = grid.counts[k], box.contains(HardAreas.center(k)) else { continue }
          total += c.total
          bad += c.unsure
        }
      }
    }
    return total >= minBoxSamples ? Float(bad) / Float(total) : nil
  }

  /// true when the camera is near the object and its centre (or the near side's middle) is in the view cone
  static func sees(_ box: Box, _ v: HardAreas.View, maxDistance: Float) -> Bool {
    let near = box.closest(v.position)
    let d = simd_distance(near, v.position)
    guard d >= minDistance, d <= maxDistance else { return false }
    var side = near
    side.y = box.center.y
    let limit = cos(halfAngle)
    for t in [box.center, side] {
      let to = t - v.position
      let n = simd_length(to)
      if n > 0.05, simd_dot(to, v.forward) / n >= limit { return true }
    }
    return false
  }

  static func isAbove(_ box: Box, _ v: HardAreas.View) -> Bool {
    v.position.y >= box.top + aboveHeight && v.forward.y < -sin(abovePitch)
  }

  /// where to stand for a sector, gap metres out from the box edge (x/z)
  static func standPoint(_ box: Box, sector s: Int, gap: Float) -> SIMD2<Float> {
    let d = HardAreas.sectorDirection(s)
    let r = box.edgeDistance(d) + gap
    return SIMD2(box.center.x, box.center.z) + d * r
  }

  /// A sector is reachable when one of its stand points is inside the room outline (when known)
  /// and clear of mesh cells (the object's own cells don't count)
  static func reachability(_ box: Box, outline: [SIMD2<Float>], obstacles: Set<HardAreas.Cell>) -> [Bool] {
    let cell = HardAreas.obstacleCell
    let free = obstacles.filter { c in
      let mx = (Float(c.x) + 0.5) * cell
      let mz = (Float(c.y) + 0.5) * cell
      return !box.inside2(mx, mz, pad: ownPad)
    }
    return (0..<sectorCount).map { s in
      standGaps.contains { g in
        let p = standPoint(box, sector: s, gap: g)
        if outline.count >= 3, !HardAreas.inside(outline, p) { return false }
        return !HardAreas.blocked(p, obstacles: free)
      }
    }
  }

  enum Step: Equatable {
    case sector(Int)
    case above
    case closeup
  }

  struct Status: Equatable {
    var need: Need
    /// sharp photos per sector that see the object (within the need's distance)
    var counts = [Int](repeating: 0, count: ObjectCheck.sectorCount)
    var reachable = [Bool](repeating: true, count: ObjectCheck.sectorCount)
    var above = 0
    var needAbove = false
    /// sides with a detail close-up, and how many are needed (0: not a difficult object)
    var closeSides = [Bool](repeating: false, count: ObjectCheck.sectorCount)
    var needCloseups = 0
    var closeups: Int { closeSides.filter { $0 }.count }
    var have = 0
    var needed = 1
    /// sectors still to fill, in sector order
    var missing: [Int] = []
    var done = false

    /// a sector counts as full (orbit: enough photos; sides: one)
    func full(_ s: Int) -> Bool {
      counts[s] >= (need == .orbit ? ObjectCheck.orbitPerSector : 1)
    }
  }

  static func maxDistance(_ need: Need) -> Float {
    need == .orbit ? orbitClose : sideMaxDistance
  }

  static func status(_ box: Box, need: Need, views: [HardAreas.View], floorY: Float?, reachable: [Bool], detail: Bool = false) -> Status {
    var s = Status(need: need)
    s.reachable = reachable
    let limit = maxDistance(need)
    if detail {
      for v in views where sees(box, v, maxDistance: closeupDistance) {
        s.closeSides[HardAreas.sector(of: v.position, around: box.center)] = true
      }
    }
    for v in views where sees(box, v, maxDistance: limit) {
      s.counts[HardAreas.sector(of: v.position, around: box.center)] += 1
      if isAbove(box, v) { s.above += 1 }
    }
    let nReach = reachable.filter { $0 }.count
    var fullCount = 0
    for i in 0..<sectorCount where s.full(i) { fullCount += 1 }
    if need == .orbit {
      s.needed = Swift.max(1, nReach)
      var have = 0
      for i in 0..<sectorCount where s.full(i) && (reachable[i] || nReach == 0) { have += 1 }
      s.have = have
      s.missing = (0..<sectorCount).filter { reachable[$0] && !s.full($0) }
      if let floorY { s.needAbove = box.top - floorY < aboveNeededBelow }
    } else {
      s.needed = nReach == 0 ? 1 : Swift.min(minSectors, nReach)
      s.have = Swift.min(s.needed, fullCount)
      if fullCount < s.needed {
        s.missing = (0..<sectorCount).filter { reachable[$0] && !s.full($0) }
      }
    }
    if s.missing.isEmpty, s.have < s.needed { // nothing reachable is known: ask for any side
      s.missing = (0..<sectorCount).filter { !s.full($0) }
    }
    if detail { s.needCloseups = Swift.min(closeupSides, Swift.max(1, nReach)) }
    s.done = s.have >= s.needed && (s.above > 0 || !s.needAbove) && s.closeups >= s.needCloseups
    return s
  }

  /// Would a photo from this view fill something the object still needs?
  static func adds(_ box: Box, _ s: Status, view v: HardAreas.View) -> Bool {
    guard !s.done, sees(box, v, maxDistance: maxDistance(s.need)) else { return false }
    let sector = HardAreas.sector(of: v.position, around: box.center)
    if s.missing.contains(sector) { return true }
    if s.closeups < s.needCloseups, !s.closeSides[sector], sees(box, v, maxDistance: closeupDistance) { return true }
    return s.needAbove && s.above == 0 && isAbove(box, v)
  }

  /// The next step: the missing sector closest to the camera's sector, else "from above"
  static func next(_ s: Status, cameraSector: Int) -> Step? {
    var best: (Int, Int)?
    for i in s.missing {
      let raw = abs(i - cameraSector) % sectorCount
      let d = Swift.min(raw, sectorCount - raw)
      if best == nil || d < best!.1 { best = (i, d) }
    }
    if let best { return .sector(best.0) }
    if s.needAbove && s.above == 0 { return .above }
    if s.closeups < s.needCloseups { return .closeup }
    return nil
  }

  /// The step as an instruction, for a camera at camera with level right vector right (world)
  static func action(_ step: Step, box: Box, need: Need, camera: SIMD3<Float>, right: SIMD3<Float>) -> String {
    switch step {
    case .above:
      return ScanHelperText.fromAbove
    case .closeup:
      return ScanHelperText.detailCloseUp
    case .sector(let i):
      let here = HardAreas.sector(of: camera, around: box.center)
      let raw = abs(i - here) % sectorCount
      let steps = Swift.min(raw, sectorCount - raw)
      if steps == 0 {
        let d = simd_distance(box.closest(camera), camera)
        if d > maxDistance(need) { return need == .orbit ? ScanHelperText.orbitCloser : ScanHelperText.stepCloser }
        return need == .orbit ? ScanHelperText.orbitKeepGoing : ScanHelperText.pointAtIt
      }
      if steps >= 3 { return ScanHelperText.farSide }
      let target = standPoint(box, sector: i, gap: 0.7)
      let to = SIMD2<Float>(target.x - camera.x, target.y - camera.z)
      let side = to.x * right.x + to.y * right.z
      return side >= 0 ? ScanHelperText.rightSide : ScanHelperText.leftSide
    }
  }

  /// Friendly name of a RoomPlan category for the hints
  static func name(_ category: String) -> String {
    switch category {
    case "bed": return ScanHelperText.nameBed
    case "sofa": return ScanHelperText.nameSofa
    case "chair": return ScanHelperText.nameChair
    case "table": return ScanHelperText.nameTable
    case "storage": return ScanHelperText.nameStorage
    case "television": return ScanHelperText.nameTV
    case "refrigerator": return ScanHelperText.nameFridge
    default: return ScanHelperText.nameThing
    }
  }

  // MARK: pull it out (movable things whose sides other furniture hides)
  //
  // An office chair under a desk: its front can't be photographed. After the room scan the app asks
  // to pull it out to free floor, walk around it, and put it back ("object pass"). The room keeps the
  // chair's home place (RoomPlan sees it back there); the pass photos only build the chair's model.

  /// m out from the box edge: another object's footprint here hides that side
  static let pullProbes: [Float] = [0.15, 0.35]
  /// tables at most this wide / high are easy to move
  static let movableTable: Float = 0.8
  /// the pass sees the object as pulled out / put back at these centre distances from home (m)
  static let movedDistance: Float = 0.4
  static let backDistance: Float = 0.25
  /// a re-identified object (new RoomPlan id) is followed up to this far (m)
  static let trackRadius: Float = 1.5

  /// easy to pull out: chairs (not bar frames such as an exercise bike) and small tables
  static func movable(_ item: Item, unsure: Float?) -> Bool {
    let d = item.dimensions
    if item.category == "chair" {
      guard let unsure else { return true }
      return unsure <= unsureFrame
    }
    if item.category == "table" { return Swift.max(d.x, d.z) <= movableTable && d.y <= movableTable }
    return false
  }

  /// RoomPlan objects face +Z
  static func frontSector(_ box: Box) -> Int {
    HardAreas.sector(of: box.center + box.axisZ, around: box.center)
  }

  /// per sector: another object's footprint is right next to (or over) that side
  static func furnitureBlocked(_ box: Box, others: [Box]) -> [Bool] {
    (0..<sectorCount).map { (s: Int) -> Bool in
      let d: SIMD2<Float> = HardAreas.sectorDirection(s)
      let e: Float = box.edgeDistance(d)
      return pullProbes.contains { (g: Float) -> Bool in
        let x: Float = box.center.x + d.x * (e + g)
        let z: Float = box.center.z + d.y * (e + g)
        return others.contains { $0.inside2(x, z, pad: 0.05) }
      }
    }
  }

  /// true when a movable object's front, or 2+ of its sides, are hidden by other furniture
  static func pullOut(_ item: Item, unsure: Float?, box: Box, others: [Box]) -> (ask: Bool, blocked: [Bool]) {
    guard movable(item, unsure: unsure) else { return (false, []) }
    let blocked = furnitureBlocked(box, others: others)
    let count = blocked.filter { $0 }.count
    return (blocked[frontSector(box)] || count >= 2, blocked)
  }

  enum PassStage: String, Codable {
    case pullOut, walk, putBack, done, cancelled
  }

  /// One "pull it out" pass
  struct Pass {
    var id: UUID
    var category: String
    var homeTransform: simd_float4x4
    var dimensions: SIMD3<Float>
    var home: Box
    var current: Box
    var stage: PassStage = .pullOut
    /// sharp photos taken while walking around it
    var views: [HardAreas.View] = []
    var status: Status?
    /// centre distance from home (m)
    var moved: Float = 0

    init(item: Item) {
      id = item.id
      category = item.category
      homeTransform = item.transform
      dimensions = item.dimensions
      home = Box(transform: item.transform, dimensions: item.dimensions)
      current = home
    }
  }

  static func centreDistance(_ a: Box, _ b: Box) -> Float {
    simd_distance(SIMD2<Float>(a.center.x, a.center.z), SIMD2<Float>(b.center.x, b.center.z))
  }

  /// The pass object in a live RoomPlan update: same id, else the same category nearest where it was last seen
  static func track(_ p: Pass, items: [Item]) -> Box? {
    if let same = items.first(where: { $0.id == p.id }) { return Box(transform: same.transform, dimensions: same.dimensions) }
    var best: Box?
    var bestDistance: Float = trackRadius
    for i in items where i.category == p.category {
      let b = Box(transform: i.transform, dimensions: i.dimensions)
      let d = centreDistance(b, p.current)
      if d < bestDistance {
        best = b
        bestDistance = d
      }
    }
    return best
  }

  /// The stage after this live update (buttons can also move it on by hand)
  static func advance(_ p: Pass) -> PassStage {
    switch p.stage {
    case .pullOut: return p.moved >= movedDistance ? .walk : .pullOut
    case .walk: return (p.status?.done ?? false) ? .putBack : .walk
    case .putBack: return p.moved <= backDistance ? .done : .putBack
    case .done, .cancelled: return p.stage
    }
  }

  // MARK: export (helper/room-N-objects.json)

  struct File: Codable {
    struct Object: Codable {
      var id: String
      var category: String
      var attributes: [String: String]
      var need: String?
      var center: [Float]
      var dimensions: [Float]
      var unsure: Float?
      var sectors: [Int]
      var reachable: [Bool]
      var above: Int
      var needAbove: Bool
      var closeups: Int
      var needCloseups: Int
      var done: Bool
      /// movable and hidden by other furniture: the app asks to pull it out
      var pullOut: Bool
      var furnitureBlocked: [Bool]
      var pass: PassFile?
    }
    struct PassFile: Codable {
      /// how far the pass got: pullOut, walk, putBack, done, cancelled
      var stage: String
      /// home place (where the room has it), column-major 4×4
      var home: [Float]
      var photos: Int
      var sectors: [Int]
      var closeups: Int
      var done: Bool
    }
    var version = 1
    var room: Int
    var objects: [Object]
  }

  struct Result {
    var item: Item
    var box: Box
    var unsure: Float?
    var status: Status?
    var pullOut = false
    var blocked: [Bool] = []
    /// the pull-it-out pass for this object (running or finished)
    var pass: Pass?
  }

  static func passFile(_ p: Pass) -> File.PassFile {
    let t = p.homeTransform
    let home: [Float] = [t.columns.0, t.columns.1, t.columns.2, t.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    return File.PassFile(
      stage: p.stage.rawValue, home: home, photos: p.views.count, sectors: p.status?.counts ?? [],
      closeups: p.status?.closeups ?? 0, done: p.status?.done ?? false)
  }

  static func file(room: Int, results: [Result]) -> File {
    func mm(_ v: SIMD3<Float>) -> [Float] { [v.x, v.y, v.z].map { ($0 * 1000).rounded() / 1000 } }
    let list = results.map { r in
      File.Object(
        id: r.item.id.uuidString, category: r.item.category, attributes: r.item.attributes,
        need: r.status?.need.rawValue, center: mm(r.box.center), dimensions: mm(r.item.dimensions),
        unsure: r.unsure.map { ($0 * 1000).rounded() / 1000 },
        sectors: r.status?.counts ?? [], reachable: r.status?.reachable ?? [],
        above: r.status?.above ?? 0, needAbove: r.status?.needAbove ?? false,
        closeups: r.status?.closeups ?? 0, needCloseups: r.status?.needCloseups ?? 0, done: r.status?.done ?? true,
        pullOut: r.pullOut, furnitureBlocked: r.blocked, pass: r.pass.map(passFile))
    }
    return File(room: room, objects: list)
  }
}
