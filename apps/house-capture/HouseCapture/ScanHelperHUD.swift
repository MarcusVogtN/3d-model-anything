import SwiftUI

/// What the one instruction card says
struct ScanInstruction: Equatable {
  enum Tone { case guide, target, warning, ready }
  var icon: String
  var title: String
  var detail: String
  var tone: Tone = .guide
}

/// The one big card over the camera: an icon, what to do, and one line of why
struct InstructionCard: View {
  let instruction: ScanInstruction

  private var warning: Bool { instruction.tone == .warning }

  private var iconColor: Color {
    switch instruction.tone {
    case .guide: return Color.white
    case .target, .ready, .warning: return Fieldwork.ink
    }
  }

  private var iconBackground: Color {
    switch instruction.tone {
    case .guide: return Color.white.opacity(0.16)
    case .target: return Fieldwork.amber
    case .ready: return Fieldwork.mint
    case .warning: return Color.white.opacity(0.55)
    }
  }

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: instruction.icon)
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(iconColor)
        .frame(width: 46, height: 46)
        .background(iconBackground, in: Circle())
      VStack(alignment: .leading, spacing: 3) {
        Text(instruction.title)
          .font(.headline)
          .foregroundStyle(warning ? Fieldwork.ink : Color.white)
          .fixedSize(horizontal: false, vertical: true)
        if !instruction.detail.isEmpty {
          Text(instruction.detail)
            .font(.subheadline)
            .foregroundStyle(warning ? Fieldwork.ink.opacity(0.78) : Color.white.opacity(0.78))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .frame(maxWidth: 520, alignment: .leading)
    .background(warning ? Fieldwork.amber : Fieldwork.glass, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(warning ? 0 : 0.14), lineWidth: 1))
    .accessibilityElement(children: .combine)
  }
}

/// One instruction at a time over the camera: the scan helper's hint if it has one
/// (too dark > move slower > bright window > yellow spot / furniture), else the app's own guidance
struct ScanHelperHUD: View {
  @ObservedObject var helper: ScanHelper
  /// shown when the helper has nothing to say
  var fallback: ScanInstruction

  private var current: ScanInstruction {
    guard let h = helper.hint else { return fallback }
    if h.warning {
      return ScanInstruction(icon: h.icon, title: h.text, detail: ScanHelperText.detail(forWarning: h.text), tone: .warning)
    }
    return ScanInstruction(icon: "scope", title: h.text, detail: ScanHelperText.targetDetail, tone: .target)
  }

  var body: some View {
    InstructionCard(instruction: current)
      .animation(.easeInOut(duration: 0.2), value: current)
  }
}

/// The "pull it out" pass: which of the 3 steps, a button to move on by hand, and Cancel
struct ObjectPassCard: View {
  @ObservedObject var helper: ScanHelper

  var body: some View {
    if let p = helper.pass {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(p.name).font(.caption).foregroundStyle(Color.white.opacity(0.7))
          Text(ScanHelperText.passStep(p.stage)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
        }
        Spacer(minLength: 6)
        Button(ScanHelperText.cancel) { helper.cancelPass() }
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color.white.opacity(0.8))
        Button { helper.passNext() } label: {
          Text(ScanHelperText.passButton(p.stage))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Fieldwork.ink)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Fieldwork.amber, in: Capsule())
        }
      }
      .padding(.vertical, 10)
      .padding(.horizontal, 16)
      .frame(maxWidth: 520)
      .background(Fieldwork.glass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Fieldwork.amber.opacity(0.7), lineWidth: 1.5))
    }
  }
}

/// "Show me where": a pulsing yellow ring on the spot, or an arrow at the screen edge pointing to it
struct ScanHelperGuide: View {
  @ObservedObject var helper: ScanHelper
  @State private var pulse = false

  var body: some View {
    GeometryReader { geo in
      if helper.guiding {
        if let p = helper.guidePoint {
          ZStack {
            Circle().stroke(Color.black.opacity(0.25), lineWidth: 8)
            Circle().stroke(Fieldwork.amber, lineWidth: 5)
          }
          .frame(width: 76, height: 76)
          .scaleEffect(pulse ? 1.2 : 0.88)
          .opacity(pulse ? 0.65 : 1)
          .position(p)
          .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
          }
        } else if let a = helper.guideAngle {
          let size: CGSize = geo.size
          let rx: CGFloat = size.width / 2 - 44
          let ry: CGFloat = size.height / 2 - 150
          let x: CGFloat = size.width / 2 + rx * CGFloat(cos(a))
          let y: CGFloat = size.height / 2 + ry * CGFloat(sin(a))
          Image(systemName: "arrow.right")
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(Fieldwork.ink)
            .frame(width: 58, height: 58)
            .background(Fieldwork.amber, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 2))
            .shadow(color: Color.black.opacity(0.3), radius: 8, x: 0, y: 3)
            .rotationEffect(.radians(a))
            .position(x: x, y: y)
        }
      }
    }
    .allowsHitTesting(false)
    .ignoresSafeArea()
  }
}
