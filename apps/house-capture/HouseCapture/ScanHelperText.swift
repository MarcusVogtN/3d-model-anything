import Foundation

/// Every UI string of the scan helper, in one place so it can be translated (Danish next).
enum ScanHelperText {
  // warnings
  static let moveSlower = "Move slower"
  static let tooDark = "Too dark: turn on more lights"
  static let startDark = "Turn on the lights for the best result"
  static let glare = "Bright window/lamp in view: film at an angle or close the curtain"

  // hard spot steps
  static let fromAbove = "Hold the phone above it and look down"
  static let low = "Crouch down and film low"
  static let closeUp = "Move within 1 m and hold still for a close-up"
  static let holdStill = "Hold still for a close-up"
  static let stepCloser = "Step closer to it"
  static let pointAtIt = "Point the camera straight at it"
  static let farSide = "Walk around to the far side"
  static let rightSide = "Step to the right side"
  static let leftSide = "Step to the left side"
  static let walkToSpot = "Walk to the purple spot"
  static func hardSpot(_ action: String) -> String { "Purple spot: " + action }

  // objects (bed, sofa, chair, ...): rings on the floor
  static let orbitCloser = "Come within 1 m and walk slowly around it"
  static let orbitKeepGoing = "Good: keep walking slowly around it"
  // pull it out (a chair under a desk): asked after the room scan
  static func pullOutLater(_ name: String) -> String { name + ": other furniture hides it. You'll pull it out at the end" }
  static func pullOutTitle(_ name: String) -> String { "Pull the " + name.lowercased() + " out?" }
  static let pullOutDetail = "Other furniture hides part of it. Pull it about 1 m out to free floor, walk slowly around it, then put it back. About 1 minute."
  static let start = "Start"
  static let skip = "Skip"
  static func passPullOut(_ name: String) -> String { "Pull the " + name.lowercased() + " about 1 m out to free floor" }
  static func passPutBack(_ name: String) -> String { "Done! Put the " + name.lowercased() + " back on the blue ring" }
  static func passStep(_ stage: ObjectCheck.PassStage) -> String {
    switch stage {
    case .pullOut: return "1/3 Pull it out"
    case .walk: return "2/3 Walk around it"
    case .putBack: return "3/3 Put it back"
    case .done, .cancelled: return ""
    }
  }
  static func passButton(_ stage: ObjectCheck.PassStage) -> String {
    switch stage {
    case .pullOut: return "It's out"
    case .walk: return "Done"
    default: return "It's back"
    }
  }
  static let cancel = "Cancel"
  static let detailCloseUp = "Go within 80 cm of it and hold still for a detail photo"
  static func object(_ name: String, _ action: String) -> String { name + ": " + action }
  static func walkTo(_ name: String) -> String { "Walk to the " + name.lowercased() + " with the orange ring" }
  static let nameBed = "Bed"
  static let nameSofa = "Sofa"
  static let nameChair = "Chair"
  static let nameTable = "Table"
  static let nameStorage = "Cabinet"
  static let nameTV = "TV"
  static let nameFridge = "Fridge"
  static let nameThing = "Object"
  static func list(_ names: [String]) -> String {
    names.count <= 1 ? (names.first ?? "") : names.dropLast().joined(separator: ", ") + " and " + names.last!
  }

  // finishing
  static func almostDone(spots: Int, objects: [String]) -> String {
    if !objects.isEmpty {
      return spots == 0 ? "Almost done: film around the " + list(objects).lowercased()
        : "Almost done: " + list(objects).lowercased() + " and \(spots) spot\(spots == 1 ? "" : "s") need more photos"
    }
    return almostDone(spots: spots)
  }
  static let objectsDetail = "Follow the orange ring and walk slowly around it (about 40 s each), then go close for a few detail photos. The app takes the photos itself. The ring turns green when it's done."
  static func almostDone(spots: Int) -> String {
    spots == 0 ? "Almost done: some areas need more photos"
      : spots == 1 ? "Almost done: 1 spot needs a closer look"
      : "Almost done: \(spots) spots need a closer look"
  }
  static let almostDoneDetail = "Purple spots are hard for the scanner. The app shows you where to go and takes the photos itself."
  static let showMe = "Show me"
  static let finishAnyway = "Finish anyway"
  static let allDone = "All done"
  static let legendHardSpot = "hard spot"
  static let legendObject = "walk around"
}
