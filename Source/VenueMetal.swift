import MetalKit

private extension ConcertLibrary.Scenery {
  var proceduralSurface: Float? {
    MaterialArchive.proceduralSurface(texture, mesh: name)
  }
  var needsTexture: Bool { optic == nil && proceduralSurface == nil }
}

struct VenueLighting: Decodable {
  struct Material: Decodable {
    let mapped, additive, blend, depth: Bool
  }
  let layers: [String: Int]
  let count: Int
  let materials: [String: Material]
  static let catalog: [String: Self] = {
    guard let data = try? Data(contentsOf: resource("Concert/Lighting.plist")) else { return [:] }
    return (try? PropertyListDecoder().decode([String: Self].self, from: data)) ?? [:]
  }()
}

@MainActor final class VenueMetal {
  private struct Draw {
    let mesh: ConcertLibrary.Scenery
    let texture: MTLTexture
    let settings: SIMD4<Float>
    let pipeline: Int
    let writeDepth: Bool
  }
  private struct SetList {
    let maps: MTLTexture
    let draws: [Draw]
  }
  private let device: MTLDevice
  private let model: ConcertModel
  private let stage: MTLBuffer
  private var recent = [String]()
  private var ready = [String: SetList]()
  private let pipelines: [MTLRenderPipelineState]
  private let depth, transparent: MTLDepthStencilState

  init(device: MTLDevice, model: ConcertModel, sampleCount: Int, library lib: MTLLibrary) throws {
    self.device = device
    self.model = model
    stage = model.scenery.withUnsafeBytes { p in
      device.makeBuffer(bytes: p.baseAddress!, length: p.count, options: .storageModeShared)!
    }
    func pipeline(_ blend: Bool, _ additive: Bool) throws -> MTLRenderPipelineState {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = lib.makeFunction(name: "rigging")
      d.fragmentFunction = lib.makeFunction(name: "backdrop")
      d.depthAttachmentPixelFormat = .depth32Float
      d.rasterSampleCount = sampleCount
      let color = d.colorAttachments[0]!
      color.pixelFormat = .bgra8Unorm
      color.isBlendingEnabled = blend
      color.sourceRGBBlendFactor = .sourceAlpha
      color.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
      color.sourceAlphaBlendFactor = .one
      color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
      return try device.makeRenderPipelineState(descriptor: d)
    }
    pipelines = try [pipeline(false, false), pipeline(true, false), pipeline(true, true)]
    let d = MTLDepthStencilDescriptor()
    d.depthCompareFunction = .lessEqual
    d.isDepthWriteEnabled = true
    depth = device.makeDepthStencilState(descriptor: d)!
    d.isDepthWriteEnabled = false
    transparent = device.makeDepthStencilState(descriptor: d)!
  }

  // A scene is prepared away from the render thread. A texture has a single
  // owner until the completed set is handed to the main actor.
  private struct Upload {
    let textures: [String: MTLTexture]
    let maps: MTLTexture
  }
  private struct Request: Sendable {
    let venue: String
    let names: Set<String>
    let lights: Int
    let archive: MaterialArchive
    let device: MTLDevice

    func build() -> sending Upload? {
      var textures = [String: MTLTexture]()
      for name in names {
        guard let texture = archive.texture(MaterialArchive.Kind.stage.key(name), device: device)
        else { return nil }
        textures[name] = texture
      }
      let maps: MTLTexture
      if lights > 0 {
        guard let texture = archive.texture(MaterialArchive.Kind.light.key(venue), device: device),
          texture.arrayLength == lights
        else { return nil }
        maps = texture
      } else {
        let info = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        info.textureType = .type2DArray
        info.storageMode = .shared
        info.usage = .shaderRead
        guard let tx = device.makeTexture(descriptor: info) else { return nil }
        var white = UInt32.max
        tx.replace(
          region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: 0, withBytes: &white,
          bytesPerRow: 4, bytesPerImage: 4)
        maps = tx
      }
      return Upload(textures: textures, maps: maps)
    }
    @concurrent func load() async -> sending Upload? { build() }
  }

  private func request(_ venue: String) -> Request? {
    if ready[venue] != nil {
      if venue != "avatar", recent.last != venue, recent.count == 2 { recent.swapAt(0, 1) }
      return nil
    }
    guard let meshes = model.catalog.stages[venue] else { return nil }
    return Request(
      venue: venue, names: Set(meshes.compactMap { $0.needsTexture ? $0.texture : nil }),
      lights: VenueLighting.catalog[venue]?.count ?? 0, archive: model.materials, device: device)
  }
  func preload(_ venue: String) async {
    guard let query = request(venue), let upload = await query.load() else { return }
    install(upload, for: venue)
  }
  func prepare(_ venue: String) {
    guard let query = request(venue), let upload = query.build() else {
      return
    }
    install(upload, for: venue)
  }
  #if LOCAL_RESOURCES
    var residentVenues: Set<String> { Set(ready.keys) }
  #endif
  private func install(_ upload: Upload, for venue: String) {
    guard ready[venue] == nil, let meshes = model.catalog.stages[venue] else { return }
    let lighting = VenueLighting.catalog[venue]
    var draws = [Draw]()
    for mesh in meshes {
      // A procedural light doesn't sample the material slot. Reuse an
      // already bound stage texture to satisfy the shared pipeline layout.
      guard
        let tx = mesh.needsTexture ? upload.textures[mesh.texture] : upload.textures.values.first
      else { return }
      let material = lighting?.materials[mesh.material]
      let mapped = material?.mapped == true && (lighting?.count ?? 0) > 0
      let pipeline = material?.additive == true ? 2 : material?.blend == true ? 1 : 0
      let rays = mesh.material.hasPrefix("godrays")
      let fire = mesh.material.hasPrefix("pyro")
      // Some travelling shots pass through the lighting truss or the
      // reflective ring. These translucent props must not mask the player
      // in the depth buffer while fading through the foreground.
      let foreground = venue != "avatar"
        && (mesh.material.hasPrefix("rigging") || mesh.material == "shiny")
      let effect: Float =
        switch mesh.optic {
        case "flare": 2
        case "lens": 3
        case "shaft": 4
        case "panel": 5
        case "wash": 6
        case "halo": 7
        case "marquee": 8
        case "flood": 9
        default: mesh.proceduralSurface ?? (foreground ? 15 : (rays ? 1 : 0))
        }
      let state = SIMD4<Float>(mapped ? 1 : 0, rays ? 0.13 : 1, effect, fire ? 1 : 0)
      draws.append(
        Draw(
          mesh: mesh, texture: tx, settings: state, pipeline: pipeline,
          writeDepth: mesh.optic == nil && !foreground && (material?.depth ?? true)))
    }
    // Draw solids first. Stable ordering preserves the authored transparent layers.
    draws.sort { a, b in
      if a.writeDepth != b.writeDepth { return a.writeDepth }
      return a.pipeline < b.pipeline
    }
    // Keep the lobby, the current stage and one other recent stage.
    // Submitted command buffers retain their inputs until the GPU is done.
    if venue != "avatar" {
      recent.append(venue)
      if recent.count > 2 { ready.removeValue(forKey: recent.removeFirst()) }
    }
    ready[venue] = SetList(maps: upload.maps, draws: draws)
  }
  func draw(venue: String, encoder: MTLRenderCommandEncoder, vectors: [SIMD4<Float>]) {
    if ready[venue] == nil { prepare(venue) }
    guard let set = ready[venue] else { return }
    var uniforms = vectors
    if uniforms[6].y < 0 {
      let layer = Float(VenueLighting.catalog[venue]?.layers["light_default"] ?? 0)
      uniforms[6] = SIMD4(layer, layer, 1, 0)
    }
    uniforms.withUnsafeBytes { b in
      encoder.setVertexBytes(b.baseAddress!, length: b.count, index: 1)
      encoder.setFragmentBytes(b.baseAddress!, length: b.count, index: 1)
    }
    encoder.setFragmentTexture(set.maps, index: 1)
    encoder.setVertexBuffer(stage, offset: 0, index: 0)
    var current = -1
    var writes: Bool?
    for draw in set.draws {
      if draw.settings.w > 0 && uniforms[6].w == 0 { continue }
      if draw.pipeline != current {
        current = draw.pipeline
        encoder.setRenderPipelineState(pipelines[current])
      }
      if draw.writeDepth != writes {
        writes = draw.writeDepth
        encoder.setDepthStencilState(draw.writeDepth ? depth : transparent)
      }
      let m = draw.mesh
      var state = draw.settings
      encoder.setFragmentBytes(&state, length: 16, index: 2)
      encoder.setVertexBufferOffset(m.vertex, index: 0)
      encoder.setFragmentTexture(draw.texture, index: 0)
      encoder.drawIndexedPrimitives(
        type: .triangle, indexCount: m.count, indexType: .uint16,
        indexBuffer: stage, indexBufferOffset: m.index)
    }
  }
}
