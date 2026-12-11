#if DEBUG
import SwiftUI
import SceneKit
import simd

/// Launch with "-demo <screen>" in the simulator: every screen with made-up content, for screenshots.
/// Nothing here runs on a phone, and nothing touches the camera.
///
///     home-empty · home · room · room-gaps · viewer · viewer-plan · help · info
///     scan-name · scan-start · scan-half · scan-target · scan-warning · scan-done
///     scan-almost · scan-saved · scan-simple
enum DemoGallery {
  static var screen: String? {
    let args: [String] = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
    return args[i + 1]
  }

  @MainActor static func launchView() -> AnyView? {
    #if targetEnvironment(simulator)
    guard let screen: String = Self.screen else { return nil }
    switch screen {
    case "home-empty":
      DemoFixtures.clear()
      return AnyView(HomeView())
    case "home":
      _ = DemoFixtures.install()
      return AnyView(HomeView())
    case "room", "room-gaps":
      guard let house = DemoFixtures.install() else { return nil }
      let wanted: Int = screen == "room" ? 0 : 2
      guard house.rooms.count > wanted else { return nil }
      let room: HouseProject.Room = house.rooms[wanted]
      return AnyView(NavigationStack {
        FieldworkRoomScreen(houseID: house.id, roomID: room.id, generation: 0, onCapture: { _, _, _, _ in })
      }.tint(Fieldwork.green).preferredColorScheme(.light))
    case "viewer", "viewer-plan":
      guard let house = DemoFixtures.install(), let session = house.sessions.first else { return nil }
      return AnyView(DemoViewer(house: house, session: session, plan: screen == "viewer-plan"))
    case "help":
      return AnyView(NavigationStack { AppHelpScreen() }.tint(Fieldwork.green).preferredColorScheme(.light))
    case "info":
      return AnyView(NavigationStack { AppInfoScreen() }.tint(Fieldwork.green).preferredColorScheme(.light))
    default:
      return AnyView(DemoScan(screen: screen))
    }
    #else
    return nil
    #endif
  }
}

// MARK: - made-up rooms

/// One flat rectangle of a made-up room: origin, two edges (their cross product faces the viewer) and a colour
struct DemoSurface {
  var origin: SIMD3<Float>
  var u: SIMD3<Float>
  var v: SIMD3<Float>
  var color: SIMD3<Float>
  var tag: String = "room"
  /// false: something the scan mesh doesn't cover (a window, a picture)
  var scan: Bool = true
  var planks: Bool = false
}

enum DemoRoomModel {
  static func shell(width w: Float, depth d: Float, height h: Float, floor: SIMD3<Float>, wall: SIMD3<Float>) -> [DemoSurface] {
    let x: Float = w / 2
    let z: Float = d / 2
    let up: SIMD3<Float> = SIMD3<Float>(0, h, 0)
    return [
      DemoSurface(origin: SIMD3<Float>(-x, 0, -z), u: SIMD3<Float>(0, 0, d), v: SIMD3<Float>(w, 0, 0), color: floor, planks: true),
      DemoSurface(origin: SIMD3<Float>(-x, h, -z), u: SIMD3<Float>(w, 0, 0), v: SIMD3<Float>(0, 0, d), color: SIMD3<Float>(0.95, 0.94, 0.92)),
      DemoSurface(origin: SIMD3<Float>(-x, 0, -z), u: SIMD3<Float>(w, 0, 0), v: up, color: wall),
      DemoSurface(origin: SIMD3<Float>(-x, 0, z), u: SIMD3<Float>(0, 0, -d), v: up, color: wall),
      DemoSurface(origin: SIMD3<Float>(x, 0, -z), u: SIMD3<Float>(0, 0, d), v: up, color: wall),
      DemoSurface(origin: SIMD3<Float>(x, 0, z), u: SIMD3<Float>(-w, 0, 0), v: up, color: wall),
    ]
  }

  /// A box standing on "low" (its corner with the smallest x, y, z): top and four sides
  static func box(_ low: SIMD3<Float>, _ size: SIMD3<Float>, _ color: SIMD3<Float>, tag: String) -> [DemoSurface] {
    let sx: SIMD3<Float> = SIMD3<Float>(size.x, 0, 0)
    let sy: SIMD3<Float> = SIMD3<Float>(0, size.y, 0)
    let sz: SIMD3<Float> = SIMD3<Float>(0, 0, size.z)
    return [
      DemoSurface(origin: low + sy, u: sz, v: sx, color: color, tag: tag),
      DemoSurface(origin: low + sz, u: sx, v: sy, color: color, tag: tag),
      DemoSurface(origin: low + sx, u: -sx, v: sy, color: color, tag: tag),
      DemoSurface(origin: low + sx + sz, u: -sz, v: sy, color: color, tag: tag),
      DemoSurface(origin: low, u: sz, v: sy, color: color, tag: tag),
    ]
  }

  static let oak = SIMD3<Float>(0.74, 0.60, 0.44)
  static let wallWhite = SIMD3<Float>(0.93, 0.91, 0.87)
  static let sage = SIMD3<Float>(0.50, 0.60, 0.54)
  static let walnut = SIMD3<Float>(0.45, 0.33, 0.25)
  static let linen = SIMD3<Float>(0.88, 0.85, 0.78)

  static func livingRoom() -> [DemoSurface] {
    var out: [DemoSurface] = shell(width: 4.4, depth: 3.6, height: 2.5, floor: oak, wall: wallWhite)
    out += box(SIMD3<Float>(-1.5, 0, -0.8), SIMD3<Float>(1.9, 0.012, 1.3), linen, tag: "rug")
    out += box(SIMD3<Float>(-1.6, 0, -1.75), SIMD3<Float>(2.0, 0.42, 0.85), sage, tag: "sofa")
    out += box(SIMD3<Float>(-1.6, 0.42, -1.75), SIMD3<Float>(2.0, 0.40, 0.22), sage, tag: "sofa")
    out += box(SIMD3<Float>(-1.6, 0.42, -1.53), SIMD3<Float>(0.2, 0.2, 0.63), sage, tag: "sofa")
    out += box(SIMD3<Float>(0.2, 0.42, -1.53), SIMD3<Float>(0.2, 0.2, 0.63), sage, tag: "sofa")
    out += box(SIMD3<Float>(-1.05, 0, -0.4), SIMD3<Float>(1.0, 0.36, 0.55), walnut, tag: "table")
    out += box(SIMD3<Float>(-2.15, 0, 0.1), SIMD3<Float>(0.42, 0.75, 1.3), SIMD3<Float>(0.90, 0.88, 0.84), tag: "sideboard")
    out += box(SIMD3<Float>(1.25, 0, -1.7), SIMD3<Float>(0.5, 0.5, 0.5), walnut, tag: "stool")
    // a window and a picture on the back wall
    out.append(DemoSurface(origin: SIMD3<Float>(-2.19, 0.95, -0.55), u: SIMD3<Float>(0, 0, -0.95), v: SIMD3<Float>(0, 1.15, 0),
                           color: SIMD3<Float>(0.82, 0.91, 1.0), tag: "window", scan: false))
    out.append(DemoSurface(origin: SIMD3<Float>(-0.95, 1.35, -1.79), u: SIMD3<Float>(0.6, 0, 0), v: SIMD3<Float>(0, 0.42, 0),
                           color: SIMD3<Float>(0.80, 0.66, 0.52), tag: "picture", scan: false))
    out.append(DemoSurface(origin: SIMD3<Float>(-0.2, 1.25, -1.79), u: SIMD3<Float>(0.34, 0, 0), v: SIMD3<Float>(0, 0.46, 0),
                           color: SIMD3<Float>(0.42, 0.52, 0.50), tag: "picture", scan: false))
    return out
  }

  static func bedroom() -> [DemoSurface] {
    var out: [DemoSurface] = shell(width: 3.6, depth: 3.2, height: 2.5, floor: SIMD3<Float>(0.70, 0.62, 0.52), wall: SIMD3<Float>(0.90, 0.90, 0.87))
    out += box(SIMD3<Float>(-0.9, 0, -1.55), SIMD3<Float>(1.8, 0.45, 2.05), SIMD3<Float>(0.92, 0.90, 0.86), tag: "bed")
    out += box(SIMD3<Float>(-0.95, 0.45, -1.58), SIMD3<Float>(1.9, 0.55, 0.1), walnut, tag: "bed")
    out += box(SIMD3<Float>(-0.9, 0.45, -0.3), SIMD3<Float>(1.8, 0.06, 0.8), SIMD3<Float>(0.55, 0.62, 0.70), tag: "bed")
    out += box(SIMD3<Float>(-1.45, 0, -1.5), SIMD3<Float>(0.45, 0.5, 0.4), walnut, tag: "table")
    out += box(SIMD3<Float>(1.0, 0, -1.5), SIMD3<Float>(0.45, 0.5, 0.4), walnut, tag: "table")
    out += box(SIMD3<Float>(1.2, 0, 0.3), SIMD3<Float>(0.58, 2.0, 1.2), SIMD3<Float>(0.86, 0.84, 0.80), tag: "wardrobe")
    return out
  }

  static func kitchen() -> [DemoSurface] {
    var out: [DemoSurface] = shell(width: 3.2, depth: 2.8, height: 2.5, floor: SIMD3<Float>(0.62, 0.60, 0.57), wall: SIMD3<Float>(0.92, 0.92, 0.90))
    out += box(SIMD3<Float>(-1.6, 0, -1.4), SIMD3<Float>(2.5, 0.9, 0.62), SIMD3<Float>(0.36, 0.44, 0.42), tag: "counter")
    out += box(SIMD3<Float>(-1.6, 0.9, -1.4), SIMD3<Float>(2.5, 0.03, 0.64), SIMD3<Float>(0.85, 0.83, 0.80), tag: "counter")
    out += box(SIMD3<Float>(0.95, 0, -1.4), SIMD3<Float>(0.62, 1.9, 0.66), SIMD3<Float>(0.80, 0.81, 0.82), tag: "fridge")
    out += box(SIMD3<Float>(-0.6, 0.7, 0.2), SIMD3<Float>(1.2, 0.04, 0.75), oak, tag: "table")
    out += box(SIMD3<Float>(-0.08, 0, 0.5), SIMD3<Float>(0.16, 0.7, 0.16), oak, tag: "table")
    return out
  }

  static func room(_ variant: Int) -> [DemoSurface] {
    switch variant {
    case 1: return bedroom()
    case 2: return kitchen()
    default: return livingRoom()
    }
  }
}

/// Writes a made-up home (three rooms with coloured meshes) into the simulator's Documents
enum DemoFixtures {
  static var houseName: String { tr("My home", "Mit hjem") }

  static func clear() {
    let fm = FileManager.default
    let urls: [URL] = (try? fm.contentsOfDirectory(at: HouseProject.root, includingPropertiesForKeys: nil)) ?? []
    for url in urls { try? fm.removeItem(at: url) }
  }

  static func install() -> HouseProject? {
    let existing: HouseProject? = HouseProject.all().first { (h: HouseProject) -> Bool in h.name == houseName && h.rooms.count == 3 }
    if let existing { return existing }
    clear()
    do {
      var house: HouseProject = try HouseProject.create(name: houseName)
      let zone: HouseProject.Zone = house.addZone(named: "")
      let id = "demo"
      let bundle: ScanBundle = try ScanBundle.create(in: house, id: id)
      house.beginSession(id: id, zone: zone.id, alignment: HouseProject.Alignment(method: "first"))
      let names: [String] = [tr("Living room", "Stue"), tr("Bedroom", "Soveværelse"), tr("Kitchen", "Køkken")]
      let coverage: [Float] = [0.92, 0.88, 0.54]
      let photos: [Int] = [64, 47, 21]
      let objects: [Int] = [6, 5, 4]
      var records: [RoomRecord] = []
      for i in 0..<names.count {
        let when: Date = Date().addingTimeInterval(-Double(i) * 86_400 - 3_600)
        let counts: (vertices: Int, faces: Int) = try writeMesh(DemoRoomModel.room(i), to: bundle.file("mesh/room-\(i).ply"))
        _ = house.recordRoomScan(name: names[i], session: id, index: i, capturedAt: when, matchName: false)
        var record = RoomRecord(index: i, name: names[i], file: "", usdz: "", capturedAt: when,
                                walls: 4, doors: 1, windows: 1, openings: 0, objects: objects[i],
                                mesh: MeshRecord(file: "mesh/room-\(i).ply", anchors: 1, vertices: counts.vertices, faces: counts.faces))
        record.coverage = coverage[i]
        record.detailPhotos = photos[i]
        records.append(record)
      }
      house.endSession(id)
      try house.save()
      try bundle.savePhotos([])
      try bundle.writeManifest(Manifest(createdAt: Date(), device: "demo", systemVersion: "0", house: house.id, session: id, zone: zone.id,
                                        alignment: HouseProject.Alignment(method: "first"), rooms: records, photos: "photos/photos.json", photoCount: 0))
      return try HouseProject.load(id: house.id)
    } catch {
      print("DEMO: could not write the demo home: \(error)")
      return nil
    }
  }

  /// The layout CoverageEngine.writePLY produces, plus the photo-colour cache next to it
  static func writeMesh(_ surfaces: [DemoSurface], to url: URL) throws -> (vertices: Int, faces: Int) {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var colors: [SIMD3<Float>] = []
    var faces: [(UInt32, UInt32, UInt32)] = []
    for s in surfaces {
      let n: SIMD3<Float> = simd_normalize(simd_cross(s.u, s.v))
      let nu: Int = max(1, Int((simd_length(s.u) / 0.1).rounded()))
      let nv: Int = max(1, Int((simd_length(s.v) / 0.1).rounded()))
      let side: Float = abs(n.x) > 0.5 ? 0.86 : 0.94
      let shade: Float = n.y > 0.5 ? 1.0 : (n.y < -0.5 ? 0.97 : side)
      let base = UInt32(positions.count)
      for j in 0...nv {
        for i in 0...nu {
          let fu: Float = Float(i) / Float(nu)
          let fv: Float = Float(j) / Float(nv)
          let p: SIMD3<Float> = s.origin + s.u * fu + s.v * fv
          var c: SIMD3<Float> = s.color * shade
          if s.planks {
            let plank: Int = Int((p.x / 0.2).rounded(.down))
            if plank % 2 == 0 { c = c * 0.94 }
          }
          positions.append(p)
          normals.append(n)
          colors.append(c)
        }
      }
      let w = UInt32(nu + 1)
      for j in 0..<UInt32(nv) {
        for i in 0..<UInt32(nu) {
          let a: UInt32 = base + j * w + i
          faces.append((a, a + 1, a + w + 1))
          faces.append((a, a + w + 1, a + w))
        }
      }
    }
    var header = "ply\nformat binary_little_endian 1.0\n"
    header += "comment demo\n"
    header += "element vertex \(positions.count)\nproperty float x\nproperty float y\nproperty float z\n"
    header += "property float nx\nproperty float ny\nproperty float nz\nproperty float coverage\n"
    header += "property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar inroom\n"
    header += "element face \(faces.count)\nproperty list uchar uint vertex_indices\nproperty uchar class\nend_header\n"
    var data = Data(header.utf8)
    func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
    var rgb: [UInt8] = []
    rgb.reserveCapacity(positions.count * 3)
    for i in 0..<positions.count {
      let p: SIMD3<Float> = positions[i]
      let n: SIMD3<Float> = normals[i]
      put(p.x); put(p.y); put(p.z); put(n.x); put(n.y); put(n.z); put(Float(1))
      put(UInt8(52)); put(UInt8(199)); put(UInt8(89)); put(UInt8(1))
      let c: SIMD3<Float> = simd_clamp(colors[i], SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
      rgb.append(UInt8(c.x * 255)); rgb.append(UInt8(c.y * 255)); rgb.append(UInt8(c.z * 255))
    }
    for f in faces { put(UInt8(3)); put(f.0); put(f.1); put(f.2); put(UInt8(1)) }
    try data.write(to: url)
    let cache: URL = url.deletingLastPathComponent().appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-colors.bin")
    try Data(rgb).write(to: cache)
    return (positions.count, faces.count)
  }
}

/// The full-screen 3D viewer on the demo living room
private struct DemoViewer: View {
  @StateObject private var model: PreviewModel
  let plan: Bool

  init(house: HouseProject, session: HouseProject.Session, plan: Bool) {
    var source = PreviewSource.session(house, session)
    source.title = tr("Living room", "Stue")
    source.subtitle = ""
    source.rooms = source.rooms.filter { $0.index == 0 }
    _model = StateObject(wrappedValue: PreviewModel(source: source))
    self.plan = plan
  }

  var body: some View {
    PreviewScreen(model: model)
      .onChange(of: model.phase) { _, phase in
        if phase == .ready, plan, !model.plan { model.togglePlan() }
      }
  }
}

// MARK: - the scan screen over a made-up room

/// The scan screen's pieces over a drawn room, so its look can be checked without a camera
struct DemoScan: View {
  let screen: String

  private var percent: Int {
    switch screen {
    case "scan-start": return 6
    case "scan-half", "scan-simple": return 48
    case "scan-warning": return 33
    case "scan-target", "scan-almost": return 71
    case "scan-done", "scan-saved": return 96
    default: return 0
    }
  }

  private var scanning: Bool { screen != "scan-name" && screen != "scan-saved" }

  private var instruction: ScanInstruction {
    switch screen {
    case "scan-warning":
      return ScanInstruction(icon: "tortoise.fill", title: ScanHelperText.moveSlower, detail: ScanHelperText.moveSlowerDetail, tone: .warning)
    case "scan-target":
      return ScanInstruction(icon: "scope", title: ScanHelperText.object(ScanHelperText.nameSofa, ScanHelperText.farSide),
                             detail: ScanHelperText.targetDetail, tone: .target)
    default:
      return CaptureScreen.guidance(percent: percent, ready: screen == "scan-done", plateau: false, roomPlan: nil)
    }
  }

  var body: some View {
    ZStack {
      DemoRoomView(progress: Float(percent) / 100, simple: screen == "scan-simple", target: screen == "scan-target")
        .ignoresSafeArea()
      VStack(spacing: 10) {
        CaptureTopBar(roomName: scanning ? tr("Living room", "Stue") : nil, percent: percent, onClose: {}, onHelp: {})
        if screen == "scan-done" { CaptureNotice(text: ScanHelperText.allDone) }
        Spacer(minLength: 0)
        bottom
      }
    }
    .statusBarHidden()
  }

  @ViewBuilder private var bottom: some View {
    switch screen {
    case "scan-name": namePanel
    case "scan-saved": savedPanel
    case "scan-almost": almostPanel
    default:
      VStack(spacing: 10) {
        InstructionCard(instruction: instruction)
        CaptureControls(ready: screen == "scan-done", onPause: {}, onFinish: {})
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 8)
    }
  }

  private var namePanel: some View {
    CaptureSheet {
      Text(tr("Which room is this?", "Hvilket rum er det?"))
        .font(.title2.weight(.bold))
        .foregroundStyle(Fieldwork.ink)
      FlowLayout(spacing: 8) {
        ForEach(CaptureScreen.roomSuggestions, id: \.self) { (name: String) in
          RoomChip(name: name, selected: name == CaptureScreen.roomSuggestions.first, rescan: false)
        }
      }
      Text(tr("Or type a name…", "Eller skriv et navn…"))
        .font(.body)
        .foregroundStyle(Fieldwork.secondary.opacity(0.7))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .frame(height: 50)
        .background(Fieldwork.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Fieldwork.rule, lineWidth: 1))
      HStack(spacing: 8) {
        ScanTip(icon: "lightbulb", text: tr("Lights on", "Tænd lyset"))
        ScanTip(icon: "sparkles", text: tr("Tidy up a bit", "Ryd lidt op"))
        ScanTip(icon: "tortoise", text: tr("Move slowly", "Gå langsomt"))
      }
      Button {} label: { Label(tr("Start scanning", "Start scanningen"), systemImage: "viewfinder") }
        .buttonStyle(FieldworkButtonStyle())
    }
  }

  private var savedPanel: some View {
    CaptureSheet {
      SheetHeader(icon: "checkmark", iconColor: Fieldwork.mint,
                  title: tr("Living room is saved", "Stuen er gemt"),
                  detail: tr("Nice work. Want to scan the room next door too?", "Godt gået. Vil du også scanne rummet ved siden af?"))
      Button {} label: { Label(tr("I'm done", "Jeg er færdig"), systemImage: "checkmark") }
        .buttonStyle(FieldworkButtonStyle())
      Button {} label: { Label(tr("Scan the next room", "Scan det næste rum"), systemImage: "viewfinder") }
        .buttonStyle(FieldworkButtonStyle(filled: false))
      HStack {
        Text(tr("Look at it in 3D", "Se den i 3D"))
        Spacer()
        Text(tr("Redo this room", "Tag rummet om"))
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Fieldwork.secondary)
      .padding(.horizontal, 6)
    }
  }

  private var almostPanel: some View {
    CaptureSheet {
      SheetHeader(icon: "scope", iconColor: Fieldwork.amber,
                  title: ScanHelperText.almostDone(spots: 2, objects: []), detail: ScanHelperText.almostDoneDetail)
      Button {} label: { Label(ScanHelperText.showMe, systemImage: "scope") }
        .buttonStyle(FieldworkButtonStyle())
      Text(ScanHelperText.finishAnyway)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Fieldwork.secondary)
        .frame(maxWidth: .infinity)
    }
  }
}

private struct DemoRoomView: UIViewRepresentable {
  let progress: Float
  let simple: Bool
  let target: Bool

  func makeUIView(context: Context) -> SCNView {
    let view = SCNView()
    let built: (scene: SCNScene, camera: SCNNode) = DemoRoomScene.make(progress: progress, simple: simple, target: target)
    view.scene = built.scene
    view.pointOfView = built.camera
    view.antialiasingMode = .multisampling4X
    view.backgroundColor = .black
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ view: SCNView, context: Context) {}
}

/// The demo living room as the "camera picture", with the real scan materials (ScanLook) laid over it
enum DemoRoomScene {
  static let eye = SIMD3<Float>(1.5, 1.5, 1.5)

  static func make(progress: Float, simple: Bool, target: Bool) -> (scene: SCNScene, camera: SCNNode) {
    let scene = SCNScene()
    scene.background.contents = UIColor.black
    let materials: [SCNMaterial] = ScanLook.materials(simple: simple)
    let start: SIMD3<Float> = simd_normalize(SIMD3<Float>(-2.2, 0.6, -1.0) - eye)
    var points: [[SIMD3<Float>]] = [[], [], []]
    var normals: [[SIMD3<Float>]] = [[], [], []]

    for s in DemoRoomModel.livingRoom() {
      let n: SIMD3<Float> = simd_normalize(simd_cross(s.u, s.v))
      let far: SIMD3<Float> = s.origin + s.u + s.v
      let corners: [SIMD3<Float>] = [s.origin, s.origin + s.u, far, s.origin, far, s.origin + s.v]
      let base = SCNMaterial()
      base.diffuse.contents = UIColor(red: CGFloat(s.color.x), green: CGFloat(s.color.y), blue: CGFloat(s.color.z), alpha: 1)
      base.lightingModel = s.scan ? .lambert : .constant
      let baseNode = SCNNode(geometry: geometry(corners, [SIMD3<Float>](repeating: n, count: 6), base))
      scene.rootNode.addChildNode(baseNode)
      guard s.scan else { continue }

      let nu: Int = max(1, Int((simd_length(s.u) / 0.08).rounded()))
      let nv: Int = max(1, Int((simd_length(s.v) / 0.08).rounded()))
      let du: SIMD3<Float> = s.u / Float(nu)
      let dv: SIMD3<Float> = s.v / Float(nv)
      let lift: SIMD3<Float> = n * 0.004
      for j in 0..<nv {
        for i in 0..<nu {
          let p0: SIMD3<Float> = s.origin + du * Float(i) + dv * Float(j) + lift
          let centre: SIMD3<Float> = p0 + du * 0.5 + dv * 0.5
          var b: Int = band(centre, start, progress)
          if target, s.tag == "sofa" { b = 0 }
          let p1: SIMD3<Float> = p0 + du
          let p2: SIMD3<Float> = p0 + du + dv
          let p3: SIMD3<Float> = p0 + dv
          points[b] += [p0, p1, p2, p0, p2, p3]
          normals[b] += [n, n, n, n, n, n]
        }
      }
    }
    for b in 0..<3 where !points[b].isEmpty {
      let node = SCNNode(geometry: geometry(points[b], normals[b], materials[b * 3]))
      node.renderingOrder = 10
      scene.rootNode.addChildNode(node)
    }

    if target {
      // the yellow mark on the piece of furniture that needs one more side
      let ring = SCNTube(innerRadius: 0.26, outerRadius: 0.3, height: 0.004)
      let amber = SCNMaterial()
      amber.diffuse.contents = Fieldwork.uiAmber
      amber.lightingModel = .constant
      amber.readsFromDepthBuffer = false
      ring.materials = [amber]
      let flat = SCNNode(geometry: ring)
      flat.eulerAngles.x = Float.pi / 2
      flat.renderingOrder = 100
      let holder = SCNNode()
      holder.addChildNode(flat)
      holder.simdPosition = SIMD3<Float>(-0.6, 0.6, -1.15)
      holder.constraints = [SCNBillboardConstraint()]
      scene.rootNode.addChildNode(holder)
    }

    let ambient = SCNNode()
    ambient.light = SCNLight()
    ambient.light?.type = .ambient
    ambient.light?.intensity = 620
    ambient.light?.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
    scene.rootNode.addChildNode(ambient)
    let lamp = SCNNode()
    lamp.light = SCNLight()
    lamp.light?.type = .omni
    lamp.light?.intensity = 520
    lamp.simdPosition = SIMD3<Float>(0.3, 2.2, 0.4)
    scene.rootNode.addChildNode(lamp)

    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.camera?.fieldOfView = 70
    camera.camera?.zNear = 0.05
    camera.camera?.zFar = 30
    camera.simdPosition = eye
    camera.simdLook(at: SIMD3<Float>(-0.75, 0.5, -1.0))
    scene.rootNode.addChildNode(camera)
    return (scene, camera)
  }

  /// 0 = to do, 1 = almost, 2 = done: the scan grows outwards from where the phone first pointed
  static func band(_ p: SIMD3<Float>, _ start: SIMD3<Float>, _ progress: Float) -> Int {
    let dir: SIMD3<Float> = simd_normalize(p - eye)
    let cosine: Float = max(-1, min(1, simd_dot(dir, start)))
    let angle: Float = acos(cosine) / Float.pi
    let waveA: Float = sin(p.x * 3.1 + p.y * 1.9 + 1.3)
    let waveB: Float = cos(p.z * 2.7 + p.y * 2.3)
    let wave: Float = 0.5 + 0.5 * waveA * waveB
    let d: Float = angle * 2.4 + wave * 0.22
    let edge: Float = progress * 1.3
    if d < edge - 0.1 { return 2 }
    if d < edge + 0.06 { return 1 }
    return 0
  }

  static func geometry(_ points: [SIMD3<Float>], _ normals: [SIMD3<Float>], _ material: SCNMaterial) -> SCNGeometry {
    let vertices: [SCNVector3] = points.map { (p: SIMD3<Float>) -> SCNVector3 in SCNVector3(p.x, p.y, p.z) }
    let directions: [SCNVector3] = normals.map { (n: SIMD3<Float>) -> SCNVector3 in SCNVector3(n.x, n.y, n.z) }
    let indices: [Int32] = (0..<Int32(points.count)).map { (i: Int32) -> Int32 in i }
    let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
    let out = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: directions)], elements: [element])
    out.materials = [material]
    return out
  }
}
#endif
