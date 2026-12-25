import CoreGraphics
import Foundation
import Metal
import simd

/// Draws `LiquidFrame`s. Everything is made again for every frame, so any
/// moment can be drawn without the one before it.
final class LiquidRenderer {
    private struct FieldUniforms {
        var a, b, notch, poke: SIMD4<Float>
        var shows: SIMD2<Float>
        var aspect, time, goo, wobble, split: Float
        var balls: Int32
    }

    private struct SolveUniforms {
        var h, isFirst: Float
    }

    private struct SceneUniforms {
        var ring, halo, wave: SIMD4<Float>
        var outside, inside: SIMD2<Float>
        var aspect, time, seedA, seedB: Float
        var booms: Int32
    }

    private struct ShadeUniforms {
        var base, mirror, key, tint: SIMD4<Float>
        var look, texel: SIMD2<Float>
        var aspect, time, pixel, film, shadow, wrap, metal: Float
        var ripples, booms: Int32
    }

    private struct GlowUniforms {
        var texel: SIMD2<Float>
        var amount: Float
    }

    private struct FinishUniforms {
        var size: SIMD2<Float>
        var time, glow, grain: Float
    }

    private struct Pipelines {
        let columns, rows, field, solve: MTLComputePipelineState
        let scene, sparks, shade, glowDown, glowUp, finish: MTLRenderPipelineState
    }

    private struct Targets {
        let size: MTLSize
        let field: MTLTexture
        /// Halved each time, two of each to go back and forth between.
        let surface: [(MTLTexture, MTLTexture)]
        let scene: MTLTexture
        let lit: MTLTexture
        let glow: [MTLTexture]
    }

    /// The textures live in memory the processor shares with the graphics
    /// card, which an Intel Mac does not have for them.
    static var isSupported: Bool {
        #if arch(arm64)
            true
        #else
            false
        #endif
    }

    static let outputFormat = MTLPixelFormat.bgra8Unorm
    private static let lightFormat = MTLPixelFormat.rgba16Float
    /// Steps per level, smallest first. Coarse to fine, so nothing has to be
    /// kept between frames.
    private static let steps = [(level: 5, count: 30), (4, 30), (3, 26), (2, 18), (1, 12), (0, 8)]
    private static let maxSparks = 9000
    private static let framesInFlight = 3

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: Pipelines
    private let blank: MTLTexture
    private var targets: Targets?
    private var wordFields: [String: MTLTexture] = [:]
    private(set) var words: [String: LiquidWord] = [:]
    private let sparkBuffers: [MTLBuffer]
    private var frameIndex = 0

    /// Nil on a Mac that cannot draw it.
    init?() async {
        guard Self.isSupported, let device = MTLCreateSystemDefaultDevice(), device.supports32BitFloatFiltering,
              let queue = device.makeCommandQueue(),
              let blank = Self.texture(device, 1, 1, .r32Float),
              let library = try? await device.makeLibrary(source: LiquidShaders.source, options: nil),
              let pipelines = try? await Self.pipelines(device, library)
        else { return nil }
        var far: Float = 1
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &far, bytesPerRow: 4)
        self.device = device
        self.queue = queue
        self.blank = blank
        self.pipelines = pipelines
        sparkBuffers = (0 ..< Self.framesInFlight * 2).compactMap { _ in
            device.makeBuffer(length: Self.maxSparks * MemoryLayout<SIMD4<Float>>.stride * 2)
        }
        guard sparkBuffers.count == Self.framesInFlight * 2 else { return nil }
    }

    private static func pipelines(_ device: MTLDevice, _ library: MTLLibrary) async throws -> Pipelines {
        func compute(_ name: String) async throws -> MTLComputePipelineState {
            guard let function = library.makeFunction(name: name) else { throw CocoaError(.featureUnsupported) }
            return try await device.makeComputePipelineState(function: function)
        }
        func render(
            _ name: String, vertex: String = "screen", _ format: MTLPixelFormat = lightFormat, adds: Bool = false
        ) async throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: name)
            let color = descriptor.colorAttachments[0]
            color?.pixelFormat = format
            if adds {
                color?.isBlendingEnabled = true
                color?.sourceRGBBlendFactor = .one
                color?.destinationRGBBlendFactor = .one
                color?.sourceAlphaBlendFactor = .zero
                color?.destinationAlphaBlendFactor = .one
            }
            return try await device.makeRenderPipelineState(descriptor: descriptor)
        }
        return try await Pipelines(
            columns: compute("distanceColumns"), rows: compute("distanceRows"),
            field: compute("field"), solve: compute("solve"),
            scene: render("scene"), sparks: render("sparkFragment", vertex: "sparkVertex", adds: true),
            shade: render("shade"), glowDown: render("glowDown"), glowUp: render("glowUp", adds: true),
            finish: render("finish", outputFormat)
        )
    }

    // MARK: Words

    /// Reads a word once; the show can only use words that were.
    func read(_ text: String, like placed: String? = nil) async {
        guard words[text] == nil else { return }
        let width = LiquidWord.maskWidth, height = LiquidWord.maskHeight
        let mask = await Task.detached { LiquidWord.mask(text, like: placed) }.value
        guard let ink = Self.texture(device, width, height, .r8Unorm),
              let between = Self.texture(device, width, height, .rg32Float),
              let field = Self.texture(device, width, height, .r32Float),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
        else { return }
        ink.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: mask, bytesPerRow: width)
        encoder.setComputePipelineState(pipelines.columns)
        encoder.setTextures([ink, between], range: 0 ..< 2)
        Self.dispatch(encoder, over: between)
        encoder.setComputePipelineState(pipelines.rows)
        encoder.setTextures([between, field], range: 0 ..< 2)
        Self.dispatch(encoder, over: field)
        encoder.endEncoding()
        await Self.run(commands)
        var distances = [Float](repeating: 0, count: width * height)
        field.getBytes(
            &distances, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
        )
        let measured = distances
        words[text] = await Task.detached { LiquidWord(distances: measured) }.value
        wordFields[text] = field
    }

    private static func run(_ commands: MTLCommandBuffer) async {
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
    }

    // MARK: Frames

    /// `width` and `height` are the pixels to draw at; the output is scaled
    /// to its own size.
    func draw(_ frame: LiquidFrame, width: Int, height: Int, to output: MTLTexture, in commands: MTLCommandBuffer) {
        guard let targets = targets(width: width, height: height) else { return }
        let aspect = Float(width) / Float(height), time = Float(frame.time)
        frameIndex = (frameIndex + 1) % Self.framesInFlight

        guard let compute = commands.makeComputeCommandEncoder() else { return }
        let surface = shape(frame, targets: targets, aspect: aspect, encoder: compute)
        compute.endEncoding()

        let booms = Array(frame.booms.prefix(6))
        var boomData = booms.flatMap { [SIMD4($0.place, $0.strength).float, SIMD4($0.color, 0).float] }
        boomData += [.zero]

        pass(commands, to: targets.scene) { encoder in
            encoder.setRenderPipelineState(pipelines.scene)
            encoder.setFragment(SceneUniforms(
                ring: SIMD4(frame.waveColor, 0).float, halo: frame.halo.float, wave: frame.wave.float,
                outside: frame.outside.float, inside: frame.inside.float,
                aspect: aspect, time: time, seedA: Float(frame.seed), seedB: Float(frame.nextSeed),
                booms: Int32(booms.count)
            ), index: 0)
            encoder.setFragment((frame.palette.lamps + frame.nextPalette.lamps).map { SIMD4($0, 0).float }, index: 1)
            encoder.setFragment(boomData, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            draw(frame.sparksBehind, buffer: sparkBuffers[frameIndex * 2], aspect: aspect, encoder: encoder)
        }
        if let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: targets.scene)
            blit.endEncoding()
        }
        pass(commands, to: targets.lit) { encoder in
            let material = frame.material
            encoder.setRenderPipelineState(pipelines.shade)
            encoder.setFragmentTextures([targets.scene, targets.field, surface], range: 0 ..< 3)
            encoder.setFragment(ShadeUniforms(
                base: SIMD4(material.base, 0).float, mirror: SIMD4(material.mirror, 0).float,
                key: SIMD4(material.key, 0).float, tint: SIMD4(material.tint, 0).float,
                look: frame.look.float, texel: 1 / SIMD2(Float(targets.field.width), Float(targets.field.height)),
                aspect: aspect, time: time, pixel: 1 / Float(height), film: Float(material.film),
                shadow: Float(material.shadow), wrap: Float(material.wrap), metal: Float(material.metal),
                ripples: Int32(min(frame.ripples.count, 8)), booms: Int32(booms.count)
            ), index: 0)
            encoder.setFragment(frame.ripples.prefix(8).map(\.float) + [.zero], index: 1)
            encoder.setFragment(boomData, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            draw(frame.sparksInFront, buffer: sparkBuffers[frameIndex * 2 + 1], aspect: aspect, encoder: encoder)
        }
        glow(targets, commands: commands)
        pass(commands, to: output) { encoder in
            encoder.setRenderPipelineState(pipelines.finish)
            encoder.setFragmentTextures([targets.lit, targets.glow[0]], range: 0 ..< 2)
            encoder.setFragment(FinishUniforms(
                size: SIMD2(Float(width), Float(height)), time: time,
                glow: Float(frame.glow), grain: Float(frame.grain)
            ), index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
    }

    func makeCommands() -> MTLCommandBuffer? {
        queue.makeCommandBuffer()
    }

    /// One moment as a picture.
    func image(_ frame: LiquidFrame, width: Int, height: Int) async -> CGImage? {
        guard let output = Self.texture(device, width, height, Self.outputFormat),
              let commands = makeCommands() else { return nil }
        draw(frame, width: width, height: height, to: output, in: commands)
        await Self.run(commands)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        output.getBytes(
            &pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
        )
        return CGDataProvider(data: Data(pixels) as CFData).flatMap { provider in
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                    .union(.byteOrder32Little),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
    }

    /// The distance field of everything in the frame, then the surface over
    /// it.
    private func shape(
        _ frame: LiquidFrame, targets: Targets, aspect: Float, encoder: MTLComputeCommandEncoder
    ) -> MTLTexture {
        let leaving = frame.leaving.flatMap { word in wordFields[word.text].map { (word, $0) } }
        let arriving = frame.arriving.flatMap { word in wordFields[word.text].map { (word, $0) } }
        func place(_ word: LiquidFrame.Word?) -> SIMD4<Float> {
            word.map { SIMD4($0.x, $0.y, $0.width, $0.melted).float } ?? SIMD4(0, 0, 1, 0)
        }
        let balls = frame.balls.filter { $0.z > 0.0005 }.prefix(LiquidFrame.maxBalls).map { SIMD4($0, 0).float }
        encoder.setComputePipelineState(pipelines.field)
        encoder.setTextures([leaving?.1 ?? blank, arriving?.1 ?? blank, targets.field], range: 0 ..< 3)
        encoder.set(FieldUniforms(
            a: place(leaving?.0), b: place(arriving?.0), notch: SIMD4(0, 0, frame.notch.x, frame.notch.y).float,
            poke: SIMD4(frame.poke, 0).float, shows: SIMD2(leaving == nil ? 0 : 1, arriving == nil ? 0 : 1),
            aspect: aspect, time: Float(frame.time), goo: Float(frame.goo), wobble: Float(frame.wobble),
            split: Float(frame.split), balls: Int32(balls.count)
        ), index: 0)
        encoder.set(balls + [.zero], index: 1)
        Self.dispatch(encoder, over: targets.field)

        encoder.setComputePipelineState(pipelines.solve)
        encoder.setTexture(targets.field, index: 0)
        var last: MTLTexture?
        for (level, count) in Self.steps {
            var (from, to) = targets.surface[level]
            func step(reading source: MTLTexture, isFirst: Bool) {
                encoder.setTexture(source, index: 1)
                encoder.setTexture(to, index: 2)
                encoder.set(SolveUniforms(h: 1 / Float(to.height), isFirst: isFirst ? 1 : 0), index: 0)
                Self.dispatch(encoder, over: to)
                swap(&from, &to)
            }
            step(reading: last ?? blank, isFirst: last != nil)
            for _ in 0 ..< count {
                step(reading: from, isFirst: false)
            }
            last = from
        }
        return last ?? blank
    }

    private func draw(
        _ sparks: [LiquidFrame.Spark], buffer: MTLBuffer, aspect: Float, encoder: MTLRenderCommandEncoder
    ) {
        guard !sparks.isEmpty else { return }
        let count = min(sparks.count, Self.maxSparks)
        let data = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: Self.maxSparks * 2)
        for (index, spark) in sparks.prefix(count).enumerated() {
            data[index * 2] = spark.line
            data[index * 2 + 1] = SIMD4(spark.color, spark.width)
        }
        encoder.setRenderPipelineState(pipelines.sparks)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        withUnsafeBytes(of: aspect) { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
    }

    /// What is too bright for the screen spreads around it.
    private func glow(_ targets: Targets, commands: MTLCommandBuffer) {
        var source = targets.lit
        for (index, target) in targets.glow.enumerated() {
            pass(commands, to: target) { encoder in
                encoder.setRenderPipelineState(pipelines.glowDown)
                encoder.setFragmentTexture(source, index: 0)
                encoder.setFragment(GlowUniforms(
                    texel: 1 / SIMD2(Float(source.width), Float(source.height)), amount: index == 0 ? 1.25 : 0
                ), index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            source = target
        }
        for index in targets.glow.indices.dropFirst().reversed() {
            let from = targets.glow[index]
            pass(commands, to: targets.glow[index - 1], keeps: true) { encoder in
                encoder.setRenderPipelineState(pipelines.glowUp)
                encoder.setFragmentTexture(from, index: 0)
                encoder.setFragment(GlowUniforms(
                    texel: 0.5 / SIMD2(Float(from.width), Float(from.height)), amount: 0.85
                ), index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
    }

    /// `keeps` draws over what is there instead of all of it.
    private func pass(
        _ commands: MTLCommandBuffer, to texture: MTLTexture, keeps: Bool = false,
        _ draw: (MTLRenderCommandEncoder) -> Void
    ) {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = texture
        descriptor.colorAttachments[0].loadAction = keeps ? .load : .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        draw(encoder)
        encoder.endEncoding()
    }

    private func targets(width: Int, height: Int) -> Targets? {
        if let targets, targets.size.width == width, targets.size.height == height {
            return targets
        }
        func half(_ times: Int, _ format: MTLPixelFormat) -> MTLTexture? {
            Self.texture(device, max(width >> times, 2), max(height >> times, 2), format, isPrivate: true)
        }
        let surface = (1 ... 6).compactMap { level -> (MTLTexture, MTLTexture)? in
            guard let one = half(level, .r32Float), let other = half(level, .r32Float) else { return nil }
            return (one, other)
        }
        let glow = (1 ... 6).compactMap { half($0, Self.lightFormat) }
        guard let field = half(1, .r32Float), let lit = half(0, Self.lightFormat),
              let scene = Self.texture(device, width, height, Self.lightFormat, isPrivate: true, mipmapped: true),
              surface.count == 6, glow.count == 6
        else { return nil }
        targets = Targets(
            size: MTLSize(width: width, height: height, depth: 1), field: field, surface: surface, scene: scene,
            lit: lit, glow: glow
        )
        return targets
    }

    private static func texture(
        _ device: MTLDevice, _ width: Int, _ height: Int, _ format: MTLPixelFormat, isPrivate: Bool = false,
        mipmapped: Bool = false
    ) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: mipmapped
        )
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = isPrivate ? .private : .shared
        return device.makeTexture(descriptor: descriptor)
    }

    private static func dispatch(_ encoder: MTLComputeCommandEncoder, over texture: MTLTexture) {
        encoder.dispatchThreads(
            MTLSize(width: texture.width, height: texture.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
    }
}

private extension MTLComputeCommandEncoder {
    /// Through an array, because Metal wants the padding at the end too.
    func set(_ uniforms: some Any, index: Int) {
        [uniforms].withUnsafeBytes { setBytes($0.baseAddress!, length: $0.count, index: index) }
    }

    func set(_ values: [SIMD4<Float>], index: Int) {
        values.withUnsafeBytes { setBytes($0.baseAddress!, length: $0.count, index: index) }
    }
}

private extension MTLRenderCommandEncoder {
    func setFragment(_ uniforms: some Any, index: Int) {
        [uniforms].withUnsafeBytes { setFragmentBytes($0.baseAddress!, length: $0.count, index: index) }
    }

    func setFragment(_ values: [SIMD4<Float>], index: Int) {
        values.withUnsafeBytes { setFragmentBytes($0.baseAddress!, length: $0.count, index: index) }
    }
}

private extension SIMD2<Double> {
    var float: SIMD2<Float> { SIMD2<Float>(self) }
}

private extension SIMD4<Double> {
    var float: SIMD4<Float> { SIMD4<Float>(self) }
}
