import MetalKit
import simd

struct ArtistCamera {
  var center = SIMD3<Float>(0, 0, 1.46)
  var zoom: Float = 270
  var yaw: Float = 0
  var pitch: Float = 0
  var distance: Float = 2.8
  var light = SIMD3<Float>(1, 0.93, 0.75)
  var venue: String? = "avatar"
  var seconds: Float = 0
  var shot: ArtistShot?
  var accents = SIMD3<Float>(1, 0.93, 0.75)
  // Upward shift in normalized device coordinates. Only the gameplay
  // camera extends its lower field of view behind the sides of the pad.
  var verticalShift: Float = 0
  // Previous and current layers in the venue's lightmap array, mix, pyrotechnics.
  var lightLayers = SIMD4<Float>(-1, -1, 1, 0)

  static func lobby(height: Float, seconds: Float) -> Self {
    let extra = min(240, max(0, height - 480))
    return Self(
      center: SIMD3(0, 0, 1.19 - extra * 0.00052), zoom: 270 + extra * 0.22,
      pitch: 0.1026, distance: 1.62, seconds: seconds)
  }

  func vectors(aspect: Float, target: SIMD3<Float>? = nil) -> [SIMD4<Float>] {
    if let shot {
      let q = shot.orientation.inverse
      let scale = 1 / tan(shot.fov * Float.pi / 360)
      var right = q.act([1, 0, 0])
      var up = q.act([0, 1, 0])
      var along = q.act([0, 0, -1])
      if let target, simd_distance(shot.origin, target) > 0.1 {
        along = simd_normalize(target - shot.origin)
        let side = simd_cross(along, SIMD3<Float>(0, 0, 1))
        if simd_length_squared(side) > 1e-5 {
          right = simd_normalize(side)
          up = simd_cross(right, along)
        }
      }
      return [
        SIMD4(shot.origin, 0), SIMD4(right, scale), SIMD4(up, scale * aspect),
        SIMD4(along, seconds), SIMD4(light, 1), SIMD4(accents, verticalShift), lightLayers,
      ]
    }
    let right = SIMD3<Float>(cos(yaw), sin(yaw), 0)
    let along = SIMD3<Float>(-sin(yaw) * cos(pitch), cos(yaw) * cos(pitch), sin(pitch))
    let up = simd_cross(right, along)
    let scale = zoom * distance / 160
    return [
      SIMD4(center, distance), SIMD4(right, scale), SIMD4(up, scale * aspect),
      SIMD4(along, seconds), SIMD4(light, 1), SIMD4(accents, verticalShift), lightLayers,
    ]
  }
}

struct ArtistStyle: Equatable {
  var gender = "female"
  var bass = false
  var enhanced = true
  var wardrobe: [String: String] = [:]
  var colors: [Int: SIMD3<Float>] = [:]

  func outfit(in catalog: ConcertLibrary) -> [String: String] {
    var parts = catalog.defaultOutfits[gender] ?? [:]
    if gender == "male" {
      parts["tf_tops"] = "m_torso_shirt_tee01"
      parts["hf_hair"] = "m_head_hair_spikes01"
    }
    for (slot, value) in wardrobe { parts[slot] = value }
    return parts
  }
  func parts(in catalog: ConcertLibrary) -> [String] {
    var parts = outfit(in: catalog)
    for (covering, covered) in [
      ("hf_hats", "hf_hair"), ("tf_tops", "la_accessories"),
      ("tf_tops", "ra_accessories"), ("lt_bottoms", "ff_shoes"),
    ] {
      if let id = parts[covering], Closet.byID[id]?.cover == true,
        let inner = parts[covered], let alt = Closet.byID[inner]?.alt, !alt.isEmpty
      {
        parts[covered] = alt
      }
    }
    parts["hf_facepaint"] = nil
    parts[bass ? "is_guitar" : "is_bass"] = nil
    return parts.values.filter { !$0.isEmpty && catalog.parts[$0] != nil }.sorted()
  }

  var dyes: [SIMD4<Float>] {
    var palette = Array(repeating: SIMD4<Float>(1, 1, 1, 1), count: 32)
    let female = gender == "female"
    palette[1] = female ? [1.32, 0.055, 0.055, 1] : [1.75, 1.75, 1.72, 1]
    palette[2] = female ? [0.14, 0.09, 0.08, 1] : [1.22, 1.22, 1.22, 1]
    palette[3] = female ? [1.65, 0.08, 0.09, 1] : [0.69, 0.4, 0.22, 1]
    palette[4] = female ? [1.1, 0.04, 0.05, 1] : [0.52, 0.22, 0.08, 1]
    palette[5] = female ? [0.9, 0.92, 0.9, 1] : [0.24, 0.46, 0.92, 1]
    palette[6] = [0.24, 0.26, 0.3, 1]
    palette[7] = [0.26, 0.23, 0.24, 1]
    palette[22] = female ? [1.64, 0.15, 0.19, 1] : [0.49, 0.28, 0.16, 1]
    palette[23] = female ? [1.15, 1.07, 0.95, 1] : [0.8, 0.47, 0.26, 1]
    palette[24] = [0.65, 0.14, 0.075, 1]
    palette[26] = [1.10, 1.04, 1.01, 1]
    palette[27] = [0.25, 0.84, 1.32, 1]
    for (i, c) in colors where palette.indices.contains(i) { palette[i] = SIMD4(c, 1) }
    return palette
  }
}

@MainActor final class ArtistMetal {
  static let shared: ArtistMetal? = {
    do { return try ArtistMetal() } catch {
      print("Artist rendering unavailable", error)
      return nil
    }
  }()
  let model: ConcertModel
  let device: MTLDevice
  let queue: MTLCommandQueue
  let library: MTLLibrary
  let sampleCount: Int
  private let mesh: MTLBuffer
  private let refinedMesh: MTLBuffer?
  private let pipeline: MTLRenderPipelineState
  private let enhance: MTLComputePipelineState
  private let depthState: MTLDepthStencilState
  private let stage: VenueMetal
  private final class Textile {
    let material, mask: MTLTexture
    init(_ color: MTLTexture, _ mask: MTLTexture) {
      self.material = color
      self.mask = mask
    }
  }
  private let textiles = NSCache<NSString, Textile>()
  private struct Piece {
    let geometry: MTLBuffer
    let mesh: ConcertLibrary.Mesh
    let fabric: Textile
    let type: UInt32
  }
  // Pin just the active outfit. Browsing the wardrobe may evict other
  // textures without causing a new upload during a performance.
  private struct Outfit {
    let style: ArtistStyle
    let paint: MTLTexture?
    let pieces: [Piece]
    let palette: [SIMD4<Float>]
  }
  private var active: Outfit?

  enum Failure: Error { case unavailable }
  private init() throws {
    guard let model = ConcertModel.shared, let device = MTLCreateSystemDefaultDevice(),
      let queue = device.makeCommandQueue(),
      let mesh = model.geometry.withUnsafeBytes({ b in
        device.makeBuffer(bytes: b.baseAddress!, length: b.count, options: .storageModeShared)
      })
    else { throw Failure.unavailable }
    self.model = model
    self.device = device
    sampleCount = device.supportsTextureSampleCount(4) ? 4
      : (device.supportsTextureSampleCount(2) ? 2 : 1)
    #if LOCAL_RESOURCES
      library = try device.makeLibrary(URL: URL(filePath: ".work/default.metallib"))
    #else
      library = try device.makeDefaultLibrary(bundle: .main)
    #endif
    self.stage = try VenueMetal(
      device: device, model: model, sampleCount: sampleCount, library: library)
    self.queue = queue
    self.mesh = mesh
    self.refinedMesh = model.refinedGeometry?.withUnsafeBytes { b in
      device.makeBuffer(bytes: b.baseAddress!, length: b.count, options: .storageModeShared)
    }
    guard let function = library.makeFunction(name: "refineFabric") else {
      throw Failure.unavailable
    }
    enhance = try device.makeComputePipelineState(function: function)
    textiles.totalCostLimit = 40 * 1024 * 1024
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: "dressed")
    descriptor.fragmentFunction = library.makeFunction(name: "cloth")
    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
    descriptor.depthAttachmentPixelFormat = .depth32Float
    descriptor.rasterSampleCount = sampleCount
    // Opaque surfaces still write depth. The material's alpha controls
    // which MSAA samples survive at hair and fabric cut-outs.
    descriptor.isAlphaToCoverageEnabled = sampleCount > 1
    descriptor.isAlphaToOneEnabled = sampleCount > 1
    pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    let depth = MTLDepthStencilDescriptor()
    depth.depthCompareFunction = .lessEqual
    depth.isDepthWriteEnabled = true
    guard let state = device.makeDepthStencilState(descriptor: depth) else {
      throw Failure.unavailable
    }
    depthState = state
  }

  func preload(_ venue: String) async {
    await stage.preload(venue)
  }
  #if LOCAL_RESOURCES
    var venueCount: Int { stage.residentVenues.count }
    var residentVenues: Set<String> { stage.residentVenues }
  #endif
  func prepare(style: ArtistStyle, venue: String) {
    stage.prepare(venue)
    _ = outfit(style)
  }

  #if CHECK_FABRIC
    func inspect(_ id: String, enhanced: Bool) -> (MTLTexture, MTLTexture)? {
      guard let textile = textures(id, enhanced: enhanced) else { return nil }
      return (textile.material, textile.mask)
    }
  #endif

  private func textures(_ id: String, enhanced: Bool) -> Textile? {
    let key = (enhanced ? id + "@2x" : id) as NSString
    if let cached = textiles.object(forKey: key) { return cached }
    guard let info = model.catalog.textures[id] else { return nil }
    func plane(_ w: Int, _ h: Int, _ rgb: Bool) -> MTLTexture? {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: rgb ? .rgba8Unorm : .r8Unorm, width: w, height: h, mipmapped: rgb && !enhanced)
      d.usage = .shaderRead
      d.storageMode = .shared
      guard let tx = device.makeTexture(descriptor: d) else { return nil }
      let rect = MTLRegionMake2D(0, 0, w, h)
      if rgb || info.maskWidth != nil {
        let kind: MaterialArchive.Kind = rgb ? .color : .mask
        let key = kind.key(id)
        guard let entry = model.materials.entries[key], entry.width == w, entry.height == h,
          let pixels = model.materials.pixels(key)
        else { return nil }
        pixels.withUnsafeBytes { b in
          tx.replace(
            region: rect, mipmapLevel: 0, withBytes: b.baseAddress!,
            bytesPerRow: w * (rgb ? 4 : 1))
        }
      } else {
        var zero: UInt8 = 0
        tx.replace(region: rect, mipmapLevel: 0, withBytes: &zero, bytesPerRow: 1)
      }
      guard rgb else { return tx }
      guard let command = queue.makeCommandBuffer() else { return nil }
      var result = tx
      if enhanced {
        let hd = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .rgba8Unorm, width: w * 2, height: h * 2, mipmapped: true)
        hd.storageMode = .private
        hd.usage = [.shaderRead, .shaderWrite]
        guard let enlarged = device.makeTexture(descriptor: hd),
          let compute = command.makeComputeCommandEncoder()
        else { return nil }
        compute.setComputePipelineState(enhance)
        compute.setTexture(tx, index: 0)
        compute.setTexture(enlarged, index: 1)
        compute.dispatchThreads(
          MTLSize(width: w * 2, height: h * 2, depth: 1),
          threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        compute.endEncoding()
        result = enlarged
      }
      guard let blit = command.makeBlitCommandEncoder() else { return nil }
      blit.generateMipmaps(for: result)
      blit.endEncoding()
      command.commit()
      return result
    }
    guard let color = plane(info.width, info.height, true),
      let mask = plane(info.maskWidth ?? 1, info.maskHeight ?? 1, false)
    else { return nil }
    let material = Textile(color, mask)
    textiles.setObject(material, forKey: key, cost: color.allocatedSize + mask.allocatedSize)
    return material
  }

  private func outfit(_ style: ArtistStyle) -> Outfit {
    if let active, active.style == style { return active }
    func fabric(_ id: String) -> Textile? {
      if style.enhanced, let high = textures(id, enhanced: true) { return high }
      return textures(id, enhanced: false)
    }
    let paint = style.wardrobe["hf_facepaint"].flatMap { fabric($0)?.material }
    var pieces = [Piece]()
    for part in style.parts(in: model.catalog) {
      let hd = style.enhanced && refinedMesh != nil && model.refinedParts[part] != nil
      let buffer = hd ? refinedMesh! : mesh
      for object in (hd ? model.refinedParts[part] : model.catalog.parts[part]) ?? [] {
        guard let cloth = fabric(object.texture) else { continue }
        let name = object.texture
        let type: UInt32 =
          name.contains("_base_head")
          ? (paint == nil ? 1 : 6)
          : name.contains("hair")
            ? 2
            : name.hasPrefix("guitar_") || name.hasPrefix("bass_")
              ? 3 : name.contains("_acc_") ? 4 : 0
        pieces.append(Piece(geometry: buffer, mesh: object, fabric: cloth, type: type))
      }
    }
    let prepared = Outfit(style: style, paint: paint, pieces: pieces, palette: style.dyes)
    active = prepared
    return prepared
  }

  func render(
    _ pass: MTLRenderPassDescriptor, style: ArtistStyle, camera: ArtistCamera, action: Performance
  ) -> MTLCommandBuffer? {
    guard let texture = pass.colorAttachments[0].texture,
      let command = queue.makeCommandBuffer(),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { return nil }
    var target: SIMD3<Float>?
    let palette = model.palette(
      action, gender: style.gender, follow: camera.shot?.follow ?? "", target: &target)
    var vectors = camera.vectors(
      aspect: Float(texture.width) / Float(texture.height), target: target)
    vectors[4].w = style.enhanced ? 1 : 0
    let materials = outfit(style)
    if let venue = camera.venue { stage.draw(venue: venue, encoder: encoder, vectors: vectors) }
    encoder.setRenderPipelineState(pipeline)
    encoder.setDepthStencilState(depthState)
    encoder.setCullMode(.none)
    palette.withUnsafeBytes { data in
      encoder.setVertexBytes(data.baseAddress!, length: data.count, index: 1)
    }
    vectors.withUnsafeBytes { data in
      encoder.setVertexBytes(data.baseAddress!, length: data.count, index: 2)
      encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 1)
    }
    materials.palette.withUnsafeBytes { data in
      encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 0)
    }
    for piece in materials.pieces {
      var material = SIMD2<UInt32>(piece.type, UInt32(sampleCount))
      encoder.setFragmentBytes(&material, length: MemoryLayout.size(ofValue: material), index: 2)
      encoder.setVertexBuffer(piece.geometry, offset: piece.mesh.vertex, index: 0)
      encoder.setFragmentTexture(piece.fabric.material, index: 0)
      encoder.setFragmentTexture(piece.fabric.mask, index: 1)
      encoder.setFragmentTexture(materials.paint ?? piece.fabric.material, index: 2)
      encoder.drawIndexedPrimitives(
        type: .triangle, indexCount: piece.mesh.count, indexType: .uint16,
        indexBuffer: piece.geometry, indexBufferOffset: piece.mesh.index)
    }
    encoder.endEncoding()
    return command
  }
}

extension ArtistMetal {
  /// Use the same camera, skinning, shading and MSAA for the photo booth,
  /// result cards and deterministic offline verification frames.
  func image(style: ArtistStyle, camera: ArtistCamera, action: Performance, width: Int, height: Int)
    -> CGImage?
  {
    guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
    func texture(_ format: MTLPixelFormat, _ samples: Int, readable: Bool = false) -> MTLTexture? {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: width, height: height, mipmapped: false)
      d.usage = .renderTarget
      d.storageMode = readable ? .shared : .private
      d.textureType = samples > 1 ? .type2DMultisample : .type2D
      d.sampleCount = samples
      return device.makeTexture(descriptor: d)
    }
    guard let output = texture(.bgra8Unorm, 1, readable: true),
      let depth = texture(.depth32Float, sampleCount)
    else { return nil }
    let pass = MTLRenderPassDescriptor()
    let color = pass.colorAttachments[0]!
    if sampleCount > 1 {
      guard let target = texture(.bgra8Unorm, sampleCount) else { return nil }
      color.texture = target
      color.resolveTexture = output
      color.storeAction = .multisampleResolve
    } else {
      color.texture = output
      color.storeAction = .store
    }
    color.loadAction = .clear
    color.clearColor = MTLClearColorMake(0, 0, 0, camera.venue == nil ? 0 : 1)
    pass.depthAttachment.texture = depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare
    pass.depthAttachment.clearDepth = 1
    guard let command = render(pass, style: style, camera: camera, action: action) else {
      return nil
    }
    command.commit()
    command.waitUntilCompleted()
    guard command.status == .completed else { return nil }
    var data = Data(count: 4 * width * height)
    data.withUnsafeMutableBytes { p in
      output.getBytes(
        p.baseAddress!, bytesPerRow: 4 * width, from: MTLRegionMake2D(0, 0, width, height),
        mipmapLevel: 0)
    }
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(
        .byteOrder32Little),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
}
