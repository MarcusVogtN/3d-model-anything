import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@main
struct HouseCaptureApp: App {
  var body: some Scene {
    WindowGroup {
      #if DEBUG
      let args = ProcessInfo.processInfo.arguments
      if let demo = DemoGallery.launchView() {
        demo // -demo <screen> (see DemoGallery.swift)
      } else if let preview = PreviewDebug.launchView() {
        preview // -preview-house <folder> (see PreviewDebug.swift)
      } else if args.contains("-diag") {
        DiagnosticsView()
      } else if args.contains("-selftest") {
        SelfTestView()
      } else if args.contains("-autotest") || args.contains("-autotest-continue") {
        AutoTestView(continueLatest: args.contains("-autotest-continue"))
      } else {
        HomeView()
      }
      #else
      HomeView()
      #endif
    }
  }
}

enum HomeRoute: Hashable {
  case room(house: String, room: String)
  /// everything about one house (sessions, recently deleted, share all): the advanced page
  case house(String)
  case help
}

/// The front page: your rooms, and one button to scan a new one
struct HomeView: View {
  @State private var houses: [HouseProject] = []
  /// "house id/room id" → how much of the room the photos cover
  @State private var percents: [String: Int] = [:]
  @State private var path: [HomeRoute] = []
  @State private var capture: CaptureController?
  @State private var error: String?
  @State private var importing = false
  @State private var working = false
  /// bumped when a capture closes so the open screens reload
  @State private var generation = 0
  @State private var openedFromArgs = false

  private var withRooms: [HouseProject] { houses.filter { !$0.rooms.isEmpty } }
  private var isEmpty: Bool { withRooms.isEmpty }

  var body: some View {
    NavigationStack(path: $path) {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 6) {
            Text(isEmpty ? tr("Scan your first room", "Scan dit første rum") : tr("My rooms", "Mine rum"))
              .font(.largeTitle.weight(.bold))
            Text(isEmpty
              ? tr("It takes about 5 minutes. Walk around the room with your phone – the app does the rest.",
                   "Det tager cirka 5 minutter. Gå rundt i rummet med telefonen – appen klarer resten.")
              : tr("Open a room to send its scan.", "Åbn et rum for at sende scanningen."))
              .font(.subheadline)
              .foregroundStyle(Fieldwork.secondary)
          }
          .padding(.top, 4)
          if isEmpty {
            VStack(spacing: 10) {
              HowToRow(icon: "lightbulb", title: tr("Turn on the lights", "Tænd lyset"),
                       detail: tr("A bright room gives a sharp scan.", "Et lyst rum giver en skarp scanning."))
              HowToRow(icon: "viewfinder", title: tr("Turn the dots green", "Gør prikkerne grønne"),
                       detail: tr("Point the phone at everything, moving slowly.", "Peg telefonen på det hele, og gå langsomt."))
              HowToRow(icon: "paperplane", title: tr("Send the scan", "Send scanningen"),
                       detail: tr("One tap when the room is done.", "Ét tryk, når rummet er færdigt."))
            }
          } else {
            ForEach(withRooms) { house in
              if withRooms.count > 1 {
                HStack {
                  Text(house.name).font(.headline)
                  Spacer()
                  Button(tr("Details", "Detaljer")) { path.append(.house(house.id)) }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Fieldwork.secondary)
                }
                .padding(.top, 6)
              }
              LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(house.rooms) { room in
                  NavigationLink(value: HomeRoute.room(house: house.id, room: room.id)) {
                    RoomCard(folder: folder(house, room), index: room.active?.index ?? 0, name: room.name,
                             percent: percents[house.id + "/" + room.id])
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
          if !canScan {
            Text(tr("Scanning needs an iPhone Pro or iPad Pro (with LiDAR). On this device you can look at and send scans.",
                    "Scanning kræver en iPhone Pro eller iPad Pro (med LiDAR). På denne enhed kan du se og sende scanninger."))
              .font(.footnote)
              .foregroundStyle(Fieldwork.secondary)
          }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .disabled(working)
      .overlay {
        if working {
          ProgressView(tr("Getting ready…", "Gør klar…")).padding(24).fieldworkCard()
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button(tr("Import a scan folder", "Importér en scanningsmappe"), systemImage: "square.and.arrow.down") { importing = true }
            if houses.count == 1, let only = houses.first {
              Button(tr("Advanced", "Avanceret"), systemImage: "slider.horizontal.3") { path.append(.house(only.id)) }
            } else if houses.count > 1 {
              Menu(tr("Advanced", "Avanceret")) {
                ForEach(houses) { house in
                  Button(house.name) { path.append(.house(house.id)) }
                }
              }
            }
          } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
          }
          .accessibilityLabel(tr("More", "Mere"))
          .disabled(working)
        }
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink(value: HomeRoute.help) { Image(systemName: "questionmark.circle").frame(width: 44, height: 44) }
            .accessibilityLabel(tr("Help", "Hjælp"))
        }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
        switch result {
        case .success(let url): importFolder(url)
        case .failure(let e): error = e.localizedDescription
        }
      }
      .background(Fieldwork.paper).foregroundStyle(Fieldwork.ink)
      .navigationTitle("").navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) {
        Button(action: scanRoom) {
          Label(tr("Scan a room", "Scan et rum"), systemImage: "viewfinder")
        }
        .buttonStyle(FieldworkButtonStyle())
        .disabled(!canScan || working)
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 10)
        .background(Fieldwork.paper)
      }
      .navigationDestination(for: HomeRoute.self) { route in
        switch route {
        case .room(let houseID, let roomID):
          FieldworkRoomScreen(houseID: houseID, roomID: roomID, generation: generation, onCapture: startCapture)
        case .house(let id):
          HouseScreen(houseID: id, generation: generation, onCapture: startCapture, onGone: { path.removeAll(); reload() })
        case .help:
          AppHelpScreen()
        }
      }
      .onAppear(perform: reload)
      .alert(tr("Something went wrong", "Noget gik galt"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
        Button("OK") { error = nil }
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
          Button(tr("Open Settings", "Åbn Indstillinger")) {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
          }
        }
      } message: {
        Text(error ?? "")
      }
      .fullScreenCover(item: $capture, onDismiss: captureClosed) { controller in
        CaptureScreen(controller: controller) { capture = nil }
      }
    }
    .tint(Fieldwork.green)
    .preferredColorScheme(.light)
    .toolbarBackground(Fieldwork.paper, for: .navigationBar)
    .toolbarBackground(.visible, for: .navigationBar)
  }

  /// In the simulator's screenshot mode the screens look the way they do on a phone with LiDAR
  private var canScan: Bool {
    #if DEBUG
    if DemoGallery.screen != nil { return true }
    #endif
    return CaptureController.isSupported
  }

  private func folder(_ house: HouseProject, _ room: HouseProject.Room) -> URL? {
    guard let ref = room.active, let session = house.session(ref.session) else { return nil }
    return house.bundle(for: session).url
  }

  private func reload() {
    let all: [HouseProject] = HouseProject.all()
    houses = all
    // `-house <id>`: open that house directly (screenshots, debugging)
    let args = ProcessInfo.processInfo.arguments
    if path.isEmpty, !openedFromArgs, let i = args.firstIndex(of: "-house"), i + 1 < args.count {
      openedFromArgs = true
      path = [.house(args[i + 1])]
    }
    Task {
      let loaded: [String: Int] = await Task.detached(priority: .utility) { () -> [String: Int] in
        var out: [String: Int] = [:]
        for house in all {
          var manifests: [String: Manifest] = [:]
          for room in house.rooms {
            guard let ref = room.active, let session = house.session(ref.session) else { continue }
            if manifests[session.id] == nil { manifests[session.id] = house.bundle(for: session).manifest }
            let record: RoomRecord? = manifests[session.id]?.rooms.first { $0.index == ref.index }
            if let percent = record?.photographedPercent { out[house.id + "/" + room.id] = percent }
          }
        }
        return out
      }.value
      percents = loaded
    }
  }

  private func captureClosed() {
    generation += 1
    reload()
  }

  private func lastUse(_ house: HouseProject) -> Date {
    house.sessions.map(\.startedAt).max() ?? house.createdAt
  }

  /// The big button: a fresh scan in the home used last (made on the first scan)
  private func scanRoom() {
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      do {
        try await CaptureReadiness.prepare()
        let houseID: String
        if let recent = houses.max(by: { (a: HouseProject, b: HouseProject) -> Bool in lastUse(a) < lastUse(b) }) {
          houseID = recent.id
        } else {
          let house = try HouseProject.create(name: tr("My home", "Mit hjem"))
          try house.save()
          houseID = house.id
          reload()
        }
        capture = try CaptureController.start(houseID: houseID, zoneID: nil)
      } catch { self.error = error.localizedDescription }
    }
  }

  private func startCapture(houseID: String, zoneID: String?, newZone: String?, roomID: String? = nil) {
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      do {
        try await CaptureReadiness.prepare()
        capture = try CaptureController.start(houseID: houseID, zoneID: zoneID, newZone: newZone)
        if let roomID, let room = try HouseProject.load(id: houseID).rooms.first(where: { $0.id == roomID }) {
          capture?.selectedRoomID = room.id
          capture?.roomName = room.name
        }
      } catch { self.error = error.localizedDescription }
    }
  }

  private func importFolder(_ url: URL) {
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        _ = try await Task.detached(priority: .userInitiated) { try ScanImport.importFolder(url) }.value
        reload()
      } catch { self.error = error.localizedDescription }
    }
  }
}

/// One room on the front page: what it looks like, its name, and whether it's ready
struct RoomCard: View {
  let folder: URL?
  let index: Int
  let name: String
  let percent: Int?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Color(red: 0.925, green: 0.906, blue: 0.867)
        .frame(height: 130)
        .overlay(FieldworkThumbnail(folder: folder, index: index, fill: true))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      VStack(alignment: .leading, spacing: 4) {
        Text(name).font(.headline).foregroundStyle(Fieldwork.ink).lineLimit(1)
        RoomStatusLabel(percent: percent)
      }
      .padding(.horizontal, 4)
      .padding(.bottom, 2)
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .fieldworkCard()
    .contentShape(Rectangle())
  }
}

/// "Ready to send" or "Has gaps": from how much of the room the photos cover
struct RoomStatusLabel: View {
  let percent: Int?
  static let goodPercent = 70

  private var good: Bool { (percent ?? 0) >= Self.goodPercent }

  private var text: String {
    guard percent != nil else { return tr("Saved", "Gemt") }
    return good ? tr("Ready to send", "Klar til at sende") : tr("Has gaps – scan again", "Har huller – scan igen")
  }

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(percent == nil ? Fieldwork.rule : (good ? Fieldwork.mint : Fieldwork.amber)).frame(width: 7, height: 7)
      Text(text).font(.caption).foregroundStyle(Fieldwork.secondary).lineLimit(1).minimumScaleFactor(0.85)
    }
  }
}

/// A white card with a round icon, a title and one line
struct HowToRow: View {
  let icon: String
  let title: String
  let detail: String

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: icon)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(Fieldwork.green)
        .frame(width: 44, height: 44)
        .background(Fieldwork.green.opacity(0.10), in: Circle())
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.headline).foregroundStyle(Fieldwork.ink)
        Text(detail).font(.subheadline).foregroundStyle(Fieldwork.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .fieldworkCard(radius: 20)
  }
}

struct ShareSheet: UIViewControllerRepresentable {
  let items: [Any]
  func makeCoordinator() -> [URL] { items.compactMap { $0 as? URL } }
  static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: [URL]) {
    for url in coordinator { FolderZipper.removeArchive(url) }
  }
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: items, applicationActivities: nil)
  }
  func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

extension URL: @retroactive Identifiable {
  public var id: String { absoluteString }
}

extension CaptureController: Identifiable {}
