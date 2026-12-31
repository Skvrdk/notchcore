import MetalPerformanceShaders

/// A bright picture and its glow: what the full-screen wallpapers draw on before it goes to the screen.
final class Glass {
    /// Dots of the picture in a point.
    static let sharp: CGFloat = 1.5
    private let gpu: MTLDevice, near: MPSImageGaussianBlur, far: MPSImageGaussianBlur
    private var small: MTLTexture?
    private(set) var sheet: MTLTexture?, halo: [MTLTexture] = []

    init(_ gpu: MTLDevice) {
        (self.gpu, near, far) = (gpu, MPSImageGaussianBlur(device: gpu, sigma: 2.5), MPSImageGaussianBlur(device: gpu, sigma: 15))
        for blur in [near, far] { blur.edgeMode = .zero } // beyond the edges it is dark, or the light there would pile up
    }

    static func texture(_ gpu: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, levels: Int = 1, _ usage: MTLTextureUsage, _ storage: MTLStorageMode = .private) -> MTLTexture? {
        let all = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        (all.mipmapLevelCount, all.usage, all.storageMode) = (levels, usage, storage)
        return gpu.makeTexture(descriptor: all)
    }

    static func pipeline(_ library: MTLLibrary, _ vertex: String, _ fragment: String, _ format: MTLPixelFormat, _ mix: (MTLBlendFactor, MTLBlendFactor)? = nil) -> MTLRenderPipelineState? {
        let all = MTLRenderPipelineDescriptor(), color = all.colorAttachments[0]!
        (all.vertexFunction, all.fragmentFunction, color.pixelFormat) = (library.makeFunction(name: vertex), library.makeFunction(name: fragment), format)
        if let mix {
            color.isBlendingEnabled = true
            (color.sourceRGBBlendFactor, color.destinationRGBBlendFactor, color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = (mix.0, mix.1, mix.0, mix.1)
        }
        return try? library.device.makeRenderPipelineState(descriptor: all)
    }

    static func paint(_ commands: MTLCommandBuffer, _ texture: MTLTexture, _ load: MTLLoadAction, _ clear: MTLClearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1), _ body: (MTLRenderCommandEncoder) -> Void) {
        let pass = MTLRenderPassDescriptor()
        (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (texture, load, .store)
        pass.colorAttachments[0].clearColor = clear
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        body(encoder)
        encoder.endEncoding()
    }

    /// True when the picture is new and empty.
    func fit(_ width: Int, _ height: Int) -> Bool {
        guard sheet?.width != width || sheet?.height != height else { return false }
        sheet = Self.texture(gpu, .rgba16Float, width, height, levels: 4, [.renderTarget, .shaderRead, .pixelFormatView])
        small = sheet?.makeTextureView(pixelFormat: .rgba16Float, textureType: .type2D, levels: 3..<4, slices: 0..<1)
        halo = small.map { small in (0..<2).compactMap { _ in Self.texture(gpu, .rgba16Float, small.width, small.height, [.shaderRead, .shaderWrite]) } } ?? []
        return true
    }

    /// Makes the glow and puts all three textures on the screen with `show`.
    func finish(_ commands: MTLCommandBuffer, _ show: MTLRenderPipelineState, into target: MTLTexture) {
        guard let sheet, let small, halo.count == 2 else { return }
        if let blit = commands.makeBlitCommandEncoder() { blit.generateMipmaps(for: sheet); blit.endEncoding() }
        near.encode(commandBuffer: commands, sourceTexture: small, destinationTexture: halo[0])
        far.encode(commandBuffer: commands, sourceTexture: small, destinationTexture: halo[1])
        Self.paint(commands, target, .dontCare) { encoder in
            encoder.setRenderPipelineState(show)
            for (i, texture) in ([sheet] + halo).enumerated() { encoder.setFragmentTexture(texture, index: i) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
    }

    /// One triangle over the whole picture, and noise against steps in the dark.
    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Page { float4 at [[position]]; float2 place; };
    vertex Page whole(uint corner [[vertex_id]]) {
        float2 place = float2(corner == 1 ? 2 : 0, corner == 2 ? 2 : 0);
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), place };
    }
    static float grain(float2 at) { return (fract(52.9829 * fract(dot(at, float2(0.06711, 0.00584)))) - 0.5) / 255; }

    """
}
