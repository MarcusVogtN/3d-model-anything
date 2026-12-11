import ARKit
import RoomPlan
import SwiftUI

/// Full-screen capture: one pass per room. The camera with the dot mesh over it, one
/// instruction at a time, and one big button.
struct CaptureScreen: View {
  @ObservedObject var controller: CaptureController
  let onClose: () -> Void
  @State private var reviewing = false
  @State private var confirmClose = false
  @State private var almostDone = false
  @State private var almostDoneSpots = 0
  @State private var almostDoneObjects: [String] = []
  @State private var pullOutAsk: ScanHelper.PullOut?
  /// after a room is saved: the person chose to scan one more room
  @State private var nextRoom = false
  @State private var helping = false
  @State private var pausedForHelp = false
  @FocusState private var nameFocused: Bool
  @Environment(\.scenePhase) private var scenePhase

  static var roomSuggestions: [String] {
    [
      tr("Living room", "Stue"), tr("Bedroom", "Soveværelse"), tr("Kitchen", "Køkken"), tr("Bathroom", "Badeværelse"),
      tr("Hallway", "Entré"), tr("Office", "Kontor"), tr("Kids' room", "Børneværelse"), tr("Dining room", "Spisestue"),
      tr("Basement", "Kælder"),
    ]
  }

  private var scanning: Bool { controller.phase == .scanning }

  var body: some View {
    ZStack {
      ARViewContainer(view: controller.scanView.view).ignoresSafeArea()
      if scanning, controller.captureReady, !controller.paused {
        ScanHelperGuide(helper: controller.scanHelper)
      }

      VStack(spacing: 10) {
        topBar
        if let notice = controller.notice {
          CaptureNotice(text: notice).transition(.opacity)
        }
        Spacer(minLength: 0)
        if scanning, let issue = controller.trackingIssue {
          TrackingIssueCard(message: issue.message, photo: controller.recoveryPhoto, onSave: controller.finishRoom)
            .padding(.horizontal, 12)
        }
        if let warning = controller.lastWarning {
          CaptureWarning(text: warning).padding(.horizontal, 12)
        }
        bottomPanel
      }
      .animation(.easeInOut(duration: 0.3), value: controller.notice)
    }
    .confirmationDialog(tr("Leave this scan?", "Forlad scanningen?"), isPresented: $confirmClose, titleVisibility: .visible) {
      if !controller.rooms.isEmpty && controller.phase == .betweenRooms {
        Button(saveAndCloseTitle) {
          Task { await controller.finishSession() }
        }
      }
      Button(discardTitle, role: .destructive) {
        controller.abandon()
        onClose()
      }
      Button(tr("Keep scanning", "Fortsæt scanningen"), role: .cancel) {}
    }
    .sheet(isPresented: $almostDone) { almostDoneSheet }
    .sheet(item: $pullOutAsk) { pullOutSheet($0) }
    .sheet(isPresented: $reviewing) {
      if let source = controller.reviewSource {
        NavigationStack { ScanReview(source: source).toolbar { Button(tr("Done", "Færdig")) { reviewing = false } } }
      }
    }
    .sheet(isPresented: $helping, onDismiss: helpClosed) { helpSheet }
    .onChange(of: controller.phase) { old, next in
      // a room was just saved: show "saved" first, not the next room's name picker
      if old == .finishingRoom, next == .betweenRooms { nextRoom = false }
    }
    .onAppear { controller.begin() }
    .onChange(of: scenePhase) { _, phase in
      // leaving the app interrupts the camera: don't keep counting coverage across the gap
      if phase != .active { controller.pause() }
    }
    .statusBarHidden()
  }

  private var saveAndCloseTitle: String {
    let n: Int = controller.rooms.count
    return n == 1 ? tr("Save the room and finish", "Gem rummet, og afslut") : tr("Save \(n) rooms and finish", "Gem \(n) rum, og afslut")
  }

  private var discardTitle: String {
    let n: Int = controller.rooms.count
    if n == 0 { return tr("Throw this scan away", "Kassér scanningen") }
    return n == 1 ? tr("Throw away the scan and its room", "Kassér scanningen og dens rum") : tr("Throw away the scan and its \(n) rooms", "Kassér scanningen og dens \(n) rum")
  }

  // MARK: top

  private var topBar: some View {
    CaptureTopBar(
      roomName: scanning ? controller.roomName : nil,
      percent: controller.stats.percent,
      onClose: { if controller.phase == .done { onClose() } else { confirmClose = true } },
      onHelp: openHelp)
  }

  private func openHelp() {
    if scanning, !controller.paused {
      controller.pause()
      pausedForHelp = true
    }
    helping = true
  }

  private func helpClosed() {
    if pausedForHelp, controller.phase == .scanning, controller.paused { controller.resume() }
    pausedForHelp = false
  }

  /// "?" during a scan: the five steps, plus the two things that left the main screen
  private var helpSheet: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text(tr("How to scan", "Sådan scanner du")).font(.title2.weight(.bold)).foregroundStyle(Fieldwork.ink)
        HowToScanSteps()
        if scanning {
          Button {
            controller.takePhoto()
            helping = false
          } label: {
            Label(tr("Take an extra photo now", "Tag et ekstra billede nu"), systemImage: "camera")
          }
          .buttonStyle(FieldworkButtonStyle(filled: false))
          .disabled(!controller.canTakePhoto)
        }
        if controller.hasGhost, controller.alignment.method == "relocalized" {
          Toggle(tr("Show my earlier scan", "Vis min tidligere scanning"), isOn: $controller.ghostVisible)
            .font(.body.weight(.medium))
            .foregroundStyle(Fieldwork.ink)
            .tint(Fieldwork.green)
            .padding(.horizontal, 18)
            .frame(minHeight: 56)
            .background(Fieldwork.card, in: Capsule())
        }
        Button(tr("Got it", "Forstået")) { helping = false }
          .buttonStyle(FieldworkButtonStyle())
      }
      .padding(20)
    }
    .background(Fieldwork.paper)
    .environment(\.colorScheme, .light)
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }

  // MARK: bottom

  @ViewBuilder
  private var bottomPanel: some View {
    switch controller.phase {
    case .relocalizing:
      RelocalizationPanel(controller: controller).padding(.bottom, 8)
    case .betweenRooms:
      if controller.sessionNeedsRestart {
        CaptureSheet {
          SheetHeader(
            icon: "exclamationmark.triangle.fill", iconColor: Fieldwork.amber,
            title: tr("The scan stopped", "Scanningen stoppede"),
            detail: tr("The phone lost its place in the room. What you scanned is saved. To scan more, start a new scan afterwards.",
                       "Telefonen mistede sin plads i rummet. Det, du har scannet, er gemt. Start en ny scanning bagefter, hvis du vil scanne mere."))
          Button(tr("Save and close", "Gem og luk")) { Task { await controller.finishSession() } }
            .buttonStyle(FieldworkButtonStyle())
        }
      } else if let last = controller.rooms.last, !nextRoom {
        savedPanel(last)
      } else {
        namePanel
      }
    case .scanning:
      if controller.paused { pausedPanel } else { scanControls }
    case .finishingRoom:
      CaptureStatus(text: tr("Saving \(controller.roomName)…", "Gemmer \(controller.roomName)…"))
    case .finishing:
      CaptureStatus(text: controller.finishingStep.isEmpty ? tr("Saving…", "Gemmer…") : controller.finishingStep)
    case .done:
      CaptureSheet {
        SheetHeader(
          icon: "checkmark", iconColor: Fieldwork.mint,
          title: tr("All saved", "Alt er gemt"),
          detail: tr("You'll find the room on the front page. Open it and tap Send scan.",
                     "Du finder rummet på forsiden. Åbn det, og tryk på Send scanning."))
        Button(tr("Close", "Luk"), action: onClose).buttonStyle(FieldworkButtonStyle())
      }
    case .failed(let message):
      CaptureSheet {
        SheetHeader(
          icon: "exclamationmark.triangle.fill", iconColor: Fieldwork.amber,
          title: tr("Couldn't save the scan", "Scanningen kunne ikke gemmes"),
          detail: tr("Free up some storage on the phone, then try again. Keep this screen open – nothing is lost.",
                     "Frigør lidt plads på telefonen, og prøv igen. Lad denne skærm være åben – intet går tabt."))
        Text(message).font(.footnote).foregroundStyle(Fieldwork.secondary).frame(maxWidth: .infinity, alignment: .center)
        Button(tr("Try again", "Prøv igen")) { Task { await controller.finishSession() } }.buttonStyle(FieldworkButtonStyle())
        Button(tr("Close", "Luk"), action: onClose).buttonStyle(FieldworkButtonStyle(filled: false))
      }
    }
  }

  /// Right after a room is saved: done, or one more room
  private func savedPanel(_ last: RoomRecord) -> some View {
    CaptureSheet {
      SheetHeader(
        icon: "checkmark", iconColor: Fieldwork.mint,
        title: tr("\(last.name) is saved", "\(last.name) er gemt"),
        detail: controller.requiresFreshScan
          ? tr("Nice work. To scan another room, tap I'm done and start a new scan.",
               "Godt gået. Vil du scanne et rum mere, så tryk på Jeg er færdig, og start en ny scanning.")
          : tr("Nice work. Want to scan the room next door too?", "Godt gået. Vil du også scanne rummet ved siden af?"))
      Button {
        Task { await controller.finishSession() }
      } label: {
        Label(tr("I'm done", "Jeg er færdig"), systemImage: "checkmark")
      }
      .buttonStyle(FieldworkButtonStyle())
      if !controller.requiresFreshScan {
        Button {
          nextRoom = true
        } label: {
          Label(tr("Scan the next room", "Scan det næste rum"), systemImage: "viewfinder")
        }
        .buttonStyle(FieldworkButtonStyle(filled: false))
      }
      HStack {
        if controller.reviewSource != nil {
          Button(tr("Look at it in 3D", "Se den i 3D")) { reviewing = true }
        }
        Spacer()
        Button(tr("Redo this room", "Tag rummet om"), action: controller.discardLastRoom)
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Fieldwork.secondary)
      .padding(.horizontal, 6)
    }
  }

  /// Before a room: pick its name with one tap
  private var namePanel: some View {
    CaptureSheet {
      Text(tr("Which room is this?", "Hvilket rum er det?"))
        .font(.title2.weight(.bold))
        .foregroundStyle(Fieldwork.ink)
      if controller.rooms.isEmpty, controller.alignment.method == "relocalized" {
        Text(tr("You're lined up with your earlier scan – it shows as a faint green.",
                "Du er på linje med din tidligere scanning – den vises som svag grøn."))
          .font(.footnote)
          .foregroundStyle(Fieldwork.secondary)
      }
      FlowLayout(spacing: 8) {
        // rooms scanned here before come first: picking one scans it again
        ForEach(controller.existingRooms) { existing in
          Button {
            controller.selectRoom(existing)
          } label: {
            RoomChip(name: existing.name, selected: controller.selectedRoomID != nil && controller.roomName == existing.name, rescan: true)
          }
          .buttonStyle(.plain)
        }
        ForEach(suggestions, id: \.self) { name in
          Button {
            controller.selectedRoomID = nil
            controller.roomName = name
            nameFocused = false
          } label: {
            RoomChip(name: name, selected: controller.selectedRoomID == nil && controller.roomName == name, rescan: false)
          }
          .buttonStyle(.plain)
        }
      }
      TextField(tr("Or type a name…", "Eller skriv et navn…"), text: $controller.roomName)
        .font(.body)
        .foregroundStyle(Fieldwork.ink)
        .submitLabel(.go)
        .focused($nameFocused)
        .onSubmit(controller.startRoom)
        .padding(.horizontal, 18)
        .frame(height: 50)
        .background(Fieldwork.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Fieldwork.rule, lineWidth: 1))
      if controller.selectedRoomID != nil {
        Text(tr("This replaces your earlier scan of \(controller.roomName). The old one is kept in its history.",
                "Dette erstatter din tidligere scanning af \(controller.roomName). Den gamle gemmes i historikken."))
          .font(.footnote)
          .foregroundStyle(Fieldwork.secondary)
      }
      if controller.rooms.isEmpty, !nameFocused {
        HStack(spacing: 8) {
          ScanTip(icon: "lightbulb", text: tr("Lights on", "Tænd lyset"))
          ScanTip(icon: "sparkles", text: tr("Tidy up a bit", "Ryd lidt op"))
          ScanTip(icon: "tortoise", text: tr("Move slowly", "Gå langsomt"))
        }
      }
      Button {
        controller.startRoom()
      } label: {
        Label(tr("Start scanning", "Start scanningen"), systemImage: "viewfinder")
      }
      .buttonStyle(FieldworkButtonStyle())
      .disabled(!controller.canStartRoom)
      if !controller.rooms.isEmpty {
        Button(tr("Back", "Tilbage")) { nextRoom = false }
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Fieldwork.secondary)
          .frame(maxWidth: .infinity)
      }
    }
  }

  private var suggestions: [String] {
    Self.roomSuggestions.filter { (n: String) -> Bool in
      if scannedHere(n) { return false }
      let key: String = HouseProject.roomKey(n)
      return !controller.existingRoomNames.contains { (existing: String) -> Bool in HouseProject.roomKey(existing) == key }
    }
  }

  private func scannedHere(_ name: String) -> Bool {
    controller.rooms.contains { HouseProject.roomKey($0.name) == HouseProject.roomKey(name) }
  }

  private var pausedPanel: some View {
    CaptureSheet {
      SheetHeader(
        icon: "pause.fill", iconColor: Fieldwork.rule,
        title: tr("Paused", "På pause"),
        detail: tr("Keep the phone pointed at the room, so it doesn't lose its place.",
                   "Hold telefonen rettet mod rummet, så den ikke mister sin plads."))
      Button {
        controller.resume()
      } label: {
        Label(tr("Continue scanning", "Fortsæt scanningen"), systemImage: "play.fill")
      }
      .buttonStyle(FieldworkButtonStyle())
      Button(tr("Finish room", "Afslut rummet"), action: controller.finishRoom)
        .buttonStyle(FieldworkButtonStyle(filled: false))
    }
  }

  private var scanControls: some View {
    VStack(spacing: 10) {
      if controller.captureReady {
        // one instruction at a time: the scan helper's hint first, else the app's own guidance
        ScanHelperHUD(helper: controller.scanHelper, fallback: guidance)
        ObjectPassCard(helper: controller.scanHelper)
      } else {
        InstructionCard(instruction: ScanInstruction(
          icon: "viewfinder", title: tr("Getting ready…", "Gør klar…"),
          detail: tr("Hold the phone up and look around the room.", "Hold telefonen op, og kig rundt i rummet.")))
      }
      CaptureControls(ready: controller.quality.ready, onPause: controller.pause, onFinish: finishTapped)
    }
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
  }

  /// What the instruction card says when the scan helper has nothing more urgent
  private var guidance: ScanInstruction {
    Self.guidance(percent: controller.stats.percent, ready: controller.quality.ready,
                  plateau: controller.coveragePlateau, roomPlan: controller.instruction)
  }

  static func guidance(percent: Int, ready: Bool, plateau: Bool, roomPlan: String?) -> ScanInstruction {
    if ready {
      return ScanInstruction(
        icon: "checkmark", title: tr("The room is done", "Rummet er færdigt"),
        detail: tr("Tap Finish room to save it.", "Tryk på Afslut rummet for at gemme det."), tone: .ready)
    }
    if plateau {
      return ScanInstruction(
        icon: "checkmark", title: tr("You can finish now", "Du kan afslutte nu"),
        detail: tr("It isn't getting much better. Tap Finish room.", "Det bliver ikke meget bedre. Tryk på Afslut rummet."))
    }
    if let text = roomPlan, !text.isEmpty {
      return ScanInstruction(icon: "viewfinder", title: text, detail: "")
    }
    if percent < 15 {
      return ScanInstruction(
        icon: "viewfinder", title: tr("Turn the white dots green", "Gør de hvide prikker grønne"),
        detail: tr("Point at walls, floor and furniture. Move slowly.", "Peg på vægge, gulv og møbler. Gå langsomt."))
    }
    if percent < 80 {
      return ScanInstruction(
        icon: "viewfinder", title: tr("Keep going – look for white dots", "Bliv ved – kig efter hvide prikker"),
        detail: tr("White dots still need a look. Green is done.", "Hvide prikker mangler stadig. Grøn er færdig."))
    }
    return ScanInstruction(
      icon: "viewfinder", title: tr("Almost there", "Næsten færdig"),
      detail: tr("Find the last white dots – also low down and up high.", "Find de sidste hvide prikker – også lavt og højt."))
  }

  /// Before finishing: one simple sheet when hard spots or big gaps remain. Never blocks finishing.
  private func finishTapped() {
    let helper = controller.scanHelper
    if helper.pass != nil { helper.cancelPass() } // finishing ends a pass that is still running
    // first: movable things hidden by other furniture (one at a time; Skip moves on)
    if !helper.guiding, helper.pass == nil, let ask = helper.pullOuts.first {
      pullOutAsk = ask
      return
    }
    let gaps = controller.stats.percent < ScanHelper.finishGapPercent
    if !helper.guiding, helper.openSpots > 0 || helper.openObjects > 0 || gaps {
      almostDoneSpots = helper.openSpots
      almostDoneObjects = helper.openObjectNames
      almostDone = true
    } else {
      controller.finishRoom()
    }
  }

  private func pullOutSheet(_ ask: ScanHelper.PullOut) -> some View {
    VStack(spacing: 14) {
      SheetHeader(icon: "chair.fill", iconColor: Fieldwork.amber, title: ScanHelperText.pullOutTitle(ask.name), detail: ScanHelperText.pullOutDetail)
      Button {
        pullOutAsk = nil
        controller.scanHelper.startPass(ask.id)
      } label: {
        Text(ScanHelperText.start)
      }
      .buttonStyle(FieldworkButtonStyle())
      Button(ScanHelperText.skip) {
        pullOutAsk = nil
        controller.scanHelper.skipPullOut(ask.id)
        // then the next ask (or the usual finish check), after this sheet has closed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { finishTapped() }
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Fieldwork.secondary)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Fieldwork.paper)
    .environment(\.colorScheme, .light)
    .presentationDetents([.height(380)])
    .presentationDragIndicator(.visible)
  }

  private var almostDoneSheet: some View {
    VStack(spacing: 14) {
      SheetHeader(
        icon: "scope", iconColor: Fieldwork.amber,
        title: ScanHelperText.almostDone(spots: almostDoneSpots, objects: almostDoneObjects),
        detail: almostDoneObjects.isEmpty ? ScanHelperText.almostDoneDetail : ScanHelperText.objectsDetail)
      Button {
        almostDone = false
        controller.scanHelper.startGuide()
      } label: {
        Label(ScanHelperText.showMe, systemImage: "scope")
      }
      .buttonStyle(FieldworkButtonStyle())
      Button(ScanHelperText.finishAnyway) {
        almostDone = false
        controller.finishRoom()
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Fieldwork.secondary)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Fieldwork.paper)
    .environment(\.colorScheme, .light)
    .presentationDetents([.height(360)])
    .presentationDragIndicator(.visible)
  }
}

// MARK: - pieces (plain values in, so they can be shown without a camera)

/// Close, the room's name with its progress, and help
struct CaptureTopBar: View {
  var roomName: String?
  var percent: Int
  var onClose: () -> Void
  var onHelp: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Button(action: onClose) { GlassIcon(systemName: "xmark") }
        .accessibilityLabel(tr("Close", "Luk"))
      Spacer(minLength: 0)
      if let roomName {
        HStack(spacing: 9) {
          CoverageRing(percent: percent, showsNumber: false).frame(width: 20, height: 20)
          Text(roomName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.white).lineLimit(1)
          Text("\(percent)%").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Fieldwork.mint)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Fieldwork.glass, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(roomName), \(percent) percent done", "\(roomName), \(percent) procent færdig"))
      }
      Spacer(minLength: 0)
      Button(action: onHelp) { GlassIcon(systemName: "questionmark") }
        .accessibilityLabel(tr("Help", "Hjælp"))
    }
    .padding(.horizontal, 14)
    .padding(.top, 6)
  }
}

/// Pause and the one big button
struct CaptureControls: View {
  var ready: Bool
  var onPause: () -> Void
  var onFinish: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Button(action: onPause) { GlassIcon(systemName: "pause.fill", size: 56) }
        .accessibilityLabel(tr("Pause", "Pause"))
      Button(action: onFinish) {
        if ready {
          Label(tr("Finish room", "Afslut rummet"), systemImage: "checkmark")
        } else {
          Text(tr("Finish room", "Afslut rummet"))
        }
      }
      .buttonStyle(CaptureButtonStyle(ready: ready))
    }
    .frame(maxWidth: 520)
  }
}

/// A paper sheet that rises from the bottom of the camera view
struct CaptureSheet<Content: View>: View {
  @ViewBuilder var content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Capsule().fill(Fieldwork.rule).frame(width: 40, height: 5).frame(maxWidth: .infinity)
      content()
    }
    .padding(.horizontal, 20)
    .padding(.top, 10)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
        .fill(Fieldwork.paper)
        .ignoresSafeArea(edges: .bottom))
    .environment(\.colorScheme, .light)
  }
}

/// Round icon, a title and one or two lines, centred
struct SheetHeader: View {
  var icon: String
  var iconColor: Color
  var title: String
  var detail: String

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: icon)
        .font(.system(size: 24, weight: .bold))
        .foregroundStyle(Fieldwork.ink)
        .frame(width: 60, height: 60)
        .background(iconColor, in: Circle())
      Text(title).font(.title3.weight(.bold)).foregroundStyle(Fieldwork.ink).multilineTextAlignment(.center)
      if !detail.isEmpty {
        Text(detail).font(.subheadline).foregroundStyle(Fieldwork.secondary).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 4)
  }
}

struct RoomChip: View {
  var name: String
  var selected: Bool
  var rescan: Bool

  var body: some View {
    HStack(spacing: 6) {
      if rescan { Image(systemName: "arrow.triangle.2.circlepath").font(.caption.weight(.semibold)) }
      Text(name).font(.subheadline.weight(.medium))
    }
    .padding(.horizontal, 15)
    .frame(height: 40)
    .foregroundStyle(selected ? Color.white : Fieldwork.ink)
    .background(selected ? Fieldwork.green : Fieldwork.card, in: Capsule())
    .overlay(Capsule().strokeBorder(Fieldwork.rule, lineWidth: selected ? 0 : 1))
    .contentShape(Capsule())
  }
}

struct ScanTip: View {
  var icon: String
  var text: String

  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Fieldwork.green)
      Text(text).font(.caption.weight(.medium)).foregroundStyle(Fieldwork.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 10)
    .background(Fieldwork.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}

/// Short good news at the top ("Everything is covered")
struct CaptureNotice: View {
  var text: String
  var body: some View {
    Label(text, systemImage: "checkmark.circle.fill")
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Fieldwork.ink)
      .padding(.horizontal, 14)
      .frame(minHeight: 36)
      .background(Fieldwork.mint, in: Capsule())
      .padding(.horizontal, 14)
  }
}

/// Something went wrong, in plain words
struct CaptureWarning: View {
  var text: String
  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: "exclamationmark.triangle.fill").font(.subheadline)
      Text(text).font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .foregroundStyle(Fieldwork.ink)
    .padding(14)
    .frame(maxWidth: 520, alignment: .leading)
    .background(Fieldwork.amber, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }
}

/// The phone lost its place: where to point it, and a way out
struct TrackingIssueCard: View {
  var message: String
  var photo: URL?
  var onSave: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(tr("Finding your place again", "Finder din plads igen"), systemImage: "location.viewfinder")
        .font(.headline)
      Text(message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
      if let photo, let image = UIImage(contentsOfFile: photo.path) {
        HStack(spacing: 12) {
          Image(uiImage: image).resizable().scaledToFill().frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          Text(tr("Point the phone at this view again and move slowly.", "Peg telefonen mod dette igen, og bevæg den langsomt."))
            .font(.footnote)
        }
      }
      Text(tr("Your photos are safe. Scanning continues by itself.", "Dine billeder er gemt. Scanningen fortsætter af sig selv."))
        .font(.footnote)
        .opacity(0.75)
      Button(tr("Save what I have", "Gem det, jeg har"), action: onSave)
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Fieldwork.ink.opacity(0.12), in: Capsule())
    }
    .foregroundStyle(Fieldwork.ink)
    .padding(16)
    .frame(maxWidth: 520, alignment: .leading)
    .background(Fieldwork.amber, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
  }
}

/// "Saving…"
struct CaptureStatus: View {
  var text: String
  var body: some View {
    HStack(spacing: 12) {
      ProgressView().tint(Color.white)
      Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
    }
    .padding(.horizontal, 20)
    .frame(minHeight: 56)
    .background(Fieldwork.glass, in: Capsule())
    .padding(.bottom, 12)
  }
}

/// Continue: find your place in the zone's saved map
private struct RelocalizationPanel: View {
  @ObservedObject var controller: CaptureController

  private var r: CaptureController.Relocalization { controller.reloc }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text(title).font(.headline)
        Spacer()
        if r.seconds > 0 { Text("\(r.seconds) s").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
      }
      Text(message).font(.subheadline)
      if r.stage == .checking {
        ProgressView(value: Double(r.progress))
          .tint(Fieldwork.mint)
        if let c = r.check, c.known > 0 {
          Text("\(Int((c.wallKnown > 0 ? c.wallFraction : c.inlierFraction) * 100))% of the walls you see match\(c.median.map { String(format: " · off by %.1f cm", $0 * 100) } ?? "")")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
          if c.needsCorner {
            Text("Now pan across a corner, a door frame or some furniture: one flat wall can't show whether it's slid sideways.")
              .font(.caption.weight(.semibold))
          } else if c.wallKnown < 100 {
            Text("Aim at walls and furniture you scanned before (not just the floor).")
              .font(.caption.weight(.semibold))
          }
        }
      }
      Text(r.tracking + " · " + r.reference).font(.caption).foregroundStyle(.secondary)
      if !controller.landmarks.isEmpty, r.stage == .searching || r.stage == .mismatch {
        Text("Spots you scanned before:").font(.caption.weight(.semibold))
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(controller.landmarks, id: \.self) { LandmarkThumb(url: $0) }
          }
        }
      }
      if r.seconds >= 20 || r.timedOut || r.stage == .mismatch {
        tips
      }
      if r.timedOut, r.stage != .mismatch {
        Text("Still can't find where you are.").font(.subheadline.weight(.semibold))
        HStack {
          Button("Keep trying", action: controller.keepTrying).buttonStyle(.bordered)
          Spacer()
          Button("Start a fresh scan", action: controller.startUnaligned).buttonStyle(.borderedProminent)
        }
      } else {
        HStack {
          if r.stage == .mismatch {
            Button("Try again", action: controller.retryRelocalization).buttonStyle(.borderedProminent)
          }
          Spacer()
          if r.seconds >= 20 || r.stage == .mismatch || isFailed {
            Button("Start a fresh scan", action: controller.startUnaligned).buttonStyle(.bordered)
          }
        }
      }
    }
    .padding(20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(Fieldwork.ink)
    .tint(Fieldwork.green)
    .background(Fieldwork.paper, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    .environment(\.colorScheme, .light)
    .padding(.horizontal, 10)
  }

  private var isFailed: Bool {
    if case .failed = r.stage { return true }
    return false
  }

  private var title: String {
    switch r.stage {
    case .loadingMap: "Loading \(controller.zoneName)…"
    case .searching: "Continue in \(controller.zoneName)"
    case .checking: "Found it: checking the fit"
    case .mismatch: "This doesn't line up"
    case .done: "Lined up"
    case .failed: "Can't continue from the saved map"
    }
  }

  private var message: String {
    switch r.stage {
    case .loadingMap: "Reading the saved map."
    case .searching: "Point at an area you already scanned and move slowly. When the phone recognizes it, your earlier scan appears in green."
    case .checking: "Hold on the area you scanned before. The green should sit right on the walls and furniture."
    case .mismatch: "The phone thinks it knows this place, but the green doesn't sit on the real surfaces. Try again from a spot with lots of detail, or start unaligned."
    case .done: ""
    case .failed(let m): m + " You can still scan: the session gets its own frame. Use Connect room afterward to align it with another room."
    }
  }

  private var tips: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("• Turn on the same lights as last time.")
      Text("• Stand where you scanned before, like a doorway or a corner with furniture, 1–2 m back, and pan slowly.")
      Text("• Bare walls and floors don't work; aim at shelves, pictures, door frames.")
      Text("• Things moved since last time? Aim at something that didn't.")
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }
}

/// One earlier photo, loaded off main
private struct LandmarkThumb: View {
  let url: URL
  @State private var image: CGImage?
  var body: some View {
    Group {
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFill()
      } else {
        Color.gray.opacity(0.3)
      }
    }
    .frame(width: 84, height: 112)
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .task {
      let u = url
      image = await Task.detached(priority: .utility) { PriorPhotos.thumbnail(u) }.value
    }
  }
}

/// "Relocalized ±2 cm" / "Unaligned" / "First in area"
struct AlignmentBadge: View {
  var alignment: HouseProject.Alignment
  var body: some View {
    let (text, color): (String, Color) = switch alignment.method {
    case "first": ("New scan", Fieldwork.secondary)
    case "relocalized": (alignment.residualMeters.map { String(format: "Matched ±%.1f cm", $0 * 100) } ?? "Matched", Fieldwork.green)
    case "unaligned": ("Not connected yet", Color(red: 0.72, green: 0.45, blue: 0.0))
    case "manual", "icp": ("Connected", Fieldwork.green)
    default: (alignment.method, .gray)
    }
    Text(text)
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 6).padding(.vertical, 2)
      .background(color.opacity(0.14), in: Capsule())
      .foregroundStyle(color)
  }
}

/// Percent photographed, as a ring
struct CoverageRing: View {
  var percent: Int
  var showsNumber = true
  var body: some View {
    ZStack {
      Circle().stroke(.white.opacity(0.25), lineWidth: showsNumber ? 5 : 3)
      Circle()
        .trim(from: 0, to: CGFloat(min(100, percent)) / 100)
        .stroke(Fieldwork.mint, style: StrokeStyle(lineWidth: showsNumber ? 5 : 3, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.easeOut(duration: 0.4), value: percent)
      if showsNumber { Text("\(percent)%").font(.caption2.monospacedDigit().weight(.bold)) }
    }
  }
}

/// Hosts the scan's ARSCNView (camera + coverage mesh + RoomPlan outlines)
struct ARViewContainer: UIViewRepresentable {
  let view: ARSCNView
  func makeUIView(context: Context) -> ARSCNView { view }
  func updateUIView(_ uiView: ARSCNView, context: Context) {}
}
