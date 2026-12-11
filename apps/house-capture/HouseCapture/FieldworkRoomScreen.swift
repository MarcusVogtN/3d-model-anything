import SwiftUI

/// One saved room: look at it, send it, or scan it again
struct FieldworkRoomScreen: View {
  let houseID: String
  let roomID: String
  let generation: Int
  let onCapture: (String, String?, String?, String?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var house: HouseProject?
  @State private var manifests: [String: Manifest] = [:]
  @State private var sharing: URL?
  @State private var busy = false
  @State private var error: String?
  @State private var renaming = false
  @State private var name = ""
  @State private var deleting = false
  @State private var deletingScan: HouseProject.RoomRef?
  @State private var historyOpen = false
  @State private var connecting = false
  private var room: HouseProject.Room? { house?.rooms.first { $0.id == roomID } }

  var body: some View {
    ScrollView {
      if let house, let room {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 4) {
            Text(room.name).font(.largeTitle.weight(.bold))
            if let active = room.active {
              Text(tr("Scanned ", "Scannet ") + active.capturedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(Fieldwork.secondary)
            }
          }
          if let active = room.active, let session = house.session(active.session) {
            let record: RoomRecord? = manifests[active.session]?.rooms.first { $0.index == active.index }
            FieldworkRoomPreview(source: source(house, room, session, active))
              .id("\(active.session)/\(active.index)")
            statusRow(record?.photographedPercent)
            HStack(spacing: 10) {
              MetricCard(value: record?.photographedPercent.map { "\($0)%" } ?? "–", label: tr("covered", "dækket"))
              MetricCard(value: record?.detailPhotos.map(String.init) ?? "–", label: tr("photos", "billeder"))
              MetricCard(value: record.map { String($0.objects) } ?? "–", label: tr("furniture", "møbler"))
            }
            VStack(spacing: 10) {
              Button { share(house.bundle(for: session), active.index, room.name) } label: {
                Label(busy ? tr("Getting it ready…", "Gør den klar…") : tr("Send scan", "Send scanning"), systemImage: "paperplane.fill")
              }.buttonStyle(FieldworkButtonStyle()).disabled(busy)
              Button { onCapture(house.id, nil, nil, room.id) } label: {
                Label(tr("Scan again", "Scan igen"), systemImage: "arrow.clockwise")
              }.buttonStyle(FieldworkButtonStyle(filled: false)).disabled(!CaptureController.isSupported || busy)
            }
            .padding(.top, 4)
          } else {
            VStack(spacing: 14) {
              Image(systemName: "viewfinder").font(.system(size: 40, weight: .light)).foregroundStyle(Fieldwork.green)
              Text(tr("This room has no scan yet", "Dette rum har ingen scanning endnu")).font(.headline)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 40).fieldworkCard()
            Button { onCapture(house.id, nil, nil, room.id) } label: {
              Label(tr("Scan this room", "Scan dette rum"), systemImage: "viewfinder")
            }.buttonStyle(FieldworkButtonStyle()).disabled(!CaptureController.isSupported)
          }
        }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 32)
      } else { ProgressView().padding(40) }
    }
    .background(Fieldwork.paper).foregroundStyle(Fieldwork.ink)
    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button(tr("Rename", "Omdøb"), systemImage: "pencil") { name = room?.name ?? ""; renaming = true }
          Button(tr("Earlier scans", "Tidligere scanninger"), systemImage: "clock") { historyOpen = true }
          Button(tr("Connect to another room", "Forbind med et andet rum"), systemImage: "link") { connecting = true }
          Button(tr("Delete room", "Slet rum"), systemImage: "trash", role: .destructive) { deleting = true }
        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }.accessibilityLabel(tr("More", "Mere"))
      }
    }
    .navigationDestination(isPresented: $historyOpen) {
      ScrollView {
        if let house, let room { history(house, room) }
      }
      .background(Fieldwork.paper).foregroundStyle(Fieldwork.ink)
      .navigationTitle(tr("Earlier scans", "Tidligere scanninger")).navigationBarTitleDisplayMode(.inline)
    }
    .navigationDestination(isPresented: $connecting) {
      if let house, let room { RoomConnection(house: house, source: room, onSave: reload) }
    }
    .onAppear(perform: reload).onChange(of: generation) { _, _ in reload() }
    .sheet(item: $sharing) { ShareSheet(items: [$0]) }
    .alert(tr("Rename room", "Omdøb rum"), isPresented: $renaming) {
      TextField(tr("Room name", "Rummets navn"), text: $name)
      Button(tr("Save", "Gem")) { perform { try HouseProject.renameRoom(houseID: houseID, roomID: roomID, name: name) } }
      Button(tr("Cancel", "Annuller"), role: .cancel) {}
    }
    .confirmationDialog(tr("Delete this room?", "Slet dette rum?"), isPresented: $deleting, titleVisibility: .visible) {
      Button(tr("Delete room", "Slet rum"), role: .destructive) {
        perform { try HouseProject.moveRoomToTrash(houseID: houseID, roomID: roomID) }
      }
    } message: { Text(tr("You can get it back under Advanced › Recently Deleted.", "Du kan hente det igen under Avanceret › Slettet for nylig.")) }
    .confirmationDialog(tr("Delete this scan?", "Slet denne scanning?"), isPresented: Binding(get: { deletingScan != nil }, set: { if !$0 { deletingScan = nil } }), titleVisibility: .visible) {
      Button(tr("Delete scan", "Slet scanning"), role: .destructive) {
        if let ref = deletingScan { perform { try HouseProject.deleteScan(houseID: houseID, roomID: roomID, ref: ref) } }
        deletingScan = nil
      }
    }
    .alert(tr("Something went wrong", "Noget gik galt"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
      Button("OK") { error = nil }
    } message: { Text(error ?? "") }
  }

  private func statusRow(_ percent: Int?) -> some View {
    let good: Bool = (percent ?? 0) >= RoomStatusLabel.goodPercent
    let known: Bool = percent != nil
    let title: String = !known ? tr("Saved", "Gemt") : (good ? tr("Ready to send", "Klar til at sende") : tr("Some spots are missing", "Der mangler nogle steder"))
    let detail: String = !known ? tr("You can send this scan.", "Du kan sende denne scanning.")
      : (good ? tr("The whole room is covered.", "Hele rummet er dækket.") : tr("You can send it, or scan again for a better result.", "Du kan sende den, eller scanne igen for et bedre resultat."))
    return HStack(spacing: 12) {
      Image(systemName: good || !known ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
        .font(.title2)
        .foregroundStyle(good || !known ? Fieldwork.mint : Fieldwork.amber)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.subheadline).foregroundStyle(Fieldwork.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .fieldworkCard(radius: 20)
  }

  private func source(_ house: HouseProject, _ room: HouseProject.Room, _ session: HouseProject.Session, _ ref: HouseProject.RoomRef) -> PreviewSource {
    var source = PreviewSource.session(house, session)
    source.title = room.name
    source.rooms = source.rooms.filter { $0.index == ref.index }
    return source
  }
  private func history(_ house: HouseProject, _ room: HouseProject.Room) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      ForEach(Array(room.history.reversed().enumerated()), id: \.offset) { _, ref in
        VStack(alignment: .leading, spacing: 10) {
          Text(ref.capturedAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline.weight(.semibold))
          if ref == room.active { Label(tr("In use", "I brug"), systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Fieldwork.green) }
          ViewThatFits(in: .horizontal) {
            HStack { versionActions(house, room, ref) }
            VStack(alignment: .leading) { versionActions(house, room, ref) }
          }
        }
        FieldworkRule()
      }
    }.padding(.horizontal, 20).padding(.top, 18)
  }
  @ViewBuilder private func versionActions(_ house: HouseProject, _ room: HouseProject.Room, _ ref: HouseProject.RoomRef) -> some View {
    if let session = house.session(ref.session) {
      NavigationLink(tr("Look at it", "Se den")) { ScanVersionReview(house: house, room: room, ref: ref, session: session) }
        .buttonStyle(.bordered)
    }
    if ref != room.active {
      Button(tr("Use this scan", "Brug denne")) { perform { _ = try HouseProject.modify(houseID) { $0.setActive(room: roomID, ref) } } }.buttonStyle(.bordered)
    }
    Button(role: .destructive) { deletingScan = ref } label: { Image(systemName: "trash").frame(minWidth: 32, minHeight: 32) }
      .accessibilityLabel("Delete scan from \(ref.capturedAt.formatted())")
  }
  private func reload() {
    do {
      let h = try HouseProject.load(id: houseID)
      guard h.rooms.contains(where: { $0.id == roomID }) else { dismiss(); return }
      house = h
      Task {
        let records = await Task.detached(priority: .utility) { h.sessions.reduce(into: [String: Manifest]()) { $0[$1.id] = h.bundle(for: $1).manifest } }.value
        manifests = records
      }
    } catch { self.error = error.localizedDescription }
  }
  private func perform(_ action: () throws -> Void) {
    do { try action(); reload() } catch { self.error = error.localizedDescription }
  }
  private func share(_ bundle: ScanBundle, _ index: Int, _ name: String) {
    busy = true
    Task {
      let result = await Task.detached(priority: .userInitiated) { Result { try bundle.zippedRoom(index: index, name: name) } }.value
      busy = false
      switch result {
      case .success(let url): sharing = url
      case .failure(let err): error = err.localizedDescription
      }
    }
  }
}

/// A number with one word under it
struct MetricCard: View {
  let value: String
  let label: String

  var body: some View {
    VStack(spacing: 3) {
      Text(value).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Fieldwork.ink)
      Text(label).font(.caption).foregroundStyle(Fieldwork.secondary)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 14)
    .fieldworkCard(radius: 18)
  }
}

/// The room in 3D on a dark card; a tap opens the full viewer
private struct FieldworkRoomPreview: View {
  @StateObject private var model: PreviewModel
  @State private var expanded = false
  init(source: PreviewSource) { _model = StateObject(wrappedValue: PreviewModel(source: source)) }
  var body: some View {
    ZStack {
      Color(white: 0.07)
      if !expanded { PreviewSceneView(scene: model.scene).allowsHitTesting(false) }
      switch model.phase {
      case .loading:
        ProgressView(tr("Opening the room…", "Åbner rummet…")).tint(.white).foregroundStyle(.white).font(.subheadline)
      case .empty:
        VStack(spacing: 8) {
          Image(systemName: "cube.transparent").font(.system(size: 34, weight: .light))
          Text(tr("No 3D view for this scan", "Ingen 3D-visning af denne scanning")).font(.subheadline)
        }.foregroundStyle(.white.opacity(0.8))
      case .ready:
        VStack {
          Spacer()
          Label(tr("Tap to look around", "Tryk for at se dig omkring"), systemImage: "hand.tap")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Fieldwork.glass, in: Capsule())
            .padding(.bottom, 14)
        }
      }
    }
    .frame(height: 300)
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .onTapGesture { if model.phase == .ready { expanded = true } }
    .accessibilityAddTraits(.isButton)
    .accessibilityLabel(tr("Look around the room in 3D", "Se dig omkring i rummet i 3D"))
    .onAppear {
      model.scene.scene.background.contents = UIColor(white: 0.07, alpha: 1)
      model.scene.view.backgroundColor = .black
      model.start()
    }
    .onDisappear { if !expanded { model.cancelBake() } }
    .fullScreenCover(isPresented: $expanded, onDismiss: {
      if model.walkthrough { model.toggleWalkthrough() }
      if model.plan { model.togglePlan() }
      if model.style != .photo, model.styles.contains(.photo) { model.setStyle(.photo) }
      model.resetView()
    }) { PreviewScreen(model: model) }
  }
}
