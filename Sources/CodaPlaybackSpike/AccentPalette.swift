import SwiftUI

/// An sRGB colour.
struct ArtworkColor: Hashable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  /// Coda's teal, `#2B7A82`: the accent when there is no cover.
  static let fallback = ArtworkColor(red: 43.0 / 255.0, green: 122.0 / 255.0, blue: 130.0 / 255.0)
  static let brandAction = ArtworkColor(red: 0.82, green: 0.58, blue: 0.20)

  var color: Color { Color(red: red, green: green, blue: blue) }
}

/// Every colour Coda paints from one cover (BP-COL-2): a pure function of the accent picked from it, rounded to
/// 8 bits, and the accent's kind. Coda for Android uses the same numbers. Only `ThemeModel` hands it to views.
struct AccentPalette: Hashable, Sendable {
  /// Fills and symbols.
  let raw: ArtworkColor
  /// Text: at least 7 : 1 on the window's base.
  let text: ArtworkColor
  /// A glyph or label on a `raw` fill.
  let onAccent: ArtworkColor
  /// The backdrop's glows, and the factor their opacities are multiplied by.
  let backdrop: ArtworkColor
  let backdropStrength: Double
  /// The tint of the playback capsule's glass.
  let glass: ArtworkColor

  static let brand = AccentPalette(ArtworkAccentSelector.brandSelection)

  init(_ accent: ArtworkAccentSelection) {
    let picked = Self.rounded((accent.color.red, accent.color.green, accent.color.blue))
    let color = (picked.red, picked.green, picked.blue)
    let (lightness, chroma, hue) = Self.oklch(color)
    // `fill` decides between a white and a dark glyph: the picked colour, or a grey cover's near-white fill.
    let fill: RGB
    let raw: RGB
    let text: RGB
    switch accent.kind {
    case .neutral, .tintedNeutral:
      fill = Self.inGamut(0.88, min(chroma, 0.10), hue)
      raw = fill
      text = Self.inGamut(0.77, min(chroma, 0.12), hue)
    case .chromatic, .brand:
      let rawChroma = min(chroma, 0.13)
      fill = color
      raw = Self.inGamut(min(max(lightness, 0.62), 0.70), rawChroma, hue)
      text = Self.inGamut(0.75, min(1.1 * rawChroma, 0.11), hue)
    }
    self.raw = Self.rounded(raw)
    self.text = Self.rounded(text)
    // Black at 82 % on the fill, as the opaque colour that gives.
    onAccent = Self.luminance(fill) <= 0.46
      ? ArtworkColor(red: 1, green: 1, blue: 1)
      : Self.rounded((raw.0 * (1 - 0.82), raw.1 * (1 - 0.82), raw.2 * (1 - 0.82)))
    let glow = Self.glow(color, kind: accent.kind)
    backdrop = Self.rounded(glow.color)
    backdropStrength = glow.strength
    let (glassHue, glassSaturation, _) = Self.hsb((self.raw.red, self.raw.green, self.raw.blue))
    glass = Self.rounded(Self.rgb(glassHue, min(glassSaturation, 0.14), 0.12))
  }

  // MARK: Formula

  private typealias RGB = (Double, Double, Double)

  /// Half to even, as the Android app and the golden rows round.
  private static func rounded(_ color: RGB) -> ArtworkColor {
    func channel(_ value: Double) -> Double {
      (min(max(value, 0), 1) * 255).rounded(.toNearestOrEven) / 255
    }
    return ArtworkColor(red: channel(color.0), green: channel(color.1), blue: channel(color.2))
  }

  private static func luminance(_ color: RGB) -> Double {
    0.2126 * OKLab.linearized(color.0) + 0.7152 * OKLab.linearized(color.1) + 0.0722 * OKLab.linearized(color.2)
  }

  private static func oklch(_ color: RGB) -> (lightness: Double, chroma: Double, hue: Double) {
    let lab = OKLab(red: color.0, green: color.1, blue: color.2)
    return (lab.lightness, hypot(lab.a, lab.b), atan2(lab.b, lab.a))
  }

  /// Lowers the chroma in steps, lightness and hue kept, until the colour fits sRGB.
  private static func inGamut(_ lightness: Double, _ chroma: Double, _ hue: Double) -> RGB {
    var chroma = chroma
    while chroma > 0 {
      let linear = OKLab(lightness: lightness, a: chroma * cos(hue), b: chroma * sin(hue)).linearRGB
      let range = -1e-4...1 + 1e-4
      if range.contains(linear.0), range.contains(linear.1), range.contains(linear.2) { return encoded(linear) }
      chroma -= 0.002
    }
    return encoded(OKLab(lightness: lightness, a: 0, b: 0).linearRGB)
  }

  private static func encoded(_ linear: RGB) -> RGB {
    func channel(_ value: Double) -> Double { value > 0 ? OKLab.encoded(value) : 0 }
    return (channel(linear.0), channel(linear.1), channel(linear.2))
  }

  /// The glows' colour, in HSB with the hue kept, and their strength.
  private static func glow(
    _ color: RGB, kind: ArtworkAccentSelectionKind
  ) -> (color: RGB, strength: Double) {
    let (hue, saturation, value) = hsb(color)
    let kind = kind == .chromatic && saturation < 0.12 ? .neutral : kind
    switch kind {
    case .tintedNeutral: return (rgb(hue, min(saturation, 0.22), 0.60), 0.7)
    case .neutral: return (rgb(hue, min(saturation, 0.04), 0.60), 0.5)
    case .chromatic, .brand:
      return (rgb(hue, min(saturation, 0.55), min(max(value, 0.50), 0.70)), value < 0.25 ? 0.6 : 1)
    }
  }

  private static func hsb(_ color: RGB) -> (hue: Double, saturation: Double, value: Double) {
    let (r, g, b) = color
    let high = max(r, g, b)
    let low = min(r, g, b)
    guard high > low else { return (0, 0, high) }
    let range = high - low
    let (rc, gc, bc) = ((high - r) / range, (high - g) / range, (high - b) / range)
    var hue = r == high ? bc - gc : g == high ? 2 + rc - bc : 4 + gc - rc
    hue /= 6
    if hue < 0 { hue += 1 }
    return (hue, range / high, high)
  }

  private static func rgb(_ hue: Double, _ saturation: Double, _ value: Double) -> RGB {
    guard saturation > 0 else { return (value, value, value) }
    let sector = Int(hue * 6)
    let fraction = hue * 6 - Double(sector)
    let p = value * (1 - saturation)
    let q = value * (1 - saturation * fraction)
    let t = value * (1 - saturation * (1 - fraction))
    switch sector % 6 {
    case 0: return (value, t, p)
    case 1: return (q, value, p)
    case 2: return (p, value, t)
    case 3: return (p, q, value)
    case 4: return (t, p, value)
    default: return (value, p, q)
    }
  }
}

/// A colour in OKLab, the space the accent is picked and its palette is made in.
struct OKLab {
  let lightness: Double
  let a: Double
  let b: Double

  init(lightness: Double, a: Double, b: Double) {
    self.lightness = lightness
    self.a = a
    self.b = b
  }

  init(red: Double, green: Double, blue: Double) {
    let (r, g, b) = (Self.linearized(red), Self.linearized(green), Self.linearized(blue))
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    self.b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
  }

  /// Linear sRGB; outside 0...1 when the colour doesn't fit.
  var linearRGB: (Double, Double, Double) {
    let lRoot = lightness + 0.3963377774 * a + 0.2158037573 * b
    let mRoot = lightness - 0.1055613458 * a - 0.0638541728 * b
    let sRoot = lightness - 0.0894841775 * a - 1.2914855480 * b
    let (l, m, s) = (lRoot * lRoot * lRoot, mRoot * mRoot * mRoot, sRoot * sRoot * sRoot)
    return (
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    )
  }

  static func linearized(_ component: Double) -> Double {
    component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
  }

  static func encoded(_ component: Double) -> Double {
    component <= 0.0031308 ? 12.92 * component : 1.055 * pow(component, 1 / 2.4) - 0.055
  }
}
