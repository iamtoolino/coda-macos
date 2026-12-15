import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Accent palette")
struct AccentPaletteTests {
  private static func color(_ hex: String) -> ArtworkColor {
    let value = UInt32(hex, radix: 16)!
    return ArtworkColor(
      red: Double(value >> 16) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
  }

  private static func hex(_ color: ArtworkColor) -> String {
    [color.red, color.green, color.blue].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
  }

  struct Row: Sendable {
    let picked: String
    let kind: ArtworkAccentSelectionKind
    let raw, text: String?
    let onAccent, backdrop: String
    let strength: Double

    init(
      _ picked: String, _ kind: ArtworkAccentSelectionKind, _ raw: String?, _ text: String?, _ onAccent: String,
      _ backdrop: String, _ strength: Double
    ) {
      (self.picked, self.kind, self.raw, self.text) = (picked, kind, raw, text)
      (self.onAccent, self.backdrop, self.strength) = (onAccent, backdrop, strength)
    }
  }

  /// Shared with Coda's other implementations of the palette: the numbers are part of the rule.
  @Test(
    "BP-COL-2: golden rows",
    arguments: [
      Row("9B8354", .chromatic, "9B8354", "C6AA75", "FFFFFF", "9B8354", 1),
      Row("C74A47", .chromatic, "C8635E", "EC928B", "FFFFFF", "B25350", 1),
      Row("356381", .chromatic, "5E8CAC", "80B5DA", "FFFFFF", "3A6581", 1),
      Row("595E67", .tintedNeutral, "D2D8E2", "AFB4BF", "262729", "848C99", 0.7),
      Row("5D5D5D", .neutral, "D7D7D7", "B4B4B4", "272727", "999999", 0.5),
      Row("D0D0D0", .neutral, "D7D7D7", "B4B4B4", "272727", "999999", 0.5),
      Row("808080", .chromatic, "868686", "AEAEAE", "FFFFFF", "999999", 0.5),
      Row("2B7A82", .brand, "47949C", "68BEC7", "FFFFFF", "3A7B82", 1),
      Row("E8D44A", .chromatic, "B0A02E", "BDB059", "201D08", "B2A650", 1),
      // Either side of the luminance at which a glyph turns dark.
      Row("E6AA3C", .chromatic, "CA932E", "D4A558", "FFFFFF", "B29050", 1),
      Row("E6AB3C", .chromatic, "C9942D", "D3A658", "241B08", "B29050", 1),
      Row("729423", .chromatic, nil, nil, "FFFFFF", "7C9443", 1),
      Row("565E6B", .tintedNeutral, nil, nil, "25272A", "7B8699", 0.7),
      Row("AE6D9B", .chromatic, nil, nil, "FFFFFF", "AE6D9B", 1),
      // On a rounding boundary.
      Row("000333", .chromatic, nil, nil, "FFFFFF", "393D80", 0.6),
    ])
  func goldenRows(_ row: Row) {
    let palette = AccentPalette(ArtworkAccentSelection(color: Self.color(row.picked), kind: row.kind))
    if let raw = row.raw { #expect(Self.hex(palette.raw) == raw) }
    if let text = row.text { #expect(Self.hex(palette.text) == text) }
    #expect(Self.hex(palette.onAccent) == row.onAccent)
    #expect(Self.hex(palette.backdrop) == row.backdrop)
    #expect(palette.backdropStrength == row.strength)
  }

  @Test("BP-COL-2: the controls' glass is nearly black in the fill's hue")
  func glass() {
    #expect(Self.hex(AccentPalette.brand.glass) == "1A1E1F")
    let grey = AccentPalette(ArtworkAccentSelection(color: Self.color("5D5D5D"), kind: .neutral))
    #expect(Self.hex(grey.glass) == "1F1F1F")
  }

  @Test("BP-COL-2: text is at least 7 : 1 on the window's base, and grey stays grey, in steps of 5")
  func sweep() {
    func luminance(_ color: ArtworkColor) -> Double {
      0.2126 * OKLab.linearized(color.red) + 0.7152 * OKLab.linearized(color.green)
        + 0.0722 * OKLab.linearized(color.blue)
    }
    func isGrey(_ color: ArtworkColor) -> Bool {
      let channels = [color.red, color.green, color.blue]
      return (channels.max()! - channels.min()!) * 255 <= 1.01
    }
    let base = luminance(Self.color("090B0D"))
    let steps = stride(from: 0.0, through: 255, by: 5).map { $0 / 255 }
    var worst = Double.infinity
    var greysAreGrey = true
    for red in steps {
      for green in steps {
        for blue in steps {
          for kind in [ArtworkAccentSelectionKind.chromatic, .tintedNeutral, .neutral] {
            let color = ArtworkColor(red: red, green: green, blue: blue)
            let palette = AccentPalette(ArtworkAccentSelection(color: color, kind: kind))
            worst = min(worst, (luminance(palette.text) + 0.05) / (base + 0.05))
            if red == green, green == blue {
              greysAreGrey = greysAreGrey && isGrey(palette.raw) && isGrey(palette.text) && isGrey(palette.backdrop)
            }
          }
        }
      }
    }
    #expect(worst >= 7)
    #expect(greysAreGrey)
  }
}
