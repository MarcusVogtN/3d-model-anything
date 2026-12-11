import SwiftUI
import AVFoundation

struct CaptureReadinessError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}

enum CaptureReadiness {
  static let reserve: Int64 = 500_000_000
  static let pauseReserve: Int64 = 200_000_000
  static func available(at url: URL) -> Int64? {
    try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
  }
  static func requireStorage(at url: URL, bytes: Int64 = reserve) throws {
    try checkStorage(available: available(at: url), required: bytes)
  }
  static func checkStorage(available: Int64?, required: Int64) throws {
    if let available, available < required {
      throw CaptureReadinessError(message: "Not enough storage. Free at least \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)) on this device, then try again. Saved scans are kept.")
    }
  }
  @MainActor static func prepare() async throws {
    guard CaptureController.isSupported else {
      throw CaptureReadinessError(message: "Scanning needs a LiDAR-equipped iPhone Pro or iPad Pro. You can import, view and share existing scans on this device.")
    }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: break
    case .notDetermined:
      guard await AVCaptureDevice.requestAccess(for: .video) else {
        throw CaptureReadinessError(message: "Camera access is off. Enable Camera for 3D Model Anything in Settings, then try scanning again.")
      }
    case .denied:
      throw CaptureReadinessError(message: "Camera access is off. Enable Camera for 3D Model Anything in Settings, then try scanning again.")
    case .restricted:
      throw CaptureReadinessError(message: "Camera access is restricted on this device. Check Screen Time or device-management restrictions. You can still import and view scans.")
    @unknown default:
      throw CaptureReadinessError(message: "Camera access is unavailable. You can still import and view scans.")
    }
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    try requireStorage(at: docs)
  }
}

struct HelpDocument: Decodable {
  struct Section: Decodable, Identifiable {
    let title: String
    let body: String
    var id: String { title }
  }
  let title: String
  let updated: String
  let sections: [Section]
  static func load(_ name: String) -> HelpDocument? {
    guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }
}

struct HelpDocumentView: View {
  let resource: String
  var body: some View {
    ScrollView {
      if let document = HelpDocument.load(resource) {
        VStack(alignment: .leading, spacing: 24) {
          Text(document.title).font(.largeTitle.bold())
          FieldworkEyebrow(text: "Updated \(document.updated)")
          ForEach(document.sections) { section in
            VStack(alignment: .leading, spacing: 8) {
              Text(section.title).font(.headline)
              Text(section.body).foregroundStyle(Fieldwork.secondary).textSelection(.enabled)
            }
          }
        }.padding(24).frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
      } else {
        ContentUnavailableView("Help is unavailable", systemImage: "doc.text", description: Text("Please reinstall the app update to restore its bundled help."))
      }
    }.background(Fieldwork.paper).foregroundStyle(Fieldwork.ink)
  }
}

/// The five things that make a good scan
struct HowToScanSteps: View {
  var body: some View {
    VStack(spacing: 10) {
      HowToRow(icon: "lightbulb", title: tr("Lights on, curtains open", "Tænd lyset, træk gardinerne fra"),
               detail: tr("Dark rooms give blurry photos.", "Mørke rum giver uskarpe billeder."))
      HowToRow(icon: "tortoise", title: tr("Move slowly", "Gå langsomt"),
               detail: tr("Like filming a calm video. The app tells you if you're too fast.", "Som når du filmer en rolig video. Appen siger til, hvis det går for hurtigt."))
      HowToRow(icon: "viewfinder", title: tr("Turn everything green", "Gør det hele grønt"),
               detail: tr("White dots mean \"not seen yet\". Walls, floor, ceiling, furniture.", "Hvide prikker betyder \"ikke set endnu\". Vægge, gulv, loft og møbler."))
      HowToRow(icon: "scope", title: tr("Follow the yellow marks", "Følg de gule mærker"),
               detail: tr("They show furniture and spots that need one more look.", "De viser møbler og steder, der skal ses en gang til."))
      HowToRow(icon: "paperplane", title: tr("Send the scan", "Send scanningen"),
               detail: tr("Open the room and tap Send scan.", "Åbn rummet, og tryk på Send scanning."))
    }
  }
}

/// Help: how to scan, then the small print
struct AppHelpScreen: View {
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        VStack(alignment: .leading, spacing: 6) {
          Text(tr("How to scan", "Sådan scanner du")).font(.largeTitle.weight(.bold))
          Text(tr("Five small things make a great scan.", "Fem små ting giver en god scanning."))
            .font(.subheadline).foregroundStyle(Fieldwork.secondary)
        }
        HowToScanSteps()
        NavigationLink { AppInfoScreen() } label: {
          Text(tr("Settings, privacy & support", "Indstillinger, privatliv og support"))
        }
        .buttonStyle(FieldworkButtonStyle(filled: false))
        .padding(.top, 6)
      }
      .padding(.horizontal, 20)
      .padding(.top, 4)
      .padding(.bottom, 24)
    }
    .background(Fieldwork.paper).foregroundStyle(Fieldwork.ink)
    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
  }
}

/// Privacy, support, permissions, version and the one scan setting
struct AppInfoScreen: View {
  @AppStorage(ScanLook.simpleKey) private var simpleColours = false

  private func publicURL(_ key: String) -> URL? {
    guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
          let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
    return url
  }
  var body: some View {
    List {
      Section {
        Toggle(tr("Simple scan colours", "Enkle scanningsfarver"), isOn: $simpleColours)
      } header: {
        Text(tr("Scan look", "Scanningens udseende"))
      } footer: {
        Text(tr("Turn this on if the dots look wrong while scanning. Surfaces are then shown in plain white and green.",
                "Slå dette til, hvis prikkerne ser forkerte ud under scanningen. Flader vises så i ren hvid og grøn."))
      }
      Section(tr("Help", "Hjælp")) {
        NavigationLink(tr("Scanning, importing & sharing", "Scanning, import og deling")) { HelpDocumentView(resource: "Support") }
        NavigationLink(tr("Privacy policy", "Privatlivspolitik")) { HelpDocumentView(resource: "PrivacyPolicy") }
        if let url = publicURL("HouseCapturePrivacyURL") { Link(tr("Privacy policy online", "Privatlivspolitik online"), destination: url) }
        if let url = publicURL("HouseCaptureSupportURL") { Link(tr("Contact support", "Kontakt support"), destination: url) }
      }
      Section(tr("Permissions", "Tilladelser")) {
        Text(tr("The camera is only used while you scan a room.", "Kameraet bruges kun, mens du scanner et rum."))
        Button(tr("Open app settings", "Åbn appens indstillinger")) {
          if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
      }
      Section(tr("About", "Om")) {
        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"))")
        Text(tr("Scans are approximate. Check measurements before building work.", "Scanninger er omtrentlige. Tjek mål, før du bygger."))
          .font(.footnote)
      }
    }
    .scrollContentBackground(.hidden).background(Fieldwork.paper)
    .navigationTitle(tr("Settings & support", "Indstillinger og support")).navigationBarTitleDisplayMode(.inline)
  }
}
