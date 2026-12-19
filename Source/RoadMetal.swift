import CoreGraphics
import Metal

/// Per-emitter draws in the existing road pass. The four leading quads
/// shade the core, fret reflection, streak and airborne glow.
private struct ImpactDetail {
  let particles = 42, jets = 6, segments = 20, swipeParticles = 20
  var quads: Int { particles + 4 }
  var sweep: Int { swipeParticles + 1 }
}

/// Four float4 values match RoadTile in the Metal shader. Corners are
/// expressed as an origin and two basis vectors in 320-point coordinates.
private struct RoadTile {
  var origin: SIMD4<Float>
  var basis: SIMD4<Float>
  var uv: SIMD4<Float>
  var info: SIMD4<Float>
  enum Draw: Equatable { case tile, mesh(Int), burst, sweep }
  var draw: Draw {
    switch info.x {
    case 10, 12, 17: .mesh(Int(info.y))
    case 18: .burst
    case 19: .sweep
    default: .tile
    }
  }
  // The first instance is the background. Metal expands its optional
  // lights in place, before drawing the remaining independent tiles.
  var lightCount: Int { info.x == 3 ? Int(info.y) : 0 }
}

final class RoadBatch {
  fileprivate var tiles = [RoadTile]()
  fileprivate var viewport = SIMD4<Float>.zero
  // The attachment belongs to the performance, not to the shared renderer.
  // Dropping the view releases it, including on simulators without tile memory.
  fileprivate let destination = RoadDestination()

  // Diagnostics count submitted instances, including the geometry a
  // single light record expands to, without work in the live frame loop.
  var count: Int {
    let detail = ImpactDetail()
    return tiles.reduce(tiles.first?.lightCount ?? 0) { total, tile in
      switch tile.draw {
      case .burst: total + detail.quads + detail.jets
      case .sweep: total + detail.sweep
      default: total + 1
      }
    }
  }
  init() { tiles.reserveCapacity(192) }
  func build(
    _ round: RoundState, logicalHeight: CGFloat, projected: Double, rise: CGFloat,
    background: Bool = false, lights: Bool = false, hidden: Bool = false, lift: CGFloat = 0,
    contactLights: Bool = true, reduceMotion: Bool = false, increasedContrast: Bool = false,
    intro: Int? = nil
  ) {
    tiles.removeAll(keepingCapacity: true)
    let offset = logicalHeight - 480 - lift + rise
    viewport = SIMD4(320, Float(logicalHeight), Float(offset), Float(FretLayout.center))
    if background {
      let h = Float(FretLayout.Backdrop(logicalHeight, lift: lift).height)
      tiles.append(
        RoadTile(
          origin: [0, -Float(offset), 320, 0], basis: [0, h, 1, 0],
          // Retain the logical origin even after aligning the camera to
          // physical pixels. Emit four beams and forty motes in one draw.
          uv: [-Float(offset), h, 0, 0],
          info: [3, lights ? 44 : 0, Float(projected) * 0.001, round.powered ? 2 : 0]))
    }
    guard !hidden else { return }
    let top = HighwayPainter.horizon(logicalHeight, lift: lift)
    HighwayPainter(
      r: round, top: top, projected: projected, lift: lift, contactLights: contactLights,
      reduceMotion: reduceMotion, increasedContrast: increasedContrast, intro: intro
    )
    .draw(in: HighwayOutput(batch: self))
  }

  func sprite(
    _ key: String, _ index: Int, rect: CGRect, state: HighwayOutput, mirror: Bool,
    taper: CGFloat = 0, nextWeight: Double = 0
  ) {
    guard let regions = Sprites.shared.road?.frames[key], regions.indices.contains(index) else {
      return
    }
    let region = regions[index].rect
    var u0 = region.minX
    var u1 = region.maxX
    let v0 = region.minY
    let v1 = region.maxY
    if mirror { swap(&u0, &u1) }
    let t = state.transform
    let pt = rect.origin.applying(t)
    let a = SIMD4<Float>(Float(pt.x), Float(pt.y), Float(rect.width * t.a), Float(rect.width * t.b))
    var b = SIMD4<Float>(
      Float(rect.height * t.c), Float(rect.height * t.d), Float(state.opacity),
      state.additive ? 1 : 0)
    let options: SIMD4<Float>
    if nextWeight > 0 {
      // The six equal-sized whammy frames share one tapered quad.
      // Mix their premultiplied colours before compositing with the scene.
      let next = regions[(index + 1) % regions.count].rect
      assert(next.size == region.size && !state.additive && state.gradient == 0)
      b.w = Float(nextWeight)
      options = [16, Float(taper), Float(next.minX - region.minX), Float(next.minY - region.minY)]
    } else if state.gradient != 0 {
      options = [11, Float(state.projectionCenter), Float(state.gradient), 0]
    } else {
      options = taper == 0 ? .zero : [7, Float(taper), 0, 0]
    }
    tiles.append(
      RoadTile(
        origin: a, basis: b,
        uv: [Float(u0), Float(v0), Float(u1), Float(v1)],
        info: options))
  }

  func mesh(_ shape: FretInstance) {
    tiles.append(
      RoadTile(
        origin: shape.projection.anchor, basis: shape.projection.basis,
        uv: SIMD4<Float>(shape.tint, shape.opacity),
        info: [
          shape.struck ? 17 : (shape.additive ? 12 : 10), Float(shape.kind.rawValue),
          shape.projection.direction.x, shape.projection.direction.y,
        ]))
  }

  /// One record per struck string, independent of the number of sparks.
  /// Keep it in drawing order so the next playable note occludes the flash.
  func burst(
    _ plane: FretProjection, tint: SIMD3<Float>, gain: Float, age: Float,
    radius: Float, drift: Float, seed: Int, star: Bool, sweep: Bool = false
  ) {
    guard gain > 0.001 else { return }
    tiles.append(RoadTile(
      origin: plane.anchor,
      basis: [plane.basis.x, plane.basis.y, Float(seed & 0x00ff_ffff), star ? 1 : 0],
      uv: SIMD4(tint, gain), info: [sweep ? 19 : 18, age, radius, drift]))
  }

  func surface(_ source: CGRect, rect: CGRect, state: HighwayOutput, board: Bool = false) {
    let t = state.transform
    let start = rect.origin.applying(t)
    let info: SIMD4<Float> =
      board
      ? [8, Float(state.gradient), Float(start.y - FretLayout.center), Float(rect.height)]
      : [13, Float(state.projectionCenter), Float(state.gradient), 0]
    tiles.append(
      RoadTile(
        origin: [Float(start.x), Float(start.y), Float(rect.width * t.a), Float(rect.width * t.b)],
        basis: [
          Float(rect.height * t.c), Float(rect.height * t.d), Float(state.opacity),
          state.additive ? 1 : 0,
        ],
        uv: [Float(source.minX), Float(source.minY), Float(source.maxX), Float(source.maxY)],
        info: info))
  }
  func shadow(top: CGFloat, target: CGFloat, first: CGFloat, last: CGFloat, shade: SIMD4<Float>) {
    tiles.append(
      RoadTile(
        origin: [0, Float(top), 320, 0], basis: [0, Float(480 - top), 1, 0],
        uv: shade,
        info: [1, Float((480 - top) / (target - top)), Float(first), Float(last)]))
  }
  /// Append the header last, above the performance and the lead-in. Change
  /// both viewport values together so the hit plane stays anchored to the
  /// bottom and the old 320-unit input coordinates remain exact.
  func header(_ frame: ScoreFrame, background: MTLTexture? = nil) {
    viewport.y += Float(ScoreFrame.height)
    viewport.z += Float(ScoreFrame.height)
    if let background, tiles.first?.info.x == 3 {
      // Copy native texels 1:1, including on fractional 320-point scales.
      // The economy path still uses linear filtering of a smaller stage.
      tiles[0].origin.y = Float(ScoreFrame.stageTop(pixelsWide: background.width)) - viewport.z
      tiles[0].basis.y = 320 * Float(background.height) / Float(background.width)
    }
    frame.paint { item in
      let p = item.rect
      let base = item.mark.bounds
      let region = item.region.offsetBy(dx: base.minX, dy: base.minY)
      let k = ScoreTile.scale
      let info: SIMD4<Float> = (item.right < 1 || item.top > 0)
        ? [15, Float(item.right), Float(item.top), 0]
        : [14, item.tint.x, item.tint.y, item.tint.z]
      tiles.append(RoadTile(
        origin: [Float(p.minX), Float(p.minY) - viewport.z, Float(p.width), 0],
        basis: [0, Float(p.height), Float(item.opacity), item.additive ? 1 : 0],
        uv: [Float(region.minX * k), Float(region.minY * k),
             Float(region.maxX * k), Float(region.maxY * k)],
        info: info))
    }
  }

  func countdown(elapsed: Int, reduceMotion: Bool) {
    let t = Double(elapsed % 600) / 600
    tiles.append(
      RoadTile(
        origin: [0, -viewport.z, 320, 0], basis: [0, viewport.y, 0.52, 0],
        uv: .zero, info: [6, 0, 0, 0]))
    HighwayOutput(batch: self).sprite(
      "countdown", max(1, 3 - elapsed / 600), x: 160, y: CGFloat(viewport.y / 2 - viewport.z),
      scale: reduceMotion ? 1 : 1 + CGFloat(0.28 * pow(1 - t, 4)), alpha: min(1, (1 - t) * 5))
  }
}

/// Resolve the entire playing surface in the same pass as the note geometry.
/// A separate filter over the displayed frame would soften the HUD and cost
/// another full-screen read and write. The drawable itself stays write-only.
private final class RoadDestination {
  private let pass = MTLRenderPassDescriptor()
  private var multisample: MTLTexture?
  private var width = 0, height = 0, samples = 0

  func prepare(device: MTLDevice, width: Int, height: Int, samples: Int) -> Int {
    if self.width != width || self.height != height || self.samples != samples {
      self.width = width
      self.height = height
      self.samples = samples
      multisample = nil
      if samples > 1 {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.textureType = .type2DMultisample
        desc.sampleCount = samples
        desc.usage = .renderTarget
        #if targetEnvironment(simulator)
          desc.storageMode = .private
        #else
          desc.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
        #endif
        multisample = device.makeTexture(descriptor: desc)
        multisample?.label = "Playfield MSAA"
      }
    }
    return multisample?.sampleCount ?? 1
  }

  func encoder(_ target: MTLTexture, _ command: MTLCommandBuffer) -> MTLRenderCommandEncoder? {
    let color = pass.colorAttachments[0]!
    color.texture = multisample ?? target
    color.resolveTexture = multisample == nil ? nil : target
    color.loadAction = .clear
    color.clearColor = MTLClearColorMake(0.007, 0.005, 0.003, 1)
    color.storeAction = multisample == nil ? .store : .multisampleResolve
    let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    // The encoder now owns its references. Do not retain a swap-chain image.
    color.resolveTexture = nil
    color.texture = nil
    return encoder
  }
}

@MainActor final class RoadRenderer {
  static let shared: RoadRenderer? = {
    guard let artist = ArtistMetal.shared, let art = Sprites.shared.road else { return nil }
    do { return try RoadRenderer(device: artist.device, art: art, library: artist.library) } catch {
      print("Metal highway unavailable", error)
      return nil
    }
  }()
  private let atlas: MTLTexture
  private let surface: MTLTexture
  private let scoreSheet: MTLTexture
  private struct Pipelines {
    let count: Int
    let tiles, geometry, impact: MTLRenderPipelineState
  }
  private let single, economy, full: Pipelines
  private let vertices: MTLBuffer
  private let indices: MTLBuffer
  private init(device: MTLDevice, art: SpriteAtlas.Index, library: MTLLibrary) throws {
    let w = art.width
    let h = art.height
    let td = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    td.usage = .shaderRead
    td.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: td) else {
      throw ArtistMetal.Failure.unavailable
    }
    let uploaded = Sprites.shared.frames.upload { data in
      data.withUnsafeBytes { bytes in
        texture.replace(
          region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes.baseAddress!,
          bytesPerRow: w * 4)
      }
    }
    guard uploaded else { throw ArtistMetal.Failure.unavailable }
    atlas = texture
    func upload(_ bitmap: CGContext?) throws -> MTLTexture {
      guard let bitmap, let pixels = bitmap.data else { throw ArtistMetal.Failure.unavailable }
      let vector = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: bitmap.width, height: bitmap.height, mipmapped: false)
      vector.usage = .shaderRead
      vector.storageMode = .shared
      guard let surface = device.makeTexture(descriptor: vector) else {
        throw ArtistMetal.Failure.unavailable
      }
      surface.replace(
        region: MTLRegionMake2D(0, 0, bitmap.width, bitmap.height), mipmapLevel: 0,
        withBytes: pixels, bytesPerRow: bitmap.bytesPerRow)
      return surface
    }
    surface = try upload(FretSurface.bitmap())
    scoreSheet = try upload(ScoreTile.bitmap())
    let desc = MTLRenderPipelineDescriptor()
    let target = desc.colorAttachments[0]!
    target.pixelFormat = .bgra8Unorm
    target.isBlendingEnabled = true
    target.sourceRGBBlendFactor = .one
    target.sourceAlphaBlendFactor = .one
    target.destinationRGBBlendFactor = .oneMinusSourceAlpha
    target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    func state(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
      guard let vs = library.makeFunction(name: vertex), let fs = library.makeFunction(name: fragment)
      else { throw ArtistMetal.Failure.unavailable }
      desc.vertexFunction = vs
      desc.fragmentFunction = fs
      return try device.makeRenderPipelineState(descriptor: desc)
    }
    func pipelines(_ count: Int) throws -> Pipelines {
      desc.rasterSampleCount = count
      return try Pipelines(count: count, tiles: state("roadVertex", "roadFragment"),
        geometry: state("fretVertex", "fretFragment"),
        impact: state("impactVertex", "impactFragment"))
    }
    single = try pipelines(1)
    economy = device.supportsTextureSampleCount(2) ? (try? pipelines(2)) ?? single : single
    full = device.supportsTextureSampleCount(4) ? (try? pipelines(4)) ?? economy : economy
    func buffer<Element>(_ values: [Element]) -> MTLBuffer? {
      values.withUnsafeBytes { bytes in
        device.makeBuffer(
          bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
      }
    }
    // Narrow bevels and spark gradients have a different slope on each
    // side of a diagonal. Alternate the winding of the two-sided faces so
    // an indexed pair keeps independent MSAA interpolation. The topology,
    // vertex cache and draw count stay the same.
    var faces = FretModel.shared.indices
    for i in stride(from: 3, to: faces.count, by: 6) { faces.swapAt(i + 1, i + 2) }
    guard let vertices = buffer(FretModel.shared.vertices), let indices = buffer(faces)
    else {
      throw ArtistMetal.Failure.unavailable
    }
    self.vertices = vertices
    self.indices = indices
  }
  @discardableResult
  func prepare(_ batch: RoadBatch, width: Int, height: Int, conserve: Bool) -> Int {
    batch.destination.prepare(device: atlas.device, width: width, height: height,
      samples: conserve ? economy.count : full.count)
  }

  func encode(
    _ batch: RoadBatch, background: MTLTexture?, target: MTLTexture, command: MTLCommandBuffer,
    conserve: Bool = false
  ) {
    let count = prepare(batch, width: target.width, height: target.height, conserve: conserve)
    let pipelines = count == 1 ? single : (conserve ? economy : full)
    guard let encoder = batch.destination.encoder(target, command) else { return }
    encoder.setCullMode(.none)
    encoder.setVertexBuffer(vertices, offset: 0, index: 2)
    encoder.setFragmentTexture(atlas, index: 0)
    encoder.setFragmentTexture(background ?? atlas, index: 1)
    encoder.setFragmentTexture(surface, index: 2)
    encoder.setFragmentTexture(scoreSheet, index: 3)
    var vp = batch.viewport
    encoder.setVertexBytes(&vp, length: 16, index: 1)
    // Metal copies these small blocks into the command buffer. No per-note
    // buffers, texture switches or waits for a preceding frame to finish.
    let stride = MemoryLayout<RoadTile>.stride
    let detail = ImpactDetail()
    batch.tiles.withUnsafeBufferPointer { items in
      var cursor = 0
      var current: MTLRenderPipelineState?
      func use(_ state: MTLRenderPipelineState) {
        guard current !== state else { return }
        encoder.setRenderPipelineState(state)
        current = state
      }
      while cursor < items.count {
        let remaining = min(4032 / stride, items.count - cursor)
        let draw = items[cursor].draw
        var n = 1
        while n < remaining && items[cursor + n].draw == draw { n += 1 }
        encoder.setVertexBytes(items.baseAddress! + cursor, length: n * stride, index: 0)
        switch draw {
        case .mesh(let model):
          use(pipelines.geometry)
          let span = FretModel.shared.parts[model]
          encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: span.count, indexType: .uint16, indexBuffer: indices,
            indexBufferOffset: span.lowerBound * MemoryLayout<UInt16>.stride, instanceCount: n)
        case .tile:
          use(pipelines.tiles)
          encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
            instanceCount: n + items[cursor].lightCount)
        case .burst, .sweep:
          use(pipelines.impact)
          // One draw for local bloom and ballistic sparks, one for the
          // curved jets. Both reuse the same four vectors per emitter.
          func emit(_ copies: Int, steps: Int) {
            var group = SIMD2<UInt32>(UInt32(copies), UInt32(steps))
            encoder.setVertexBytes(&group, length: MemoryLayout.size(ofValue: group), index: 3)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0,
              vertexCount: (steps + 1) * 2, instanceCount: n * copies)
          }
          if draw == .sweep {
            emit(detail.sweep, steps: 1)
          } else {
            emit(detail.quads, steps: 1)
            emit(detail.jets, steps: detail.segments)
          }
        }
        cursor += n
      }
    }
    encoder.endEncoding()
  }
}
