import Foundation

/// Every UI string of the scan helper, in one place. English, or Danish when the phone is Danish.
/// The words match what is on screen: white dots turn green, yellow marks show where to go.
enum ScanHelperText {
  // warnings (title + one line that says why)
  static let moveSlower = tr("Slow down a little", "Lidt langsommere")
  static let moveSlowerDetail = tr("Photos get blurry when the phone moves fast.", "Billederne bliver uskarpe, når telefonen bevæger sig hurtigt.")
  static let tooDark = tr("It's too dark here", "Her er for mørkt")
  static let tooDarkDetail = tr("Turn on more lights or open the curtains.", "Tænd mere lys, eller træk gardinerne fra.")
  static let startDark = tr("Turn on the lights", "Tænd lyset")
  static let startDarkDetail = tr("A bright room gives a much better scan.", "Et lyst rum giver en meget bedre scanning.")
  static let glare = tr("Strong light in the picture", "Skarpt lys i billedet")
  static let glareDetail = tr("Film the window or lamp from the side instead.", "Film vinduet eller lampen fra siden i stedet.")
  /// the second line under a warning
  static func detail(forWarning text: String) -> String {
    if text == moveSlower { return moveSlowerDetail }
    if text == tooDark { return tooDarkDetail }
    if text == startDark { return startDarkDetail }
    if text == glare { return glareDetail }
    return ""
  }

  // steps for a yellow spot or a piece of furniture
  static let fromAbove = tr("Hold the phone above it and look down", "Hold telefonen over den, og film ned")
  static let low = tr("Crouch down and film it from low", "Sæt dig på hug, og film lavt")
  static let closeUp = tr("Go close – about one arm's length – and hold still", "Gå tæt på – cirka en armslængde – og hold stille")
  static let holdStill = tr("Hold still for a moment", "Hold stille et øjeblik")
  static let stepCloser = tr("Step closer", "Gå tættere på")
  static let pointAtIt = tr("Point the camera straight at it", "Peg kameraet lige på den")
  static let farSide = tr("Walk around to the other side", "Gå om på den anden side")
  static let rightSide = tr("Take a step to the right", "Tag et skridt til højre")
  static let leftSide = tr("Take a step to the left", "Tag et skridt til venstre")
  static let walkToSpot = tr("Walk to the yellow spot", "Gå hen til den gule plet")
  static func hardSpot(_ action: String) -> String { action }
  /// the second line under a yellow-spot or furniture step
  static let targetDetail = tr("The yellow mark turns green when it's done.", "Det gule mærke bliver grønt, når det er klaret.")

  // furniture (bed, sofa, chair, ...): rings on the floor
  static let orbitCloser = tr("Go close and walk slowly around it", "Gå tæt på, og gå langsomt rundt om den")
  static let orbitKeepGoing = tr("Good – keep walking slowly around it", "Godt – bliv ved med at gå langsomt rundt om den")
  // pull it out (a chair under a desk): asked after the room scan
  static func pullOutLater(_ name: String) -> String {
    tr(name + ": hidden by other furniture. You'll pull it out at the end", name + ": gemt bag andre møbler. Du trækker den ud til sidst")
  }
  static func pullOutTitle(_ name: String) -> String { tr("Pull " + the(name) + " out?", "Vil du trække " + the(name) + " ud?") }
  static let pullOutDetail = tr(
    "Other furniture hides part of it. Pull it about 1 m out, walk slowly around it, then put it back. It takes about a minute.",
    "Andre møbler skjuler noget af den. Træk den cirka 1 m ud, gå langsomt rundt om den, og sæt den tilbage. Det tager cirka et minut.")
  static let start = tr("Start", "Start")
  static let skip = tr("Skip", "Spring over")
  static func passPullOut(_ name: String) -> String { tr("Pull " + the(name) + " about 1 m out", "Træk " + the(name) + " cirka 1 m ud") }
  static func passPutBack(_ name: String) -> String {
    tr("Done! Put " + the(name) + " back on the white ring", "Færdig! Sæt " + the(name) + " tilbage på den hvide ring")
  }
  static func passStep(_ stage: ObjectCheck.PassStage) -> String {
    switch stage {
    case .pullOut: return tr("Step 1 of 3: pull it out", "Trin 1 af 3: træk den ud")
    case .walk: return tr("Step 2 of 3: walk around it", "Trin 2 af 3: gå rundt om den")
    case .putBack: return tr("Step 3 of 3: put it back", "Trin 3 af 3: sæt den tilbage")
    case .done, .cancelled: return ""
    }
  }
  static func passButton(_ stage: ObjectCheck.PassStage) -> String {
    switch stage {
    case .pullOut: return tr("It's out", "Den er ude")
    case .walk: return tr("Done", "Færdig")
    default: return tr("It's back", "Den er tilbage")
    }
  }
  static let cancel = tr("Cancel", "Annuller")
  static let detailCloseUp = tr("Go very close and hold still for a detail photo", "Gå helt tæt på, og hold stille til et nærbillede")
  static func object(_ name: String, _ action: String) -> String { name + ": " + lowerFirst(action) }
  static func walkTo(_ name: String) -> String { tr("Walk to " + the(name), "Gå hen til " + the(name)) }
  static let nameBed = tr("Bed", "Seng")
  static let nameSofa = tr("Sofa", "Sofa")
  static let nameChair = tr("Chair", "Stol")
  static let nameTable = tr("Table", "Bord")
  static let nameStorage = tr("Cabinet", "Skab")
  static let nameTV = tr("TV", "Tv")
  static let nameFridge = tr("Fridge", "Køleskab")
  static let nameThing = tr("Object", "Genstand")
  /// "the chair" / "stolen"
  static func the(_ name: String) -> String {
    guard Lang.danish else { return "the " + name.lowercased() }
    switch name {
    case nameBed: return "sengen"
    case nameSofa: return "sofaen"
    case nameChair: return "stolen"
    case nameTable: return "bordet"
    case nameStorage: return "skabet"
    case nameTV: return "tv'et"
    case nameFridge: return "køleskabet"
    default: return "genstanden"
    }
  }
  static func lowerFirst(_ s: String) -> String {
    guard let first = s.first else { return s }
    return first.lowercased() + s.dropFirst()
  }
  static func list(_ names: [String]) -> String {
    names.count <= 1 ? (names.first ?? "") : names.dropLast().joined(separator: ", ") + tr(" and ", " og ") + names.last!
  }

  // finishing
  static func almostDone(spots: Int, objects: [String]) -> String {
    if !objects.isEmpty {
      let things: String = list(objects.map { the($0) })
      return tr("Almost done – walk around " + things, "Næsten færdig – gå rundt om " + things)
    }
    return almostDone(spots: spots)
  }
  static let objectsDetail = tr(
    "Follow the yellow ring and walk slowly around it. The app takes the photos itself. The ring turns green when it's done.",
    "Følg den gule ring, og gå langsomt rundt om den. Appen tager selv billederne. Ringen bliver grøn, når den er klaret.")
  static func almostDone(spots: Int) -> String {
    if spots == 0 { return tr("Some places still have white dots", "Nogle steder har stadig hvide prikker") }
    if spots == 1 { return tr("1 spot is still missing", "1 sted mangler stadig") }
    return tr("\(spots) spots are still missing", "\(spots) steder mangler stadig")
  }
  static let almostDoneDetail = tr(
    "The app shows you where to go and takes the photos itself. It only takes a moment.",
    "Appen viser dig, hvor du skal gå hen, og tager selv billederne. Det tager kun et øjeblik.")
  static let showMe = tr("Show me where", "Vis mig hvor")
  static let finishAnyway = tr("Finish anyway", "Afslut alligevel")
  static let allDone = tr("Everything is covered", "Alt er dækket")
  static let legendHardSpot = tr("look here", "kig her")
  static let legendObject = tr("walk around", "gå rundt om")
}
