import SwiftUI
import simd

/// The reference Canvas has no depth-aware triangle primitive. Fall back
/// to the same indexed meshes and perspective-correct interpolation when
/// Metal is unavailable. The live Metal path never allocates these images.
enum FretRaster {
  private struct Sample {
    let xy: SIMD2<Float>
    let reciprocal: Float
    let rgba: SIMD4<Float>
  }
  private static func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
    a.x * b.y - b.x * a.y
  }
  static func draw(_ obj: FretInstance, in context: GraphicsContext) {
    guard obj.opacity > 0 else { return }
    let shape = FretModel.shared
    let scale = Float(min(4, max(2, hypot(context.transform.a, context.transform.b))))
    let range = shape.vertexSpans[obj.kind.rawValue]
    var lo = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
    var hi = -lo
    let projected: [Sample] = shape.vertices[range].map { v in
      let q = obj.projection.project(SIMD3(v.point.x, v.point.y, v.point.z))
      let coord = SIMD2(q.x, q.y) * scale
      lo = simd_min(lo, coord)
      hi = simd_max(hi, coord)
      var rgb = simd_clamp(
        SIMD3(v.surface.x, v.surface.y, v.surface.z) + v.surface.w * obj.tint, .zero,
        SIMD3(repeating: 1))
      if obj.struck {
        // Match fretVertex's highlight, with no second layer behind the head.
        let t = 1 - obj.opacity
        let surface = 0.5 + (v.point.y - v.point.z * 0.45) * 0.016
        let sheen = max(0, 1 - abs(surface - (1.55 * t - 0.12)) * 3.2)
        rgb += obj.tint * (0.20 + 0.44 * t)
        rgb += SIMD3<Float>(0.74, 0.83, 0.95) * (sheen * sheen)
        rgb = simd_min(rgb, SIMD3(repeating: 1))
      }
      let a = v.point.w
      let color = SIMD4<Float>(rgb * a, a)
      return Sample(xy: coord, reciprocal: q.z, rgba: color * q.z)
    }
    let left = Int(floor(lo.x))
    let top = Int(floor(lo.y))
    let width = Int(ceil(hi.x)) - left
    let height = Int(ceil(hi.y)) - top
    guard width > 0, height > 0, width <= 4096, height <= 4096 else { return }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard
      let bitmap = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 4 * width, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let raw = bitmap.data
    else { return }
    let buffer = raw.bindMemory(to: SIMD4<UInt8>.self, capacity: width * height)
    // Each face covers the same fragments as its indexed Metal counterpart.
    // In particular, do not draw strokes at the internal triangle boundaries.
    let indices = shape.indices[shape.parts[obj.kind.rawValue]]
    for i in stride(from: indices.startIndex, to: indices.endIndex, by: 3) {
      let a = projected[Int(indices[i]) - range.lowerBound]
      let b = projected[Int(indices[i + 1]) - range.lowerBound]
      let c = projected[Int(indices[i + 2]) - range.lowerBound]
      let e = b.xy - a.xy
      let f = c.xy - a.xy
      let area = cross(e, f)
      guard abs(area) > 0.00001 else { continue }
      let mn = simd_min(a.xy, simd_min(b.xy, c.xy))
      let mx = simd_max(a.xy, simd_max(b.xy, c.xy))
      let x0 = Int(ceil(mn.x - 0.5))
      let x1 = Int(floor(mx.x - 0.5))
      let y0 = Int(ceil(mn.y - 0.5))
      let y1 = Int(floor(mx.y - 0.5))
      guard x1 >= x0 && y1 >= y0 else { continue }
      let step = SIMD2(f.y, -e.y) / area
      for y in y0...y1 {
        let start = SIMD2(Float(x0) + 0.5, Float(y) + 0.5) - a.xy
        var bary = SIMD2(cross(start, f), cross(e, start)) / area
        for x in x0...x1 {
          let u = bary.x
          let v = bary.y
          bary += step
          let w = 1 - u - v
          guard min(u, v, w) >= -0.00002 else { continue }
          let weight = a.reciprocal * w + b.reciprocal * u + c.reciprocal * v
          var color = a.rgba * w + b.rgba * u + c.rgba * v
          color /= weight
          let index = (y - top) * width + x - left
          if color.w < 0.9999 {
            let below = SIMD4<Float>(buffer[index]) / 255
            color += below * (1 - color.w)
          }
          buffer[index] = SIMD4<UInt8>(simd_clamp(color * 255 + 0.5, .zero, SIMD4(repeating: 255)))
        }
      }
    }
    guard let pixels = bitmap.makeImage() else { return }
    var c = context
    c.opacity *= Double(obj.opacity)
    if obj.additive { c.blendMode = .plusLighter }
    let s = CGFloat(scale)
    let target = CGRect(
      x: CGFloat(left) / s, y: CGFloat(top) / s, width: CGFloat(width) / s,
      height: CGFloat(height) / s)
    c.draw(Image(decorative: pixels, scale: s).interpolation(.high), in: target)
  }
}
