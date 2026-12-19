import SwiftUI
import Synchronization

/// Metal only needs the UV table after upload. The SwiftUI fallback loads
/// individual images lazily if the device has to use the Canvas renderer.
struct Sprites: Sendable {
  static let shared = Sprites()
  let road: SpriteAtlas.Index?
  let metadata: [String: [SpriteAtlas.Frame]]
  let frames: FrameCache
  private init() {
    let atlas = try? SpriteAtlas(folder: resource(""))
    road = atlas.map { .init(version: SpriteAtlas.version, width: $0.width, height: $0.height, frames: $0.frames) }
    metadata = atlas?.frames.filter { $0.key != "Digits" } ?? [:]
    frames = FrameCache(atlas)
  }
  final class FrameCache: Sendable {
    private struct Storage {
      var pending: Data?
      var canvas: CGImage?
      var images: [String: [Image]] = [:]
    }
    private let storage: Mutex<Storage>

    private static func image(_ pixels: Data, width: Int, height: Int) -> CGImage? {
      guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
      return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    init(_ atlas: SpriteAtlas?) {
      storage = Mutex(Storage(pending: atlas?.pixels))
    }

    #if LOCAL_RESOURCES
      var hasCPUPixels: Bool {
        storage.withLock { state in
          state.pending != nil || state.canvas != nil || !state.images.isEmpty
        }
      }
    #endif

    /// The upload is synchronous. The shared renderer is created just once.
    func upload(_ copy: (Data) -> Void) -> Bool {
      storage.withLock { state in
        guard let data = state.pending ?? (try? SpriteAtlas(folder: resource("")).pixels) else {
          return false
        }
        copy(data)
        state.pending = nil
        return true
      }
    }

    subscript(key: String) -> [Image]? {
      guard let atlas = Sprites.shared.road, let frames = atlas.frames[key] else { return nil }
      return storage.withLock { state in
        if let known = state.images[key] { return known }
        // Canvas fallback on Mac, and comparisons that use both renderers.
        if state.canvas == nil {
          guard let data = state.pending ?? (try? SpriteAtlas(folder: resource("")).pixels) else {
            return nil
          }
          state.canvas = Self.image(data, width: atlas.width, height: atlas.height)
          state.pending = nil
        }
        guard let image = state.canvas else { return nil }
        let value = frames.compactMap { frame -> Image? in
          guard let pixels = image.cropping(to: frame.rect) else { return nil }
          return Image(decorative: pixels, scale: frame.rect.width / CGFloat(frame.width))
            .interpolation(.high)
        }
        guard value.count == frames.count else { return nil }
        state.images[key] = value
        return value
      }
    }
  }
}

/// One coordinate system for the reference Canvas and the live Metal batch.
/// Only the output changes. Both receive the same note, clip and hit data.
struct HighwayOutput {
  var canvas: GraphicsContext? = nil
  var batch: RoadBatch? = nil
  var opacity = 1.0
  var additive = false
  var transform = CGAffineTransform.identity
  private(set) var projectionCenter: CGFloat = 0
  private(set) var gradient: CGFloat = 0

  /// Project a decal in the fret plane or stand it upright on the board.
  /// Both orientations intersect at exactly the same world-space point.
  func projected(at y: CGFloat, top: CGFloat, upright: Bool = false) -> Self {
    var value = self
    value.projectionCenter = y
    value.gradient = FretProjection.gradient(top)
    if upright {
      let tangent = CGFloat(FretProjection.pitch / FretProjection.upright)
      value.gradient *= -tangent * tangent
    }
    return value
  }

  mutating func translateBy(x: CGFloat, y: CGFloat) {
    transform = transform.translatedBy(x: x, y: y)
  }
  mutating func scaleBy(x: CGFloat, y: CGFloat) {
    transform = transform.scaledBy(x: x, y: y)
  }
  mutating func rotate(by angle: Angle) {
    transform = transform.rotated(by: angle.radians)
  }

  func sprite(
    _ key: String, _ index: Int = 0, x: CGFloat = 0, y: CGFloat = 0,
    scale: CGFloat = 1, mirrored: Bool = false, alpha: Double = 1
  ) {
    guard opacity * alpha > 0, let frames = Sprites.shared.metadata[key],
      frames.indices.contains(index)
    else { return }
    let f = frames[index]
    guard f.width > 1 || f.height > 1 else { return }
    var local = self
    local.opacity *= alpha
    let x0 = CGFloat(mirrored ? -f.dx - f.width : f.dx)
    local.draw(
      key, index,
      in: CGRect(
        x: x + x0 * scale, y: y + CGFloat(f.dy) * scale,
        width: CGFloat(f.width) * scale, height: CGFloat(f.height) * scale), mirror: mirrored)
  }
  func draw(_ key: String, _ index: Int, in rect: CGRect, mirror: Bool = false) {
    guard opacity > 0, rect.height > 0, rect.width > 0 else { return }
    if let batch {
      batch.sprite(key, index, rect: rect, state: self, mirror: mirror)
    } else if var c = canvas {
      guard let frames = Sprites.shared.frames[key], frames.indices.contains(index) else { return }
      c.concatenate(transform)
      c.opacity *= opacity
      if additive { c.blendMode = .plusLighter }
      if gradient != 0 {
        projectedSprite(frames[index], in: c, rect: rect, mirror: mirror)
        return
      }
      if mirror {
        c.translateBy(x: rect.minX + rect.maxX, y: 0)
        c.scaleBy(x: -1, y: 1)
      }
      c.draw(frames[index], in: rect)
    }
  }

  // Match perspective interpolation on the GPU with narrow pixel-aligned
  // strips in Canvas. Both x edges are projected using the same denominator.
  private func projectedSprite(
    _ image: Image, in c: GraphicsContext, rect: CGRect, mirror: Bool,
    fraction: CGFloat = 1, omit: CGFloat = 0
  ) {
    func scale(_ y: CGFloat) -> CGFloat { 1 / (1 - (y - projectionCenter) * gradient) }
    func project(_ y: CGFloat) -> CGFloat {
      FretLayout.center + (y - FretLayout.center) * scale(y)
    }
    let first = rect.maxY - rect.height * min(1, fraction)
    let last = rect.maxY - rect.height * omit
    let count = max(1, min(96, Int(ceil((last - first) * 0.75))))
    let transform = c.transform
    var y0 = first
    var start = project(first)
    for i in 1...count {
      let y1 = first + CGFloat(i) * (last - first) / CGFloat(count)
      let end = project(y1)
      guard end > start else { continue }
      let mid = (y1 + y0) / 2
      let width = rect.width * scale(mid)
      let center = 160 + (rect.midX - 160) * scale(mid)
      let left = center - width * 0.5
      let h = (end - start) / (y1 - y0) * rect.height
      var slice = c
      func snap(_ y: CGFloat) -> CGFloat {
        guard abs(transform.d) > 0.001 else { return y }
        return ((transform.ty + transform.d * y).rounded() - transform.ty) / transform.d
      }
      let a = snap(start)
      let b = snap(end)
      slice.clip(
        to: Path(CGRect(x: left - 1, y: a, width: width + 2, height: max(0, b - a))),
        style: FillStyle(antialiased: false))
      if mirror {
        slice.translateBy(x: center * 2, y: 0)
        slice.scaleBy(x: -1, y: 1)
      }
      slice.draw(
        image,
        in: CGRect(x: left, y: start - (y0 - rect.minY) * h / rect.height, width: width, height: h))
      y0 = y1
      start = end
    }
  }

  func mesh(_ shape: FretInstance) {
    var obj = shape
    obj.opacity *= Float(opacity)
    obj.additive = obj.additive || additive
    if let batch {
      batch.mesh(obj)
    } else if let canvas {
      FretRaster.draw(obj, in: canvas)
    }
  }

  func contact(_ light: ContactLight, at pose: HighwayPainter.Impact, top: CGFloat) {
    let box = light.rect
    // Pin the centre to the socket. Only the radius changes over time.
    let floor = FretProjection(
      x: 160 + (box.midX - 160) * pose.scale, y: pose.y, top: top,
      width: box.width / 2, length: box.height / (2 * FretLayout.socketAspect))
    mesh(
      FretInstance(
        kind: .pulse, projection: floor, tint: light.rgb,
        opacity: Float(min(light.strength, pose.opacity)), additive: true))
  }

  func burst(
    _ plane: FretProjection, tint: SIMD3<Float>, gain: Float, age: Float,
    radius: Float, drift: Float, seed: Int, star: Bool
  ) {
    if let batch {
      batch.burst(plane, tint: tint, gain: gain, age: age,
        radius: radius, drift: drift, seed: seed, star: star)
    } else if var layer = canvas, age < 180 {
      // On a device without Metal, give the atlas the same pool of
      // reflected colour and a rising halo without per-particle drawing.
      layer.blendMode = .plusLighter
      let rise = 1 - exp2(-age / 30)
      let fade = min(1, (180 - age) / 140)
      let color = Color(red: Double(tint.x), green: Double(tint.y), blue: Double(tint.z))
      layer.opacity *= Double(gain * fade * fade * (3 - 2*fade))
      func halo(_ point: SIMD3<Float>, _ width: Float, _ height: Float, _ level: Float) {
        var spot = layer
        let p = plane.project(point * radius)
        let s = radius * plane.anchor.z * p.z
        spot.translateBy(x: CGFloat(p.x), y: CGFloat(p.y))
        spot.scaleBy(x: CGFloat(s * width), y: CGFloat(s * height))
        spot.opacity *= Double(level)
        let gradient = Gradient(colors: [color, color.opacity(0.61), color.opacity(0.12), .clear])
        spot.fill(Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
          with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: 1))
      }
      halo([0, 0, 7], 53, 38, 0.62)
      if rise > 0 { halo([12*drift, 0, 55*rise], 53, 84*rise, rise*0.68) }
    }
  }

  // Each end spans a fraction of a fret at that depth. Use a single
  // texture across the whole sustain, including while its end approaches.
  func strip(
    _ key: String, _ index: Int, from a: CGPoint, to b: CGPoint,
    near: CGFloat, far: CGFloat, nextWeight: Double = 0
  ) {
    let length = a.y - b.y
    guard opacity > 0, length > 0.01, near > 0.01, far > 0.01 else { return }
    var local = self
    local.transform = CGAffineTransform(
      a: 1, b: 0, c: (b.x - a.x) / length, d: -1, tx: a.x, ty: a.y
    )
    .concatenating(transform)
    if let batch {
      batch.sprite(
        key, index, rect: CGRect(x: -near / 2, y: 0, width: near, height: length),
        state: local, mirror: false, taper: far / near - 1, nextWeight: nextWeight)
    } else if var c = canvas {
      guard let frames = Sprites.shared.frames[key], frames.indices.contains(index) else { return }
      if nextWeight > 0 {
        // Blend on transparent black once, without darkening the shared
        // centre of the two frames or brightening the background.
        c.drawLayer { layer in
          var part = self
          part.canvas = layer
          part.additive = true
          part.opacity = opacity * (1 - nextWeight)
          part.strip(key, index, from: a, to: b, near: near, far: far)
          part.opacity = opacity * nextWeight
          part.strip(key, (index + 1) % frames.count, from: a, to: b, near: near, far: far)
        }
        return
      }
      c.concatenate(local.transform)
      c.opacity *= opacity
      if additive { c.blendMode = .plusLighter }
      // Canvas only has affine image transforms. A full point of width
      // change shows as a horizontal seam on the narrow, bright filaments.
      // Keep wide glows on the cheaper, coarser subdivision.
      let step: CGFloat = min(near, far) < 8 ? 0.8 : 1
      let count = min(32, max(1, Int(ceil(abs(far - near) / step))))
      let span = max(near, far) + 2
      let projection = c.transform
      let dy = length / CGFloat(count)
      func edge(_ index: Int) -> CGFloat {
        let v = CGFloat(index) * dy
        guard index > 0, index < count, abs(projection.d) > 0.001 else { return v }
        let projected = projection.ty + projection.d * v
        return (projected.rounded() - projection.ty) / projection.d
      }
      var lo: CGFloat = 0
      for i in 0..<count {
        let hi = edge(i + 1)
        guard hi > lo else { continue }
        let w = near + (far - near) * (lo + hi) / (2 * length)
        var band = c
        let rect = CGRect(x: -span / 2, y: lo, width: span, height: hi - lo)
        band.clip(to: Path(rect), style: FillStyle(antialiased: false))
        band.draw(frames[index], in: CGRect(x: -w / 2, y: 0, width: w, height: length))
        lo = hi
      }
    }
  }

  private static let panels: [Image?] = {
    let source = FretSurface.bitmap()?.makeImage()
    return SurfaceTile.allCases.map { tile in
      guard let image = source?.cropping(to: tile.source) else { return nil }
      return Image(decorative: image, scale: CGFloat(FretSurface.scale)).interpolation(.high)
    }
  }()

  /// Cut both UVs and placement before projection so the lit segments
  /// stay in their sockets for every charge and meter height.
  func instrument(_ key: SurfaceTile, in rect: CGRect, portion: CGFloat = 1, omit: CGFloat = 0) {
    guard min(1, portion) > omit, opacity > 0 else { return }
    if let batch {
      let cut = 1 - min(1, portion)
      func bottom(_ r: CGRect) -> CGRect {
        CGRect(
          x: r.minX, y: r.minY + r.height * cut, width: r.width, height: r.height * (1 - cut - omit)
        )
      }
      batch.surface(bottom(key.source), rect: bottom(rect), state: self)
    } else if var g = canvas, let image = Self.panels[key.rawValue] {
      g.concatenate(transform)
      g.opacity *= opacity
      if additive { g.blendMode = .plusLighter }
      projectedSprite(image, in: g, rect: rect, mirror: false, fraction: portion, omit: omit)
    }
  }

  private func board() {
    let size = FretSurface.size
    let x: CGFloat = 0
    let y = FretSurface.top
    let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
    if let batch {
      batch.surface(SurfaceTile.board.source, rect: rect, state: self, board: true)
    } else if var g = canvas, let image = Self.panels[SurfaceTile.board.rawValue] {
      g.concatenate(transform)
      g.opacity *= opacity
      // Only used by the CPU reference. Clip to device-pixel boundaries to
      // keep adjacent samples contiguous on Retina and non-Retina targets.
      let step = max(1, abs(g.transform.d))
      let ty = g.transform.ty
      func snap(_ y: CGFloat) -> CGFloat { ((y * step + ty).rounded() - ty) / step }
      for row in 0..<Int(size.height) {
        let start = snap(y + CGFloat(row))
        let stop = snap(y + CGFloat(row + 1))
        let factor = 1 + gradient * ((start + stop) * 0.5 - FretLayout.center)
        var slice = g
        slice.clip(
          to: Path(CGRect(x: x, y: start, width: size.width, height: stop - start)),
          style: FillStyle(antialiased: false))
        slice.draw(
          image,
          in: CGRect(
            x: rect.midX - size.width * factor * 0.5, y: y, width: size.width * factor,
            height: size.height))
      }
    }
  }
  func fretSurface(top: CGFloat) {
    projected(at: FretLayout.center, top: top).board()
  }

  func shadow(top: CGFloat, target: CGFloat, shade: SIMD4<Float> = FretLayout.neckShade) {
    let half = 2 * FretLayout.laneSpacing
    let first = half / FretProjection.depth
    let last = half * (1 + (480 - target) * FretProjection.gradient(top))
    if let batch {
      batch.shadow(top: top, target: target, first: first, last: last, shade: shade)
    } else if let canvas {
      var neck = Path()
      neck.addLines([
        CGPoint(x: 160 - first, y: top), CGPoint(x: 160 + first, y: top),
        CGPoint(x: 160 + last, y: 480),
        CGPoint(x: 160 - last, y: 480),
      ])
      neck.closeSubpath()
      let stops = Gradient(stops: [
        .init(color: .black.opacity(0), location: 0),
        .init(color: .black.opacity(Double(shade.y)), location: CGFloat(shade.x)),
        .init(color: .black.opacity(Double(shade.w)), location: CGFloat(shade.z)),
        .init(color: .black, location: 1),
      ])
      canvas.fill(
        neck,
        with: .linearGradient(
          stops, startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: target)))
    }
  }
  func streak(_ value: Int, in tab: CGRect) {
    let count = value >= 1000 ? 4 : value >= 100 ? 3 : value >= 10 ? 2 : 1
    let advance = tab.width * 0.18
    var x = tab.midX + CGFloat(count - 1) * advance / 2
    var n = value
    repeat {
      let rect = CGRect(
        x: x - advance * 0.83, y: tab.minY, width: advance * 1.66, height: tab.height * 0.87)
      draw("Digits", n % 10, in: rect, mirror: false)
      x -= advance
      n /= 10
    } while n > 0
  }
}
