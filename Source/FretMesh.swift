import CoreGraphics
import Foundation

/// A pinhole camera aimed at the strike line. Local coordinates are lateral
/// distance, distance along the strings towards the player, and height off
/// the board. The projection of a flat unit circle at the line is 27 by 17.
struct FretProjection: Sendable {
  static let pitch = Float(FretLayout.socketAspect)
  static let upright = (1 - pitch * pitch).squareRoot()
  static let focus = SIMD2<Float>(160, Float(FretLayout.center))
  static let depth: CGFloat = 1.85
  let anchor: SIMD4<Float>
  let basis: SIMD4<Float>
  var direction = SIMD2<Float>(0, 1)

  init(x: CGFloat, y: CGFloat, top: CGFloat, width: CGFloat = 1, length: CGFloat = 1) {
    let gradient = Self.gradient(top)
    let scale = 1 + (y - FretLayout.center) * gradient
    anchor = [Float(x), Float(y), Float(scale), Float(scale * gradient) * Self.pitch]
    basis = [Self.pitch, Self.upright, Float(width), Float(length)]
  }
  static func gradient(_ top: CGFloat) -> CGFloat {
    (1 - 1 / depth) / (FretLayout.center - top)
  }

  /// Matches fretVertex in Road.metal. The reciprocal is also used for
  /// perspective-correct interpolation in the independent software renderer.
  func project(_ point: SIMD3<Float>) -> SIMD3<Float> {
    let p = basis.x
    let c = basis.y
    let side = point.x * basis.z * direction.y + point.y * basis.w * direction.x
    let along = point.y * basis.w * direction.y - point.x * basis.z * direction.x
    let k = anchor.w * (along + point.z * (p / c))
    let scale = 1 / (1 - k)
    let local = SIMD2<Float>(side, along * p - point.z * c)
    let position = (SIMD2(anchor.x, anchor.y) - k * Self.focus + anchor.z * local) * scale
    return [position.x, position.y, scale]
  }
}

struct FretModel: Sendable {
  enum Kind: Int, CaseIterable, Sendable {
    case socket, gem, hammer, star, hammerStar, arrow, starArrow, mute, starMute, pulse, miss, link,
      led, energyRail, signal, aura, neck, fret, powerKey, powerWave, swipeTip, swipeTrail,
      spark, stringWave, arc, sleeve, dialShell, counterShell, grip, sustainContact
  }
  struct Vertex: Sendable {
    /// xyz is measured in world units. w is coverage at feathered edges.
    let point: SIMD4<Float>
    /// RGB is reflected light. w multiplies the lane's enamel colour.
    let surface: SIMD4<Float>
  }

  let vertices: [Vertex]
  let indices: [UInt16]
  let parts: [Range<Int>]
  let vertexSpans: [Range<Int>]
  static let shared = FretModel()

  private init() {
    var pen = Turning()
    var spans = [Range<Int>]()
    var ranges = [Range<Int>]()
    for kind in Kind.allCases {
      let start = pen.indices.count
      let first = pen.vertices.count
      switch kind {
      case .socket: pen.socket()
      case .sustainContact: pen.sustainContact()
      case .arrow, .starArrow: pen.arrow(star: kind == .starArrow)
      case .mute, .starMute: pen.mute(star: kind == .starMute)
      case .swipeTip: pen.swipeTip()
      case .swipeTrail: pen.swipeTrail()
      case .spark: pen.spark()
      case .sleeve: pen.sleeve()
      case .grip: pen.grip()
      case .dialShell, .counterShell: pen.housing(counter: kind == .counterShell)
      case .stringWave, .arc: pen.filament(arc: kind == .arc)
      case .pulse: pen.pulse()
      case .link: pen.link()
      case .powerKey: pen.powerKey()
      case .powerWave: pen.powerWave()
      case .neck: pen.neck()
      case .fret: pen.fret()
      case .led: pen.led()
      case .energyRail: pen.energyRail()
      case .signal: pen.signal()
      case .aura:
        for i in 0...20 {
          let r = 1 - Float(i) / 20
          let l = 1 - r * r
          pen.round(r, 0, opacity: l * l * l, begin: i == 0) { _, _ in [0, 0, 0, 1] }
        }
      case .miss:
        pen.round(29, 0, opacity: 0, begin: true) { _, _ in [1, 0, 0, 0] }
        pen.round(1, 0, opacity: 0.61) { _, _ in [1, 0, 0, 0] }
        pen.round(0, 0, opacity: 0.61) { _, _ in [1, 0, 0, 0] }
      case .gem, .hammer, .star, .hammerStar:
        pen.gem(
          star: kind == .star || kind == .hammerStar,
          glowing: kind == .hammer || kind == .hammerStar)
      }
      spans.append(start..<pen.indices.count)
      ranges.append(first..<pen.vertices.count)
    }
    vertices = pen.vertices
    indices = pen.indices
    parts = spans
    vertexSpans = ranges
  }

  // Build once before play. Adjacent rings share their vertices. The rings
  // are submitted from the foot to the top so an opaque lip occludes the
  // back face without an extra depth buffer or a sort on every frame.
  private struct Turning {
    typealias Ink = SIMD4<Float>
    var vertices = [Vertex]()
    var indices = [UInt16]()
    static let circle: [SIMD2<Float>] = (0..<72).map { i in
      let a = Float(i) * (.pi * 2 / 72)
      return [cos(a), sin(a)]
    }

    mutating func round(
      _ r: Float, _ h: Float, opacity: Float = 1, begin: Bool = false,
      _ material: (Float, Float) -> Ink
    ) {
      let base = vertices.count
      for n in Self.circle {
        let v = Vertex(point: [r * n.x, r * n.y, h, opacity], surface: material(n.x, n.y))
        vertices.append(v)
      }
      if !begin { join(base, Self.circle.count) }
    }
    mutating func join(_ start: Int, _ count: Int) {
      for i in 0..<count {
        let j = (i + 1) % count
        let a = UInt16(start - count + i)
        let b = UInt16(start - count + j)
        let c = UInt16(start + i)
        let d = UInt16(start + j)
        indices.append(contentsOf: [a, b, c, c, b, d])
      }
    }

    static func silver(_ v: Float) -> Ink { [v * 0.986, v * 0.994, v, 0] }
    static func beam(_ angle: Float, _ exponent: Float) -> Float {
      pow(max(0, angle), exponent)
    }

    // Both instruments share the same turned profile. The lit dial and
    // rolling digits sit at z = 0. The barrel drops behind that plane, so
    // the front wall and its reflection follow the actual neck camera.
    mutating func housing(counter: Bool) {
      let quarter = Self.circle.count / 4
      let count = counter ? Self.circle.count + 4 : Self.circle.count
      let depth: Float = counter ? 0.68 : 1
      let radius: Float = counter ? 4 : 23
      let start = vertices.count
      func corner(_ i: Int) -> SIMD2<Float> {
        if !counter { return .zero }
        // Repeat the cardinal normal at both ends of each straight edge.
        let q = i / (quarter + 1)
        return [q == 0 || q == 3 ? 16 : -16, q < 2 ? 7 : -7]
      }
      func layer(
        _ dr: Float, _ z: Float, _ value: Float, _ shine: Float,
        dye: Float = 0, opacity: Float = 1
      ) {
        let base = vertices.count
        for i in 0..<count {
          let n = Self.circle[(counter ? i - i / (quarter + 1) : i) % Self.circle.count]
          let point = corner(i) + n * (radius + dr * depth)
          let key = Self.beam(0.82 * n.y - 0.57 * n.x, 40)
          let fill = Self.beam(0.53 * n.y + 0.848 * n.x, 25)
          let back = Self.beam(-0.88 * n.y - 0.474 * n.x, 12)
          let light = key + 0.73 * fill + 0.87 * back + 0.19 * abs(n.x)
          var metal = Self.silver(min(1, value + shine * light))
          metal.w = dye
          vertices.append(Vertex(point: [point.x, point.y, z * depth, opacity], surface: metal))
        }
        if base > start { join(base, count) }
      }
      // Feather both silhouettes. At the back of the dial the top lip
      // forms the outline, at the front it is the foot of the barrel.
      layer(4.0, 0, 0, 0, opacity: 0)
      layer(2.9, 0, 0.012, 0)
      layer(2.9, -5.3, 0.012, 0)
      layer(3.8, -6.5, 0, 0, opacity: 0)
      layer(2.0, -6.0, 0.015, 0)
      layer(2.7, -5.3, 0.09, 0.27)
      layer(2.8, -4.9, 0.22, 0.48)
      layer(2.9, -4.5, 0.06, 0.29)
      layer(2.9, -2.0, 0.10, 0.61, dye: 0.13)
      layer(3.1, -1.6, 0.025, 0.16)
      layer(3.1, -1.1, 0.22, 0.55)
      layer(2.4, -0.3, 0.47, 0.54)
      layer(2.0, 0, 0.18, 0.4)
      layer(1.3, 0, 0.024, 0.08, dye: 0.12)
      layer(-0.25, 0, 0.01, 0)
    }

    // A soft field sampled once at load time. Each point has independent
    // tint, white-hot core and coverage. Adjacent cells share vertices so
    // blending a mirrored stroke never adds a bright overlap at the join.
    private mutating func lightSheet(
      xs: [Float], ys: [Float], offset: (Float) -> Float = { _ in 0 },
      profile: (Float, Float) -> (Float, Float)
    ) {
      let n = UInt16(xs.count)
      for (j, y) in ys.enumerated() {
        let center = offset(y)
        for (i, u) in xs.enumerated() {
          let x = u + center
          let (alpha, white) = profile(x, y)
          let v = UInt16(vertices.count)
          vertices.append(Vertex(point: [x, y, 0, alpha], surface: [white, white, white, 1]))
          if i > 0 && j > 0 {
            indices.append(contentsOf: [v - n - 1, v - n, v - 1, v - 1, v - n, v])
          }
        }
      }
    }

    // A unit ember. Stretch and rotate this same optical profile for hot
    // fragments, lens glints and the reflected core of a full-width strike.
    mutating func spark() {
      let axis: [Float] = [-1, -0.75, -0.5, -0.32, -0.19, -0.095, 0, 0.095, 0.19, 0.32, 0.5, 0.75, 1]
      lightSheet(xs: axis, ys: axis) { x, y in
        let r = x * x + y * y
        let halo = max(0, 1 - r)
        let ember = max(0, 1 - 4.5 * r)
        let core = max(0, 1 - 19 * r)
        return (0.25 * halo * halo * halo + 0.47 * ember * ember + 0.28 * core, core)
      }
    }

    // One plucked string. The ends and the thin ridge both die away
    // before the edge of the sheet. Two scales give a travelling ripple.
    mutating func filament(arc: Bool) {
      let axis: [Float] = [-1, -0.68, -0.43, -0.23, -0.13, -0.065, 0, 0.065, 0.13, 0.23, 0.43, 0.68, 1]
      let count = arc ? 20 : 48
      let xs = (-count...count).map { Float($0) / Float(count) }
      let n = UInt16(xs.count)
      for (j, dy) in axis.enumerated() {
        for (i, x) in xs.enumerated() {
          let falloff = 1 - x * x
          let y = arc ? falloff + dy * 0.52 : cos(x * .pi * 3) * falloff * 0.64 + dy
          let glow = 1 - abs(dy)
          let hot = max(0, 1 - abs(dy) * 5)
          let a = (0.42 * glow * glow + 0.58 * hot) * falloff
          let v = UInt16(vertices.count)
          vertices.append(Vertex(point: [x, y, 0, a], surface: [hot, hot, hot, 1]))
          if i > 0 && j > 0 {
            indices.append(contentsOf: [v - n - 1, v - n, v - 1, v - 1, v - n, v])
          }
        }
      }
    }

    // The recess is on the binding plane. Physical heights give the chrome
    // shoulders and ferrules a different silhouette as camera pitch changes.
    // The second instance reverses local X, including the reflected light.
    mutating func sleeve() {
      typealias Section = (x: Float, z: Float, silver: Float, alpha: Float)
      typealias Row = (y: Float, height: Float, shine: Float, alpha: Float)
      func extrude(_ profile: [Section], _ rows: [Row]) {
        let n = UInt16(profile.count)
        for (j, row) in rows.enumerated() {
          for (i, p) in profile.enumerated() {
            let v = UInt16(vertices.count)
            let light = row.shine * p.silver
            let ink = Ink(light * 0.965, light * 0.98, light, 0)
            vertices.append(Vertex(
              point: [p.x, row.y / 110, row.height * p.z, row.alpha * p.alpha], surface: ink))
            if i > 0 && j > 0 {
              indices.append(contentsOf: [v - n - 1, v - n, v - 1, v - 1, v - n, v])
            }
          }
        }
      }

      // Extruded graphite channel with a rolled silver outer edge, a dark
      // return and a narrow inner highlight on the lip of the glass.
      let shell: [Section] = [
        (-8.94, 0, 0.02, 0), (-8.42, 0.4, 0.03, 1),
        (-7.92, 0.8, 0.11, 1), (-7.48, 1.3, 0.39, 1), (-6.90, 1.9, 0.62, 1),
        (-6.56, 1.95, 0.22, 1), (-5.85, 1.82, 0.09, 1),
        (-5.43, 1.28, 0.38, 1), (-5.08, 0.32, 0.04, 1),
        (-4.65, 0, 0.022, 1), (4.65, 0, 0.022, 1), (5.08, 0.4, 0.04, 1),
        (5.49, 1.55, 0.44, 1), (5.87, 1.88, 0.16, 1), (6.34, 2.08, 0.37, 1),
        (6.88, 2.13, 0.94, 1), (7.39, 1.80, 0.60, 1), (7.86, 1.38, 0.22, 1),
        (8.18, 0.88, 0.11, 1), (8.52, 0, 0.03, 1), (8.94, 0, 0.02, 0),
      ]
      extrude(shell, [
        (2, 1, 0.54, 1), (8, 1, 0.44, 1), (11, 1, 0.88, 1),
        (22, 1, 0.62, 1), (41, 1, 1.01, 1), (65, 1, 0.58, 1),
        (88, 1, 0.92, 1), (100, 1, 0.65, 1), (105, 1, 0.42, 1), (108, 1, 0.40, 1),
      ])
      // Both end caps are rounded across the strings. Two ridges on their
      // leading edge catch the overhead light, with a dark skirt underneath.
      let collar: [Section] = [
        (-9.16, 0, 0.08, 0), (-8.67, 0.33, 0.23, 1), (-8.15, 1.53, 0.64, 1),
        (-7.54, 2.15, 0.25, 1), (-6.55, 2.64, 0.10, 1), (-5.91, 2.88, 0.29, 1),
        (-4.3, 3.37, 0.38, 1), (-2.0, 3.67, 0.16, 1), (0.0, 3.8, 0.39, 1),
        (1.3, 3.75, 0.78, 1), (2.12, 3.69, 0.96, 1), (3.85, 3.46, 0.48, 1),
        (5.79, 2.94, 0.17, 1), (6.76, 2.54, 0.21, 1), (7.68, 2.04, 0.71, 1),
        (8.13, 1.56, 0.44, 1), (8.68, 0.36, 0.11, 1), (9.16, 0, 0.08, 0),
      ]
      for y: Float in [1.4, 102.35] {
        extrude(collar, [
          (y, 0.88, 0.20, 0), (y + 0.45, 0.95, 0.61, 1),
          (y + 1.1, 1, 1.23, 1), (y + 1.66, 1, 0.55, 1),
          (y + 2.3, 1, 0.88, 1), (y + 5.84, 1, 0.69, 1),
          (y + 6.35, 1, 1.04, 1), (y + 6.96, 0.92, 0.48, 1),
          (y + 7.20, 0.58, 0.25, 1), (y + 7.51, 0.33, 0.89, 1),
          (y + 7.79, 0.17, 0.35, 1), (y + 8.08, 0, 0.06, 0),
        ])
      }
    }

    // The lower section of each binding is a single continuous casting.
    // Its stem slides under the meter's ferrule. The rounded shoulder
    // widens into the sides of the strike plate, then tapers below it.
    mutating func grip() {
      typealias Stop = (x: Float, z: Float, light: Float, reflection: Float, alpha: Float)
      let section: [Stop] = [
        (-1.20, 0, 0.01, 0, 0), (-1.02, 0, 0.012, 0, 0.82),
        (-0.97, 0.14, 0.035, 0.04, 1), (-0.91, 0.29, 0.21, 0.44, 1),
        (-0.87, 0.40, 0.46, 0.51, 1), (-0.80, 0.54, 0.14, 0.24, 1),
        (-0.67, 0.69, 0.038, 0.13, 1), (-0.49, 0.84, 0.072, 0.07, 1),
        (-0.35, 0.93, 0.19, 0.04, 1), (-0.17, 0.98, 0.35, 0.025, 1),
        (-0.04, 1, 0.61, 0.017, 1), (0.055, 1, 0.94, 0.01, 1),
        (0.115, 0.99, 0.84, 0.01, 1), (0.22, 0.97, 0.47, 0.015, 1),
        (0.43, 0.88, 0.18, 0.02, 1), (0.63, 0.74, 0.062, 0.03, 1),
        (0.72, 0.62, 0.095, 0.035, 1), (0.82, 0.49, 0.32, 0.03, 1),
        (0.87, 0.40, 0.19, 0.02, 1), (0.95, 0.19, 0.038, 0, 1),
        (0.99, 0.04, 0.015, 0, 1), (1.09, 0, 0, 0, 0),
      ]
      typealias Ring = (y: Float, radius: Float, height: Float, shine: Float)
      let rings: [Ring] = [
        (-146, 5.7, 3.3, 0.36), (-133, 5.7, 3.3, 0.36),
        (-127, 5.7, 3.4, 0.59), (-115, 5.7, 3.4, 0.85),
        (-91, 5.7, 3.4, 0.46), (-84, 5.7, 3.4, 0.35),
        (-82, 5.8, 3.45, 0.27), (-80, 6.35, 3.75, 0.82),
        (-79, 6.52, 3.84, 0.60), (-77.5, 6.58, 3.85, 0.31),
        (-76, 6.64, 3.95, 0.35), (-73, 7.5, 4.7, 0.82),
        (-70, 8.15, 5.1, 1.06), (-67, 8.44, 5.3, 0.76),
        (-64, 8.5, 5.35, 0.42), (-63, 8.5, 5.35, 0.68),
        (-62, 8.43, 5.28, 0.29), (-61, 8.32, 5.2, 0.57),
        (-52, 8.32, 5.2, 0.86), (-26, 8.32, 5.2, 0.46),
        (-4, 8.32, 5.2, 0.71), (19, 8.32, 5.2, 0.92),
        (40, 8.32, 5.2, 0.51), (49, 8.32, 5.2, 0.76),
        (50, 8.44, 5.26, 0.26), (51, 8.5, 5.35, 0.87),
        (54, 8.42, 5.29, 0.73), (57, 8.05, 5.12, 0.44),
        (61, 7.12, 4.12, 0.29), (64, 6.22, 3.72, 0.57),
        (67, 5.8, 3.45, 0.31), (74, 5.7, 3.4, 0.57),
        (94, 5.7, 3.4, 0.33), (125, 5.7, 3.4, 0.54), (263, 5.7, 3.4, 0.31),
      ]
      let n = UInt16(section.count)
      for (j, ring) in rings.enumerated() {
        for (i, p) in section.enumerated() {
          let v = UInt16(vertices.count)
          let light = min(1, ring.shine * p.light)
          let color = Ink(0.95 * light, 0.97 * light, light, p.reflection * ring.shine)
          let point = Ink(p.x * ring.radius, ring.y, p.z * ring.height, p.alpha)
          vertices.append(Vertex(point: point, surface: color))
          if i > 0 && j > 0 {
            indices.append(contentsOf: [v - n - 1, v - n, v - 1, v - 1, v - n, v])
          }
        }
      }
    }

    mutating func swipeTip() {
      // Distance to a pair of tapered segments. The entire glow, including
      // the round tips, dies out *inside* the mesh on all four sides.
      // Rows follow the illuminated edges. The diagonal core sits on
      // vertices on both halves, independent of the triangle diagonal.
      let xs: [Float] = [
        -26, -21, -17, -14, -12, -10, -9, -8, -7, -6, -5, -4, -3,
        -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 17, 21, 26,
      ]
      let ys = (-34...34).map { Float($0) }
      let axis: (Float) -> Float = { -16 * min(1, abs($0) / 18) }
      lightSheet(xs: xs, ys: ys, offset: axis) { x, y in
        let a = abs(y)
        let t = min(1, max(0, (-16 * x + 18 * a) / 580))
        let dx = x + 16 * t
        let dy = a - 18 * t
        let d = (dx * dx + dy * dy).squareRoot() / (1 - 0.41 * t * t)
        let halo = max(0, 1 - d / 18)
        let tube = min(1, max(0, (5.8 - d) / 4))
        let white = min(1, max(0, (4 - d) / 3))
        return (0.58 * halo * halo + 0.42 * tube * tube * (3 - 2 * tube), white * white)
      }
    }

    mutating func swipeTrail() {
      // The tip is at x = 0. The wake gets wider and brighter as it
      // approaches the tip, then rolls off before the end of the field.
      let xs: [Float] = [-1, -0.92, -0.78, -0.6, -0.45, -0.3, -0.2, -0.13, -0.08, -0.05, -0.02, 0]
      let ys: [Float] = [
        -1, -0.77, -0.55, -0.36, -0.22, -0.12, -0.06, 0, 0.06, 0.12, 0.22, 0.36, 0.55, 0.77, 1,
      ]
      lightSheet(xs: xs, ys: ys) { x, y in
        let front = min(1, -x * 4.5)
        let fade = (1 + x) * front * front * (3 - 2 * front)
        let distance = abs(y) / (1 + x * 0.45 - 0.45 * (1 - front))
        let glow = max(0, 1 - distance)
        let core = max(0, 1 - distance * 3.8)
        return (fade * (0.67 * glow * glow + 0.33 * core), core * 0.86)
      }
    }

    mutating func link() {
      // A section through the neon strip. Orthogonal world-space axes
      // keep the core and both falloffs continuous at every slide angle.
      let stops: [(Float, Float, Float)] = [
        (0, 1, 0.82), (3.25, 1, 0.73), (3.75, 0.97, 0.30), (5, 0.88, 0.06),
        (8.5, 0.68, 0.01), (13, 0.43, 0), (19, 0.2, 0), (26, 0, 0),
      ]
      for side: Float in [-1, 1] {
        for (i, stop) in stops.enumerated() {
          let (x, alpha, white) = stop
          for y: Float in [0, 1] {
            vertices.append(
              Vertex(point: [side * x, y, 0, alpha], surface: [white, white, white, 1]))
          }
          if i > 0 {
            let b = UInt16(vertices.count - 4)
            indices.append(contentsOf: [b, b + 1, b + 2, b + 1, b + 2, b + 3])
          }
        }
      }
    }

    // Extrude the two metal bindings and four strings from the strike
    // line to the horizon. One static mesh, also used in Focus mode.
    mutating func neck() {
      typealias Stop = (x: Float, z: Float, value: Float, coverage: Float)
      let edge: [Stop] = [
        // The brightest seam sits exactly underneath the energy fibre.
        (-18, 0, 0, 0), (-12, 0, 0.008, 0.32), (-10.75, 0, 0.008, 0.92),
        (-10.15, 0.12, 0.025, 1), (-9.65, 0.23, 0.15, 1), (-9.05, 0.25, 0.23, 1),
        (-8.36, 0.33, 0.12, 1), (-7.52, 0.6, 0.04, 1), (-5.3, 1.3, 0.15, 1),
        (-4.65, 1.5, 0.27, 1), (-3.55, 1.75, 0.11, 1), (-1.85, 1.9, 0.05, 1),
        (0.25, 2.1, 0.14, 1), (1.6, 2.1, 0.23, 1), (2.65, 1.95, 0.48, 1),
        (3.4, 1.8, 0.12, 1), (3.9, 1.4, 0.04, 1), (4.55, 1.1, 0.16, 1),
        (5.0, 0.6, 0.05, 1), (5.6, 0, 0.015, 0.94), (6.7, 0, 0.008, 0),
      ]
      let wire: [Stop] = [
        (-2.05, 0, 0, 0), (-0.74, 0, 0, 0.34), (-0.43, 0.08, 0.08, 0.36),
        (-0.12, 0.24, 0.71, 0.43), (0.14, 0.25, 0.88, 0.46),
        (0.50, 0.11, 0.18, 0.31), (0.89, 0, 0, 0.28), (1.85, 0, 0, 0),
      ]
      // Non-uniform stops give the curved edge a long reflected highlight.
      let shade: [(Float, Float, Float)] = [
        (0, 0.56, 1), (0.07, 0.86, 1), (0.13, 0.57, 1), (0.19, 1.04, 1),
        (0.3, 0.54, 1), (0.47, 0.87, 1), (0.62, 0.56, 1), (0.77, 0.83, 0.92),
        (0.89, 0.57, 0.84), (0.95, 0.66, 0.45), (1, 0.45, 0),
      ]
      func extrude(_ profile: [Stop], at x: Float, width: Float) {
        for (t, highlight, opacity) in shade {
          for (i, p) in profile.enumerated() {
            let shine = p.value * highlight
            vertices.append(
              Vertex(
                point: [x + width * p.x, -t, p.z, p.coverage * opacity],
                surface: [shine * 0.966, shine * 0.982, shine, 0]))
            if i > 0 && t > 0 {
              let b = UInt16(vertices.count - 2)
              let a = b - UInt16(profile.count)
              indices.append(contentsOf: [a, a + 1, b, b, a + 1, b + 1])
            }
          }
        }
      }
      for sign: Float in [-1, 1] {
        extrude(edge, at: sign * Float(FretLayout.bindingAxis), width: sign)
      }
      for lane in 0..<4 {
        extrude(wire, at: Float(FretLayout.x(lane)) - 160, width: 1.04 - Float(lane) * 0.07)
      }
    }

    // Polished fret wire. Each end runs slightly under the inner binding.
    mutating func fret() {
      let profile: [(Float, Float, Float, Float)] = [
        (-3.9, 0, 0, 0), (-2.8, 0, 0, 0.85), (-2.35, 0, 0.08, 1),
        (-1.35, 0.35, 0.27, 1), (-0.62, 0.65, 0.61, 1), (0.08, 0.84, 0.93, 1),
        (0.74, 0.79, 0.58, 1), (1.23, 0.64, 0.23, 1), (1.84, 0.34, 0.09, 1),
        (2.12, 0.1, 0.36, 1), (2.9, 0, 0.02, 0.92), (4.65, 0, 0, 0),
      ]
      for (x, level): (Float, Float) in [
        (-142, 0.46), (-132, 0.70), (-99, 0.5), (-61, 0.77), (-8, 0.48),
        (54, 0.74), (90, 0.55), (129, 0.71), (142, 0.46),
      ] {
        for (i, stop) in profile.enumerated() {
          let (y, z, value, alpha) = stop
          let s = level * value
          vertices.append(
            Vertex(point: [x, y, z, alpha], surface: [s * 0.94, s * 0.96, s, value]))
          if i > 0 && x > -142 {
            let b = UInt16(vertices.count - 2)
            let a = b - UInt16(profile.count)
            indices.append(contentsOf: [a, a + 1, b, b, a + 1, b + 1])
          }
        }
      }
    }

    // The energy rail extends backwards by one projected board length.
    // Bright core, bevel and diffusion share the lane's vanishing point.
    mutating func energyRail() {
      let profile: [(Float, Float, Float)] = [
        (-20, 0, 0), (-12, 0.045, 0), (-7.5, 0.18, 0.02), (-6.5, 0.40, 0.03),
        (-6, 0.87, 0.32), (-5.25, 0.52, 0.07), (-4.65, 0.24, 0), (-3.95, 0.38, 0),
        (-2.8, 0.84, 0.13), (-1.35, 1, 0.41), (0, 1, 0.72), (1.25, 1, 0.33),
        (2.9, 0.89, 0.13), (4.4, 0.55, 0.06), (6.2, 0.44, 0.03), (9, 0.25, 0.01),
        (14, 0.10, 0), (24, 0, 0),
      ]
      for (t, gain): (Float, Float) in [
        (0, 1), (0.32, 0.96), (0.54, 0.86), (0.75, 0.70), (0.87, 0.53), (0.94, 0.31), (1, 0),
      ] {
        for (i, sample) in profile.enumerated() {
          let (x, a, w) = sample
          vertices.append(Vertex(point: [x, -t, 0, gain * a], surface: [w, w, w, 1]))
          if i > 0 && t > 0 {
            let b = UInt16(vertices.count - 2)
            let a = b - UInt16(profile.count)
            indices.append(contentsOf: [a, a + 1, b, b, a + 1, b + 1])
          }
        }
      }
    }

    // One light guide per lane, with a dark bezel and a frosted white core.
    mutating func led() {
      let span: [(Float, Float, Float)] = [
        (-34.4, 0, 0), (-34, 0, 1), (-32.8, 0, 1), (-32.4, 0.52, 1), (-30, 0.72, 1),
        (-22, 0.9, 1), (-12, 0.99, 1), (0, 1, 1), (12, 0.99, 1), (22, 0.9, 1),
        (30, 0.72, 1), (32.4, 0.52, 1), (32.8, 0, 1), (34, 0, 1), (34.4, 0, 0),
      ]
      let profile: [(Float, Float, Float, Float)] = [
        (-5.8, 0, 0, 0), (-5.1, 0, 0, 1), (-3.45, 0, 0, 1), (-2.95, 0.34, 0, 1),
        (-1.95, 0.84, 0.04, 1), (-0.74, 0.94, 0.13, 1), (0, 1, 0.22, 1),
        (0.9, 0.88, 0.12, 1), (2.3, 0.57, 0.04, 1), (3.2, 0, 0, 1), (4.5, 0, 0, 1),
        (5.1, 0, 0, 0),
      ]
      for (row, line) in profile.enumerated() {
        let (y, f, shine, alpha) = line
        for (i, point) in span.enumerated() {
          let (x, light, edge) = point
          let white = 0.016 + shine * light + f * 0.41 * Self.beam(1 - abs(x) / 34, 3)
          let end = max(0, abs(x) - 31.8)
          let p = SIMD4<Float>(x, y * (1 - 0.09 * end * end), 0, edge * alpha)
          vertices.append(Vertex(point: p, surface: [white, white, white + 0.01, f * light]))
          if i > 0 && row > 0 {
            let b = UInt16(vertices.count - 2)
            let a = b - UInt16(span.count)
            indices.append(contentsOf: [a, a + 1, b, b, a + 1, b + 1])
          }
        }
      }
    }

    mutating func signal() {
      // Recessed ferrule, black gasket and a shallow convex lens.
      round(1.23, 0, opacity: 0, begin: true) { _, _ in .zero }
      round(1.09, 0.12) { _, _ in Self.silver(0.025) }
      round(1.0, 0.74) { x, y in Self.silver(0.28 + 0.18 * x + 0.15 * y) }
      round(0.92, 0.94) { x, y in Self.silver(0.48 - 0.27 * x - 0.15 * y) }
      round(0.86, 0.78) { _, _ in Self.silver(0.075) }
      round(0.74, 0.42) { _, _ in Self.silver(0.02) }
      round(0.68, 0.55) { _, _ in [0.025, 0.03, 0.04, 0.65] }
      round(0.58, 0.97) { _, y in [0.07, 0.12, 0.15, 0.91 + 0.14 * y] }
      round(0.46, 1.33) { x, y in
        let glint = Self.beam(-0.74 * y + 0.67 * x, 12)
        return Self.silver(0.15 + 0.7 * glint) + [0, 0.06, 0.08, 0.99]
      }
      round(0.28, 1.65) { _, _ in [0.32, 0.38, 0.4, 1.08] }
      round(0, 1.85) { _, _ in [0.65, 0.68, 0.71, 1.12] }
    }

    mutating func pulse() {
      // The centre lights the root of the flame. The hot edge and the
      // softer outer halo are one continuous mesh on the zero-height plane.
      let stops: [(Float, Float, Float)] = [
        (1, 0, 0), (0.945, 0.06, 0), (0.90, 0.17, 0.03), (0.835, 0.50, 0.12),
        (0.80, 1, 0.33), (0.775, 0.57, 0.14), (0.70, 0.27, 0.04), (0.55, 0.10, 0),
        (0.37, 0.12, 0), (0.26, 0.23, 0.06), (0.17, 0.36, 0.19),
        (0.11, 0.64, 0.31), (0, 0.85, 0.74),
      ]
      for (r, alpha, white) in stops {
        round(r, 0, opacity: alpha, begin: r == 1) { x, y in
          let shine = white * (0.31 + 0.88 * Self.beam(0.74 * x + 0.67 * y, 14))
          return [shine, shine, shine, 1]
        }
      }
    }

    // A low illuminated switch. Both lips, the glass and the five-point
    // inset have actual height. Its centre sits on the power strip and
    // uses exactly the same camera as the nearest pair of note heads.
    mutating func powerKey() {
      round(27.5, 0, opacity: 0, begin: true) { _, _ in .zero }
      round(24.5, 0, opacity: 0.81) { _, _ in .zero }
      round(24.0, 0.13) { _, _ in Self.silver(0.022) }
      round(23.8, 0.55) { x, y in Self.silver(0.24 + abs(x) * 0.25 + 0.06 * y) }
      round(23.55, 1.65) { x, y in
        let band = 0.14 + 0.36 * Self.beam(abs(x) * 0.75 + y * 0.66, 24)
        return Self.silver(band) + [0, 0.07, 0.09, 0]
      }
      round(23.1, 2.0) { _, y in [0.27 + 0.16 * y, 0.68 + 0.11 * y, 0.72 + 0.13 * y, 0] }
      round(22.7, 2.1) { _, _ in [0.09, 0.29, 0.31, 0] }
      round(22.35, 2.1) { _, _ in [0.18, 0.87, 0.95, 0] }
      round(21.3, 2.1) { _, _ in [0.34, 1, 1, 0] }
      round(20.8, 2.1) { _, _ in [0.03, 0.43, 0.49, 0] }
      round(20.35, 2.1) { _, _ in [0, 0.12, 0.16, 0] }
      round(18.9, 2.1) { _, y in [0.007, 0.12 - 0.05 * y, 0.155 - 0.06 * y, 0] }
      round(12, 2.1) { _, y in [0, 0.59 - 0.036 * y, 0.66, 0] }
      round(0, 2.1) { _, _ in [0.1, 0.83, 0.95, 0] }
      let rings: [(Float, Float, Ink)] = [
        (21.5, 2.1, [0, 0.9, 1, 0]), (18.4, 2.1, [0.02, 0.92, 1, 0]),
        (17.6, 2.25, [0, 0.62, 0.76, 0]),
        (17.2, 2.7, [0.43, 1, 1, 0]), (16.6, 3.05, [0.92, 1, 1, 0]),
        (14.3, 3.3, [0.73, 0.975, 1, 0]), (0, 3.7, [0.995, 1, 1, 0]),
      ]
      for (i, pair) in rings.enumerated() {
        let start = vertices.count
        for j in 0..<10 {
          let angle = Float(j) * Float.pi / 5
          let r = pair.0 * (j.isMultiple(of: 2) ? 1 : 0.515)
          var ink = pair.2
          if i == 5 { ink.x += 0.07 * cos(angle) }
          let alpha: Float = i == 0 ? 0 : (i == 1 ? 0.72 : 1)
          vertices.append(
            Vertex(point: [r * sin(angle), -r * cos(angle) + 0.87, pair.1, alpha], surface: ink))
        }
        if i > 0 { join(start, 10) }
      }
    }

    mutating func powerWave() {
      let profile: [(Float, Float, Float)] = [
        (1.15, 0, 0), (1.085, 0.12, 0), (1.025, 0.38, 0.18), (1, 0.85, 0.49),
        (0.974, 0.44, 0.13), (0.92, 0.14, 0.02), (0.74, 0, 0),
      ]
      for (i, band) in profile.enumerated() {
        round(band.0, 2.1, opacity: band.1, begin: i == 0) { _, _ in [band.2, 0.95, 1, 0] }
      }
    }

    // The string enters the 7.5-unit recess in the button. The glass lip is
    // closer to the camera than the end of the ribbon, so the join is round
    // even on the first frame, on the outside strings and during a bend.
    mutating func sustainContact() {
      // Spread the filament into the back of the glass. A uniformly dark
      // rim would cut right across the light entering from the far fret.
      func inlet(_ z: Float, _ focus: Float) -> Ink {
        let edge = Self.beam(-z, focus)
        let core = Self.beam(-z, focus * 3.8)
        return [core, 0.72 * edge, 0.77 * edge, 0.36 * edge]
      }
      round(21, 0, opacity: 0, begin: true) { _, _ in [0, 0, 0, 1] }
      round(15, 0, opacity: 0.09) { _, z in [0.14, 0.31, 0.38, 0.76] + inlet(z, 21) }
      round(10, 0, opacity: 0.29) { _, z in [0.14, 0.24, 0.4, 0.83] + inlet(z, 8) }
      round(8, 0, opacity: 0.56) { _, z in [0.11, 0.23, 0.36, 0.92 - 0.21 * z] + inlet(z, 3.8) }
      round(7.35, 0) { x, z in
        let shine = 0.65 * Self.beam(0.81 * x + 0.59 * z, 15)
        return Self.silver(shine) + [0.01, 0.08, 0.31, 0.27 + 0.08 * z] + inlet(z, 2.4)
      }
      round(6.7, 0.15) { x, z in
        let shine = 0.7 * Self.beam(0.75 * z - 0.66 * x, 11)
        return Self.silver(shine) + [0.02, 0.12, 0.23, 0.82 + 0.26 * z] + inlet(z, 1.9)
      }
      round(6, 0.4) { _, z in [0.04, 0.1, 0.32, 0.49 - 0.21 * z] + inlet(z, 1.55) }
      round(5, 0.8) { _, z in [0.13, 0.3, 0.45, 0.92] + inlet(z, 1.25) }
      round(3.9, 1.1) { _, z in [0.63, 0.49, 0.64, 1] + inlet(z, 1.1) }
      round(2.45, 1.2) { _, _ in [1, 1, 1, 0] }
      round(0, 1.3) { _, _ in [1, 1, 1, 0] }
    }

    mutating func socket() {
      // The enamel rim and the recessed glass share the strike plane.
      // Reflections are baked into the vertex buffer only once.
      round(28.3, 0, opacity: 0, begin: true) { _, _ in Self.silver(0.06) }
      round(27.5, 0) { _, _ in Self.silver(0.03) }
      round(27, 0) { _, z in Self.silver(0.17 + 0.13 * z) + [0, 0, 0, 0.64] }
      round(26.4, 0) { x, z in
        let reflection = 0.23 * Self.beam(0.8 * abs(x) - 0.6 * z, 32)
        return Self.silver(0.23 + 0.16 * z + reflection) + [0, 0, 0, 1]
      }
      round(25.7, 0) { _, _ in Self.silver(0.036) + [0, 0, 0, 0.66] }
      round(24.4, 0) { _, z in Self.silver(0.083 - 0.035 * z) + [0, 0, 0, 0.33] }
      round(22.7, 0) { x, z in
        let reflection = 0.095 * Self.beam(-z, 4) + 0.042 * Self.beam(abs(x), 12)
        return Self.silver(0.075 + reflection) + [0, 0, 0, 0.26]
      }
      round(17, 0) { _, z in Self.silver(0.128 - 0.016 * z) + [0, 0, 0, 0.17] }
      round(8.1, 0) { _, _ in Self.silver(0.13) + [0, 0, 0, 0.41] }
      round(7.5, 0) { _, z in Self.silver(0.22 + 0.09 * z) }
      round(6.7, 0) { _, _ in Self.silver(0.012) }
      round(5.5, 0) { _, z in Self.silver(0.10 + 0.078 * z) }
      round(0, 0) { _, _ in Self.silver(0.035) }
    }

    mutating func gem(star: Bool, glowing: Bool) {
      // Contact shadow and a narrow, polished steel mounting ring.
      round(28, 0, opacity: 0, begin: true) { _, _ in .zero }
      round(26.35, 0, opacity: 0.72) { _, _ in .zero }
      round(26, 0.2) { _, _ in Self.silver(0.12) }
      round(25.97, 0.75) { x, z in Self.silver(0.72 + 0.18 * z - 0.09 * x) }
      round(25.87, 2.5) { x, z in Self.silver(0.85 + 0.12 * z + 0.06 * abs(x)) }
      round(25.68, 3.15) { x, z in Self.silver(0.98 - 0.09 * x) }
      round(25.27, 3.52) { x, z in Self.silver(0.63 + 0.22 * z - 0.08 * x) }
      round(24.9, 3.56) { _, z in Self.silver(0.105 + 0.055 * z) }

      // Radii, heights, enamel, reflected white and the three stage lights
      // along the rounded shoulder. The two side lights wrap around the rim.
      let profile: [(Float, Float, Float, Float, Float, Float)] = [
        (24.85, 3.58, 0.29, 0.004, 0.03, 0.02), (24.66, 4.15, 0.66, 0.023, 0.14, 0.10),
        (24.06, 4.80, 0.97, 0.062, 0.29, 0.52), (23.28, 5.47, 1.10, 0.084, 0.57, 0.81),
        (21.9, 6.23, 1.03, 0.062, 0.79, 0.48), (20.2, 6.95, 0.94, 0.042, 0.92, 0.25),
        (18.2, 7.64, 0.85, 0.025, 0.73, 0.21), (16.15, 8.20, 0.72, 0.015, 0.30, 0.18),
        (14.2, 8.68, 0.62, 0.015, 0.10, 0.16), (12.2, 9.03, 0.50, 0.023, 0.07, 0.20),
        (10.4, 9.25, 0.28, 0.02, 0.05, 0.12),
      ]
      for (r, h, tone, light, wings, spot) in profile {
        round(r, h) { x, z in
          let beam = abs(x) * 0.929 - z * 0.37
          let sides = Self.beam(beam, 28)
          let front = Self.beam(z, 36)
          let glint = sides * wings + spot * front + 0.122 * Self.beam(-z, 14)
          let fire = glowing ? Self.beam(1 - r / 30, 3) * 1.7 : 0
          let white = light + glint + fire
          let dye = tone * (0.735 + 0.265 * z + 0.37 * sides + front * 0.23)
          return [white, white, white + light * 0.24, dye]
        }
      }
      if star {
        round(0, 9.3) { _, _ in [0.02, 0.02, 0.02, 0.42] }
        emblem(glowing: glowing)
      } else {
        round(10.44, 9.3) { _, _ in Self.silver(glowing ? 0.88 : 0.038) }
        round(10.32, 10.45) { x, z in Self.silver(glowing ? 1 : 0.12 + 0.10 * x) }
        round(10.21, 11.02) { x, z in Self.silver(glowing ? 1 : 0.31 + 0.18 * x) }
        round(10.05, 11.55) { x, z in Self.silver(glowing ? 1 : 0.75 - 0.15 * z) }
        round(9.67, 12.08) { _, _ in Self.silver(1) }
        round(9.03, 12.21) { x, z in Self.silver(glowing ? 1 : 0.848 - 0.103 * z - 0.025 * x) }
        round(7.05, 12.4) { x, z in Self.silver(glowing ? 1 : 0.83 - 0.11 * z + 0.02 * x) }
        round(4.5, 12.45) { _, z in Self.silver(glowing ? 1 : 0.87 - 0.067 * z) }
        round(0, 12.46) { _, _ in Self.silver(glowing ? 1 : 0.91) }
      }
    }

    // Each chevron consists of two trapezoids. Connecting corresponding
    // corners keeps the V-shaped notch open, even when viewed edge-on.
    mutating func arrow(star: Bool) {
      let main: [SIMD2<Float>] = [[-27, 0], [-9, -22], [27, -22], [9, 0], [27, 22], [-9, 22]]
      let chevron: [SIMD2<Float>] = [
        [-21, 0], [-5.5, -17], [11, -17], [-4.5, 0], [11, 17], [-5.5, 17],
      ]
      let layers: [(Float, Float, Float, Float)] = [
        (1.06, 0, 0.015, 0), (1.02, 0.55, 0.14, 0), (1, 1.1, 0.88, 0), (0.996, 3.54, 0.99, 0),
        (0.984, 4, 0.21, 0), (0.98, 4.2, 0.008, 0.28), (0.976, 6.6, 0.013, 0.49),
        (0.946, 7.3, 0.039, 1.1), (0.865, 7.55, 0.14, 1.0),
      ]
      for (i, item) in layers.enumerated() {
        let (scale, h, white, dye) = item
        let base = vertices.count
        for p in main {
          let brightness = p.y > 0 ? 1.0 : 0.74
          let ink = Self.silver(white * Float(brightness)) + Ink(0, 0, 0, dye)
          vertices.append(Vertex(point: [p.x * scale, p.y * scale + 4, h, 1], surface: ink))
        }
        if i > 0 { join(base, 6) }
      }
      func top(_ i: Int, _ display: Int) -> Vertex {
        let p = main[i]
        let intensity: Float = p.y < 0 ? 0.6 : p.y == 0 ? 1.14 : 0.85
        let white: Float = p.y == 0 ? (display == 0 ? 0.28 : 0.38) : 0.028
        return Vertex(
          point: [p.x * 0.865, p.y * 0.865 + 4, 7.55, 1], surface: [white, white, white, intensity])
      }
      for (face, corners) in [[0, 1, 2, 3], [0, 3, 4, 5]].enumerated() {
        let start = vertices.count
        for id in corners { vertices.append(top(id, face)) }
        quad(start)
      }
      if star {
        emblem(glowing: false)
        return
      }
      for (i, item) in [(1.08, 7.7, 0.04), (1.04, 9.3, 0.08), (1, 9.9, 0.32), (0.92, 10.6, 1.0)]
        .enumerated()
      {
        let (scale, h, light) = item
        let start = vertices.count
        for p in chevron {
          vertices.append(
            Vertex(
              point: [(p.x + 5) * Float(scale) - 5, p.y * Float(scale) + 4, Float(h), 1],
              surface: Self.silver(Float(light))))
        }
        if i > 0 { join(start, 6) }
      }
      for (face, corners) in [[0, 1, 2, 3], [0, 3, 4, 5]].enumerated() {
        let start = vertices.count
        for i in corners {
          let p = chevron[i]
          let white: Float = face == 0 ? (p.y == 0 ? 0.88 : 1) : (p.y == 0 ? 0.57 : 0.94)
          vertices.append(
            Vertex(
              point: [(p.x + 5) * 0.92 - 5, p.y * 0.92 + 4, 10.6, 1], surface: Self.silver(white)))
        }
        quad(start)
      }
    }

    mutating func quad(_ base: Int) {
      let b = UInt16(base)
      indices.append(contentsOf: [b, b + 1, b + 2, b, b + 2, b + 3])
    }

    mutating func mute(star: Bool) {
      // The accent spans all strings. Its metal ends and illuminated inset
      // occupy separate heights, just like the adjacent individual buttons.
      let layers: [(Float, Float, Float, Float, Float)] = [
        (126, 16, 0, 0.035, 0), (125.5, 15.4, 1.8, 0.32, 0), (125, 15, 2.1, 0.86, 0),
        (123, 14.4, 2.9, 0.3, 0), (121, 13, 3.6, 0.07, 0), (111, 12, 4.3, 0.58, 0),
        (109, 11.8, 4.5, 0.22, 0), (104, 11.5, 5.3, 0.35, 1), (102, 10, 6.5, 0.12, 0.97),
        (98, 7, 7.4, 0.018, 0.58), (96, 4, 7.5, 0.02, 1), (94, 1.65, 7.75, 0.88, 1),
      ]
      for (i, item) in layers.enumerated() {
        let (rx, ry, h, white, dye) = item
        let start = vertices.count
        for p: SIMD2<Float> in [[-1, -1], [1, -1], [1, 1], [-1, 1]] {
          let value = white * (1 + p.y * 0.17)
          vertices.append(
            Vertex(point: [rx * p.x, ry * p.y + 3, h, 1], surface: [value, value, value, dye]))
        }
        if i > 0 { join(start, 4) }
      }
      quad(vertices.count - 4)
      for side: Float in [-1, 1] {
        let start = vertices.count
        for p: SIMD2<Float> in [[-1, -1], [1, -1], [1, 1], [-1, 1]] {
          vertices.append(
            Vertex(
              point: [(117 + 3 * p.x) * side, 10 * p.y + 3, 4.8, 1],
              surface: [0.046, 0.046, 0.046, 0.94]))
        }
        quad(start)
      }
      if star { emblem(glowing: false) }
    }

    mutating func emblem(glowing: Bool) {
      for (i, pair) in [(16.2, 8.8), (16.0, 10.8), (15.1, 11.7), (12.3, 12.0), (0, 14.4)]
        .enumerated()
      {
        let base = vertices.count
        for j in 0..<10 {
          let angle = Float(j) * Float.pi / 5
          let outer = j.isMultiple(of: 2)
          let r = Float(pair.0) * (outer ? 1 : 0.547)
          let h = Float(pair.1) + (i == 3 && !outer ? 0.6 : 0)
          let brightness: Float
          switch i {
          case 0: brightness = 0.02
          case 1: brightness = 0.18
          case 2: brightness = 1
          case 3: brightness = outer ? 0.57 : 0.91
          default: brightness = j % 2 == 0 ? 1 : 0.37
          }
          let v = Vertex(
            point: [r * sin(angle), -r * cos(angle) + 2, h, 1],
            surface: Self.silver(glowing ? min(1, brightness + 0.34) : brightness))
          vertices.append(v)
        }
        if i > 0 { join(base, 10) }
      }
    }
  }
}

struct FretInstance: Sendable {
  let kind: FretModel.Kind
  let projection: FretProjection
  var tint: SIMD3<Float> = .zero
  var opacity: Float = 1
  var additive = false
  // A scored head reflects a ribbon of light as it leaves the strings.
  // Keep the coating on the actual mesh so it cannot spill onto the pad.
  var struck = false
  static func enamel(_ lane: Int, powered: Bool) -> SIMD3<Float> {
    if powered { return [0.02, 0.89, 0.95] }
    switch lane {
    case 0: return [0.45, 0.9, 0.055]
    case 1: return [1.0, 0.095, 0.135]
    case 2: return [1.0, 0.745, 0.04]
    default: return [0.058, 0.51, 0.98]
    }
  }
}
