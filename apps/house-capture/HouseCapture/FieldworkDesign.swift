import SwiftUI
import SceneKit
import simd

/// UI text in two languages: Danish when the phone is set to Danish, otherwise English.
enum Lang {
  static let danish: Bool = (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("da")
}

func tr(_ en: String, _ da: String) -> String { Lang.danish ? da : en }

/// "11 Dec 2026 at 22:35", in Danish when the app speaks Danish
func friendlyDate(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Lang.danish ? Locale(identifier: "da_DK") : Locale.current
  formatter.dateStyle = .medium
  formatter.timeStyle = .short
  return formatter.string(from: date)
}

/// Whether this device can scan (needs LiDAR)
enum ScanDevice {
  @MainActor static var canScan: Bool {
    #if DEBUG
    // the simulator's screenshot mode shows the screens the way a phone with LiDAR does
    if DemoGallery.screen != nil { return true }
    #endif
    return CaptureController.isSupported
  }
}

/// The app's look: warm paper, white cards, one deep green for actions,
/// mint for "done" and amber for "look here".
enum Fieldwork {
  static let paper = Color(red: 0.957, green: 0.945, blue: 0.918)
  static let card = Color.white
  static let ink = Color(red: 0.118, green: 0.110, blue: 0.098)
  static let secondary = Color(red: 0.478, green: 0.451, blue: 0.416)
  static let green = Color(red: 0.184, green: 0.365, blue: 0.314)
  static let mint = Color(red: 0.239, green: 0.863, blue: 0.592)
  static let amber = Color(red: 1.0, green: 0.690, blue: 0.125)
  static let danger = Color(red: 0.776, green: 0.243, blue: 0.196)
  /// the accent of the older screens (it used to be orange)
  static let orange = Fieldwork.green
  static let rule = Color(red: 0.886, green: 0.867, blue: 0.827)
  /// dark glass over the camera
  static let glass = Color(red: 0.07, green: 0.075, blue: 0.07).opacity(0.74)
  static let uiPaper = UIColor(red: 0.957, green: 0.945, blue: 0.918, alpha: 1)
  static let uiMint = UIColor(red: 0.239, green: 0.863, blue: 0.592, alpha: 1)
  static let uiAmber = UIColor(red: 1.0, green: 0.690, blue: 0.125, alpha: 1)
  static let uiDark = UIColor(red: 0.075, green: 0.08, blue: 0.075, alpha: 1)
}

/// Big pill button: filled deep green (the one main action) or white (the second choice)
struct FieldworkButtonStyle: ButtonStyle {
  var filled = true
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.body.weight(.semibold))
      .frame(maxWidth: .infinity, minHeight: 56)
      .padding(.horizontal, 16)
      .foregroundStyle(filled ? Color.white : Fieldwork.ink)
      .background(filled ? Fieldwork.green : Fieldwork.card, in: Capsule())
      .overlay(Capsule().strokeBorder(Fieldwork.rule, lineWidth: filled ? 0 : 1))
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
  }
}

/// Pill button over the camera: dark glass, or mint when the room is ready
struct CaptureButtonStyle: ButtonStyle {
  var ready = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.body.weight(.semibold))
      .frame(maxWidth: .infinity, minHeight: 56)
      .padding(.horizontal, 16)
      .foregroundStyle(ready ? Fieldwork.ink : Color.white)
      .background(ready ? Fieldwork.mint : Fieldwork.glass, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.white.opacity(ready ? 0 : 0.16), lineWidth: 1))
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

/// Round dark-glass icon over the camera
struct GlassIcon: View {
  let systemName: String
  var size: CGFloat = 44
  var body: some View {
    Image(systemName: systemName)
      .font(.system(size: size * 0.38, weight: .semibold))
      .foregroundStyle(Color.white)
      .frame(width: size, height: size)
      .background(Fieldwork.glass, in: Circle())
      .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
      .contentShape(Circle())
  }
}

extension View {
  /// white rounded card with a soft shadow
  func fieldworkCard(radius: CGFloat = 22) -> some View {
    self
      .background(Fieldwork.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
      .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 6)
  }
}

/// Wraps its children onto as many rows as they need (room-name chips)
struct FlowLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width: CGFloat = proposal.width ?? 320
    let placed = arrange(width: width, subviews: subviews)
    return CGSize(width: width, height: placed.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let placed = arrange(width: bounds.width, subviews: subviews)
    for (i, subview) in subviews.enumerated() where i < placed.points.count {
      let p: CGPoint = placed.points[i]
      subview.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading, proposal: .unspecified)
    }
  }

  private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], height: CGFloat) {
    var points: [CGPoint] = []
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    for subview in subviews {
      let size: CGSize = subview.sizeThatFits(.unspecified)
      if x > 0, x + size.width > width {
        x = 0
        y += rowHeight + spacing
        rowHeight = 0
      }
      points.append(CGPoint(x: x, y: y))
      x += size.width + spacing
      rowHeight = max(rowHeight, size.height)
    }
    return (points, y + rowHeight)
  }
}

struct FieldworkEyebrow: View {
  let text: String
  var body: some View {
    Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Fieldwork.secondary)
  }
}

struct FieldworkRule: View {
  var body: some View { Rectangle().fill(Fieldwork.rule).frame(height: 1).accessibilityHidden(true) }
}

struct FieldworkCorners: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    let d: CGFloat = 14
    for (x, y, sx, sy) in [(r.minX,r.minY,1.0,1.0),(r.maxX,r.minY,-1.0,1.0),(r.minX,r.maxY,1.0,-1.0),(r.maxX,r.maxY,-1.0,-1.0)] {
      p.move(to: CGPoint(x: x, y: y + sy*d)); p.addLine(to: CGPoint(x: x,y: y)); p.addLine(to: CGPoint(x: x+sx*d,y: y))
    }
    return p
  }
}

struct FieldworkThumbnail: View {
  let folder: URL?
  let index: Int
  /// fill the frame (room cards) instead of fitting inside it
  var fill = false
  @State private var image: UIImage?
  @State private var loaded = false
  var body: some View {
    ZStack {
      if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit) }
      else if loaded {
        VStack(spacing: 8) {
          Image(systemName: "cube.transparent").font(.largeTitle.weight(.ultraLight))
          if !fill { Text(tr("No preview yet", "Ingen forhåndsvisning endnu")).font(.caption) }
        }.foregroundStyle(Fieldwork.secondary)
      } else { ProgressView().tint(Fieldwork.orange) }
    }
    .task(id: "\(folder?.path ?? "")/\(index)") {
      image = nil; loaded = false
      if let folder {
        let result = await FieldworkThumbnails.shared.image(folder: folder, index: index)
        guard !Task.isCancelled else { return }
        image = result
      }
      loaded = true
    }
    .accessibilityHidden(true)
  }
}

/// Serialize thumbnail work so a library never loads several full meshes concurrently.
/// Cache only small rendered images, not scenes or mesh buffers.
actor FieldworkThumbnails {
  static let shared = FieldworkThumbnails()
  private let cache = NSCache<NSString, UIImage>()
  init() { cache.totalCostLimit = 24 * 1024 * 1024 }
  func image(folder: URL, index: Int) -> UIImage? {
    let meshURL = folder.appendingPathComponent("mesh/room-\(index).ply")
    let colorURL = folder.appendingPathComponent("mesh/room-\(index)-colors.bin")
    let modelURL = folder.appendingPathComponent("rooms/room-\(index).usdz")
    let dates = [meshURL, colorURL, modelURL].map { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0 }
    let key = "\(folder.path)/\(index)/\(dates)" as NSString
    if let image = cache.object(forKey: key) { return image }
    let image: UIImage? = autoreleasepool {
      let scene = SCNScene()
      scene.background.contents = UIColor(red: 0.925, green: 0.906, blue: 0.867, alpha: 1)
      let content = SCNNode()
      scene.rootNode.addChildNode(content)
      var lo = SIMD3<Float>(repeating: -1), hi = SIMD3<Float>(repeating: 1)
      if let mesh = try? PLYMesh.load(url: meshURL) {
        let room = PreviewRoom(session: 0, index: index, name: "", mesh: meshURL, usdz: nil)
        let asset = MeshAsset(room: room, mesh: mesh)
        lo = asset.insideMin; hi = asset.insideMax
        var sources = [asset.vertexSource, asset.normalSource]
        let colors = mesh.loadCachedColors()
        if let colors { sources.append(MeshAsset.colorSource(colors, count: mesh.vertexCount)) }
        let element = SCNGeometryElement(indices: asset.inside, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = colors == nil ? UIColor(red: 0.69, green: 0.65, blue: 0.57, alpha: 1) : UIColor.white
        material.lightingModel = colors == nil ? .lambert : .constant
        material.isDoubleSided = false
        geometry.materials = [material]
        content.addChildNode(SCNNode(geometry: geometry))
      } else if let model = try? SCNScene(url: modelURL) {
        for node in model.rootNode.childNodes { content.addChildNode(node) }
        let bounds = content.boundingBox
        lo = SIMD3(bounds.min.x, bounds.min.y, bounds.min.z); hi = SIMD3(bounds.max.x, bounds.max.y, bounds.max.z)
      } else { return nil }
      let center = (lo + hi) / 2
      let extent = max(1, simd_length(hi - lo))
      let camera = SCNNode(); camera.camera = SCNCamera()
      camera.camera?.usesOrthographicProjection = true
      camera.camera?.orthographicScale = Double(extent * 0.43)
      camera.camera?.zFar = Double(extent * 8)
      camera.simdPosition = center + SIMD3(extent, extent * 0.9, extent)
      camera.look(at: SCNVector3(center.x, center.y, center.z))
      scene.rootNode.addChildNode(camera)
      let light = SCNNode(); light.light = SCNLight(); light.light?.type = .ambient; light.light?.intensity = 700
      scene.rootNode.addChildNode(light)
      let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .omni; sun.light?.intensity = 700
      sun.simdPosition = camera.simdPosition; scene.rootNode.addChildNode(sun)
      let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
      renderer.scene = scene; renderer.pointOfView = camera
      return renderer.snapshot(atTime: 0, with: CGSize(width: 440, height: 360), antialiasingMode: .multisampling4X)
    }
    if let image { cache.setObject(image, forKey: key, cost: 440 * 360 * 4) }
    return image
  }
}
