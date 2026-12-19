import SwiftUI

/// A set of original tour-print designs. The band selects the colour pair,
/// the title selects the cutting pattern. No album artwork or network needed.
struct RecordPrint: Equatable, Sendable {
  let tint: UInt32
  let paper: UInt32
  let motif: Int
  let angle: Int
  private static let inks: [(UInt32, UInt32)] = [
    (0xFFC559, 0xD43B25), (0xD8ECBB, 0x09896F), (0xB0D5FF, 0x4341C2),
    (0xFFDCB8, 0xE44861), (0xF5D4FF, 0x8B3AA7), (0xAEEBFF, 0x0076AA),
    (0xF8EEA9, 0xD47718), (0xFFC1A6, 0xA61B29), (0xDDE0D9, 0x596872),
    (0xEBEDA7, 0x829A22), (0xFFDCB7, 0xE96316), (0xA5F5E9, 0x226592),
  ]
  init(_ song: Song) {
    func seed(_ s: String) -> Int {
      let n = s.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
      return Int(n)
    }
    let cut = seed(song.id)
    (tint, paper) = Self.inks[seed(song.artist) % Self.inks.count]
    motif = cut % 8
    angle = cut / 11 % 56 - 28
  }
  var accent: Color { Color(rgb: tint) }
  var shade: Color { Color(rgb: paper) }
}

struct RecordSleeve: View, Equatable {
  let design: RecordPrint
  init(_ song: Song) { design = RecordPrint(song) }
  var body: some View {
    Canvas { context, size in
      let k = min(size.width, size.height) / 48
      context.translateBy(x: (size.width - 48 * k) / 2, y: (size.height - 48 * k) / 2)
      context.scaleBy(x: k, y: k)
      let rect = CGRect(x: 0, y: 0, width: 48, height: 48)
      let cut = Path(roundedRect: rect, cornerRadius: 5.2)
      let bright = design.accent
      let shade = design.shade
      let ink = Color(rgb: 0x0C0914)
      var print = context
      print.clip(to: cut)
      print.fill(
        cut,
        with: .linearGradient(
          Gradient(colors: [bright, shade, ink]),
          startPoint: CGPoint(x: 6, y: 0), endPoint: CGPoint(x: 45, y: 57)))
      print.translateBy(x: 24, y: 24)
      print.rotate(by: .degrees(Double(design.angle)))
      func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
      }
      switch design.motif {
      case 0:
        // Sunset over a cut-paper skyline.
        print.fill(disc(0, -3, 15), with: .color(bright))
        for i in 0..<7 {
          let y = CGFloat(3 * i - 4)
          print.fill(
            Path(CGRect(x: -16, y: y, width: 32, height: CGFloat(i + 1) * 0.34)),
            with: .color(shade))
        }
        print.fill(
          StageInk.polygon([
            (-36, 8), (-17, 5), (-13, 10), (-3, 4), (7, 12), (21, 3), (36, 8), (36, 38), (-36, 38),
          ]), with: .color(ink))
      case 1:
        print.fill(disc(0, 0, 20), with: .color(ink))
        for i in 0..<4 {
          print.stroke(
            disc(0, 0, CGFloat(10 + i * 2)), with: .color(bright.opacity(0.23)), lineWidth: 0.45)
        }
        print.fill(disc(0, 0, 7.4), with: .color(bright))
        print.fill(disc(0, 0, 1.7), with: .color(ink))
        for sign: CGFloat in [-1, 1] {
          print.fill(
            StageInk.polygon([(sign * 9, -3), (sign * 19, -6), (sign * 15, 11), (sign * 7, 6)]),
            with: .color(.white.opacity(0.14)))
        }
      case 2:
        print.fill(disc(0, 0, 20), with: .color(ink.opacity(0.78)))
        for i in -3...3 {
          let r = CGFloat(10 + i * 3)
          print.stroke(disc(CGFloat(i) * 2, CGFloat(-i), r), with: .color(bright), lineWidth: 1.55)
        }
      case 3:
        for i in -3...3 {
          let x = CGFloat(i * 10)
          print.fill(
            StageInk.polygon([(x - 30, -35), (x - 25, -35), (x + 18, 35), (x + 13, 35)]),
            with: .color(ink.opacity(0.73)))
        }
        print.fill(
          StageInk.polygon([(-3, -21), (12, -21), (2, -4), (13, -4), (-8, 22), (-2, 3), (-13, 3)]),
          with: .color(bright))
      case 4:
        print.fill(disc(-2, 1, 18), with: .color(ink))
        print.fill(StageInk.star(CGPoint(x: -2, y: 0), 16, inner: 0.43), with: .color(bright))
        print.stroke(
          StageInk.star(CGPoint(x: -2, y: 0), 22, inner: 0.45),
          with: .color(bright.opacity(0.9)), lineWidth: 0.8)
      case 5:
        print.fill(disc(6, -6, 10), with: .color(bright))
        for i in 0..<4 {
          let y = CGFloat(i * 7 - 20)
          print.fill(
            StageInk.polygon([
              (-41, y + 32), (-7, y), (4, y + 12), (12, y + 4),
              (43, y + 30), (43, 44), (-41, 44),
            ]), with: .color(ink.opacity(0.54)))
        }
      case 6:
        print.fill(disc(-1, 0, 17), with: .color(bright))
        for i in 0..<9 {
          let x = CGFloat(i * 6 - 26)
          print.fill(
            StageInk.polygon([
              (x - 9, -38), (x - 5, -38), (x + 10, 5), (x + 5, 38), (x + 2, 38), (x + 5, 5),
            ]), with: .color(ink))
        }
      default:
        for i in 0..<14 {
          let a = Double(i) * .pi / 7
          print.fill(
            StageInk.polygon([
              (0, 2), (39 * cos(a), 39 * sin(a)),
              (39 * cos(a + 0.23), 39 * sin(a + 0.23)),
            ]), with: .color(ink.opacity(0.8)))
        }
        print.fill(disc(0, 2, 7), with: .color(ink))
        print.fill(disc(0, 2, 4.6), with: .color(bright))
      }
      context.stroke(cut, with: .color(.white.opacity(0.24)), lineWidth: 0.58)
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct SongFavorite: View {
  let id: String
  @AppStorage("fav") private var saved = "|"
  private var key: String { "|" + id + "|" }
  private var marked: Bool { saved.contains(key) }
  @Environment(\.quietStage) private var quiet
  var body: some View {
    Button {
      saved = marked ? saved.replacingOccurrences(of: key, with: "|") : saved + id + "|"
    } label: {
      Image(systemName: marked ? "heart.fill" : "heart")
        .font(.stage(.heading))
        .foregroundStyle(marked ? StageInk.honey : StageInk.silver)
        .contentTransition(.symbolEffect(.replace))
        .animation(quiet ? nil : .easeInOut(duration: 0.18), value: marked)
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }.accessibilityLabel("Favorite song").accessibilityAddTraits(marked ? .isSelected : []).selectionFeedback(marked)
  }
}
