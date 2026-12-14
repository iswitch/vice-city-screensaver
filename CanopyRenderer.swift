import CoreGraphics
import Foundation
import Metal
import QuartzCore

private struct Scene {
    var camera: SIMD4<Float>
    var angles: SIMD4<Float>
    var sky: SIMD4<Float>
    var pixelSize: SIMD2<Float>
    var skyPlates: SIMD2<UInt32>
}

private struct PalmPlacement {
    var x: Float
    var z: Float
    var scale: Float
    var angle: Float
    var variant: Int
}

private let course: [PalmPlacement] = [
    .init(x: -8.0, z: 17.0, scale: 1.03, angle: -0.35, variant: 0),
    .init(x: -9.6, z: 28.7, scale: 0.87, angle: 1.24, variant: 2),
    .init(x: -7.5, z: 43.2, scale: 1.03, angle: 2.04, variant: 1),
    .init(x: -12.1, z: 52.4, scale: 0.94, angle: 2.83, variant: 0),
    .init(x: -8.0, z: 62.8, scale: 0.98, angle: 4.93, variant: 2),
    .init(x: -8.9, z: 78.9, scale: 0.86, angle: 0.61, variant: 1),
    .init(x: -7.8, z: 94.7, scale: 1.08, angle: 3.42, variant: 0),
    .init(x: -10.0, z: 112.9, scale: 0.95, angle: 2.23, variant: 1),
    .init(x: 9.0, z: 19.8, scale: 1.00, angle: -0.22, variant: 1),
    .init(x: 11.6, z: 26.1, scale: 0.89, angle: 4.14, variant: 2),
    .init(x: 8.6, z: 37.5, scale: 0.87, angle: 1.94, variant: 0),
    .init(x: 8.6, z: 51.1, scale: 1.00, angle: 3.86, variant: 2),
    .init(x: 9.4, z: 65.8, scale: 1.02, angle: 2.61, variant: 1),
    .init(x: 9.3, z: 82.4, scale: 0.98, angle: 1.43, variant: 0),
    .init(x: 12.4, z: 99.3, scale: 0.94, angle: 4.07, variant: 2),
    .init(x: 8.5, z: 116.9, scale: 1.03, angle: 0.78, variant: 1),
    // Stagger the outer rows so the edges stay framed between passes of the nearer palms.
    .init(x: -16.7, z: 34.6, scale: 0.90, angle: 2.40, variant: 0),
    .init(x: 15.9, z: 47.8, scale: 0.85, angle: 5.26, variant: 1),
    .init(x: -17.5, z: 93.6, scale: 0.86, angle: 4.18, variant: 2),
    .init(x: 17.0, z: 114.0, scale: 0.90, angle: 1.67, variant: 0),
    .init(x: -14.4, z: 12.6, scale: 1.00, angle: 1.97, variant: 2),
    .init(x: 16.2, z: 16.7, scale: 0.95, angle: 3.28, variant: 0),
    .init(x: -16.4, z: 62.4, scale: 0.93, angle: 1.00, variant: 1),
    .init(x: 14.8, z: 73.0, scale: 1.02, angle: 4.65, variant: 2),
    .init(x: -15.6, z: 112.5, scale: 0.95, angle: 3.90, variant: 0),
    .init(x: 17.2, z: 91.6, scale: 0.89, angle: 0.40, variant: 1)
]

enum CanopyError: Error {
    case resource(String)
    case graphics
}

enum CanopySkyMode: String, CaseIterable {
    case system, clock, dawn, day, goldenHour, sunset, blueHour, night

    static let optionID = "skyMode"

    fileprivate var plate: CanopySkyPlate? {
        switch self {
        case .system, .clock: nil
        case .dawn: .dawn
        case .day: .day
        case .goldenHour: .goldenHour
        case .sunset: .sunset
        case .blueHour: .blueHour
        case .night: .night
        }
    }

    static var localHour: Double {
        let now = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute, .second, .nanosecond], from: Date())
        let seconds = Double(now.second ?? 0) + Double(now.nanosecond ?? 0) / 1e9
        return Double(now.hour ?? 0) + Double(now.minute ?? 0) / 60 + seconds / 3600
    }
}

fileprivate struct CanopyLighting: Equatable {
    let tint: SIMD4<Float>
    let haze: SIMD4<Float>
    let nightWeight: Float

    static let day = Self(tint: SIMD4(0.373, 0.240, 0.392, 0), haze: SIMD4(0.488, 0.344, 0.533, 0), nightWeight: 0)
    static let blue = Self(tint: SIMD4(0.072, 0.047, 0.140, 0), haze: SIMD4(0.190, 0.107, 0.285, 0), nightWeight: 0)
    static let night = Self(tint: SIMD4(0.049, 0.031, 0.087, 0), haze: SIMD4(0.117, 0.075, 0.194, 0), nightWeight: 1)
}

fileprivate enum CanopySkyPlate: UInt32 {
    // These indexes match the six original gradients in Canopy.metal.
    case dawn, day, goldenHour, sunset, blueHour, night

    var lighting: CanopyLighting {
        switch self {
        case .blueHour: .blue
        case .night: .night
        default: .day
        }
    }

    static let clock: [(hour: Double, plate: Self)] = [
        (6, .dawn), (9, .day), (15, .goldenHour), (18, .sunset),
        (20, .blueHour), (23, .night), (30, .dawn),
    ]
}

fileprivate struct CanopySkyBlend: Equatable {
    let first: CanopySkyPlate
    let second: CanopySkyPlate
    let amount: Float
    let light: CanopyLighting

    init(_ first: CanopySkyPlate, _ second: CanopySkyPlate, amount: Float, lighting: CanopyLighting? = nil) {
        self.first = first
        self.second = second
        self.amount = amount
        let a = first.lighting
        let b = second.lighting
        light = lighting ?? CanopyLighting(tint: a.tint + (b.tint - a.tint) * amount,
                                           haze: a.haze + (b.haze - a.haze) * amount,
                                           nightWeight: a.nightWeight + (b.nightWeight - a.nightWeight) * amount)
    }
}

struct CanopyAttachments {
    private let color: MTLTexture?
    private let depth: MTLTexture

    fileprivate let skyPipeline: MTLRenderPipelineState
    fileprivate let palmPipeline: MTLRenderPipelineState

    init(renderer: CanopyRenderer, width: Int, height: Int, displayScale: CGFloat) throws {
        let samples = displayScale <= 1 ? renderer.standardSamples : renderer.retinaSamples
        guard let pipelines = renderer.pipelines[samples] else { throw CanopyError.graphics }
        (skyPipeline, palmPipeline) = pipelines
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: CanopyRenderer.depthFormat,
                                                                  width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        if samples > 1 {
            // Apple GPUs resolve the samples on-chip into the existing IOSurface.
            descriptor.textureType = .type2DMultisample
            descriptor.storageMode = renderer.device.supportsFamily(.apple2) ? .memoryless : .private
            descriptor.sampleCount = samples
        } else {
            descriptor.storageMode = .private
        }
        guard let depth = renderer.device.makeTexture(descriptor: descriptor) else { throw CanopyError.graphics }
        self.depth = depth

        if samples > 1 {
            descriptor.pixelFormat = CanopyRenderer.colorFormat
            guard let color = renderer.device.makeTexture(descriptor: descriptor) else { throw CanopyError.graphics }
            self.color = color
        } else {
            color = nil
        }
    }

    func renderPass(for output: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color ?? output
        pass.colorAttachments[0].loadAction = .dontCare
        if color != nil { pass.colorAttachments[0].resolveTexture = output }
        pass.colorAttachments[0].storeAction = color == nil ? .store : .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        return pass
    }
}

final class CanopyRenderer {
    static let loopDuration: Double = 64
    static let colorFormat: MTLPixelFormat = .bgra8Unorm
    static let depthFormat: MTLPixelFormat = .depth32Float

    let device: MTLDevice
    let queue: MTLCommandQueue
    fileprivate let standardSamples: Int
    fileprivate let retinaSamples: Int
    fileprivate let pipelines: [Int: (MTLRenderPipelineState, MTLRenderPipelineState)]
    private let depthState: MTLDepthStencilState
    private let meshes: [(buffer: MTLBuffer, indices: MTLBuffer, count: Int)]

    init(device: MTLDevice, resources: URL) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw CanopyError.graphics }
        self.queue = queue
        let shader = try String(contentsOf: resources.appendingPathComponent("Canopy.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: shader, options: nil)

        // A 1× leaflet tip can cover just a fraction of a pixel. Retina needs fewer samples.
        let tiled = device.supportsFamily(.apple2)
        standardSamples = (tiled ? [8, 4, 2] : [4, 2]).first(where: device.supportsTextureSampleCount) ?? 1
        retinaSamples = tiled && device.supportsTextureSampleCount(2) ? 2 : 1
        var states: [Int: (MTLRenderPipelineState, MTLRenderPipelineState)] = [:]
        for samples in Set([standardSamples, retinaSamples]) {
            let pipeline = MTLRenderPipelineDescriptor()
            pipeline.colorAttachments[0].pixelFormat = Self.colorFormat
            pipeline.depthAttachmentPixelFormat = Self.depthFormat
            pipeline.rasterSampleCount = samples
            pipeline.vertexFunction = library.makeFunction(name: "skyVertex")
            pipeline.fragmentFunction = library.makeFunction(name: "skyFragment")
            let sky = try device.makeRenderPipelineState(descriptor: pipeline)

            pipeline.vertexFunction = library.makeFunction(name: "palmVertex")
            pipeline.fragmentFunction = library.makeFunction(name: "palmFragment")
            let palms = try device.makeRenderPipelineState(descriptor: pipeline)
            states[samples] = (sky, palms)
        }
        pipelines = states

        let depth = MTLDepthStencilDescriptor()
        depth.isDepthWriteEnabled = true
        depth.depthCompareFunction = .less
        guard let depthState = device.makeDepthStencilState(descriptor: depth) else { throw CanopyError.graphics }
        self.depthState = depthState
        meshes = try (0..<3).map { variant in
            let mesh = makePalm(variant: variant)
            let buffer = mesh.vertices.withUnsafeBytes { bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            }
            let indices = mesh.indices.withUnsafeBytes { bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            }
            guard let buffer, let indices else { throw CanopyError.graphics }
            return (buffer, indices, mesh.indices.count)
        }
    }

    func snapshot(time: Double, dark: Bool, skyMode: CanopySkyMode = .system,
                  skyHour: Double? = nil, width: Int, height: Int, displayScale: CGFloat = 1) throws -> CGImage {
        // The wallpaper replays the presented scene time offscreen. The live path never reads pixels back.
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.colorFormat,
                                                             width: width, height: height, mipmapped: false)
        color.storageMode = .shared
        color.usage = .renderTarget
        let attachments = try CanopyAttachments(renderer: self, width: width, height: height, displayScale: displayScale)
        guard let texture = device.makeTexture(descriptor: color),
              let command = queue.makeCommandBuffer() else { throw CanopyError.graphics }
        let pass = attachments.renderPass(for: texture)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw CanopyError.graphics }
        encode(encoder, attachments: attachments, time: time, dark: dark, skyMode: skyMode, skyHour: skyHour, width: width, height: height)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        return try capture(texture: texture)
    }

    func capture(texture: MTLTexture) throws -> CGImage {
        let width = texture.width, height = texture.height
        let stride = width * 4
        var pixels = Data(count: stride * height)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!, bytesPerRow: stride,
                             from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                 bytesPerRow: stride, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmap),
                                 provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw CanopyError.graphics }
        return image
    }

    static func clockSkyChanged(since previousHour: Double, at hour: Double) -> Bool {
        clockSky(at: previousHour) != clockSky(at: hour)
    }

    private static func clockSky(at hour: Double) -> CanopySkyBlend {
        let frames = CanopySkyPlate.clock
        let dayHour = hour < frames[0].hour ? hour + 24 : hour
        let nextIndex = frames.firstIndex { $0.hour > dayHour } ?? frames.count - 1
        let current = frames[nextIndex - 1]
        let next = frames[nextIndex]
        // Blend during the hour before each existing time-of-day anchor.
        let progress = Float(min(1, max(0, 1 + dayHour - next.hour)))
        if progress == 0 { return CanopySkyBlend(current.plate, current.plate, amount: 0) }
        return CanopySkyBlend(current.plate, next.plate, amount: progress * progress * (3 - 2 * progress))
    }

    func encode(_ encoder: MTLRenderCommandEncoder, attachments: CanopyAttachments, time: Double, dark: Bool, skyMode: CanopySkyMode = .system,
                skyHour: Double? = nil, width: Int, height: Int) {
        let distance: Float = 122
        let elapsed = time.truncatingRemainder(dividingBy: Self.loopDuration)
        let fraction = Float((elapsed < 0 ? elapsed + Self.loopDuration : elapsed) / Self.loopDuration)
        let phase = fraction * 2 * .pi
        let traveled = fraction * distance
        let sky: CanopySkyBlend
        switch skyMode {
        case .system:
            let blend: Float = 0.51 - 0.34 * cos(phase) + 0.11 * sin(phase * 2)
            sky = dark
                ? CanopySkyBlend(.night, .blueHour, amount: blend, lighting: .night)
                : CanopySkyBlend(.goldenHour, .dawn, amount: blend, lighting: .day)
        case .clock:
            sky = Self.clockSky(at: skyHour ?? CanopySkyMode.localHour)
        default:
            let plate = skyMode.plate ?? .sunset
            sky = CanopySkyBlend(plate, plate, amount: 0)
        }
        let tint = sky.light.tint
        let daylightGlow: Float = 0.026 + 0.008 * cos(phase)
        let glow = daylightGlow * (1 - sky.light.nightWeight) + 0.008 * sky.light.nightWeight
        let cameraHeight: Float = 1.64 + 0.11 * sin(phase * 2)
        var scene = Scene(camera: SIMD4(0.66 * sin(phase), cameraHeight, 0, 1 / tan(25.0 * .pi / 180)),
                          angles: SIMD4(0.044 * sin(phase - 0.27),
                                        0.482 + 0.051 * cos(phase + 0.31),
                                        0.011 * sin(phase * 2 - 0.3), phase),
                          sky: SIMD4(sky.amount, glow, sky.light.nightWeight * 0.86, Float(height) / Float(width)),
                          pixelSize: SIMD2(1 / Float(width), 1 / Float(height)),
                          skyPlates: SIMD2(sky.first.rawValue, sky.second.rawValue))

        var instances = [[Tree]](repeating: [], count: 3)
        // Draw the next copy past the loop seam so distant palms are already visible before they approach.
        for (index, palm) in course.enumerated() {
            let raw = palm.z - traveled + 24
            let z = raw - floor(raw / distance) * distance - 24
            let tone = 0.91 + 0.12 * cos(Float(index) * 2.4)
            let x = palm.x * (0.98 + 0.08 * Float(index % 3))
            for depth in [z, z + distance] where depth >= -21 && depth < 144 {
                // Establish a faint silhouette in the distance, then gradually give it full contrast.
                let distant = min(1, max(0, (144 - depth) / 18))
                let approaching = min(1, max(0, (128 - depth) / 62))
                let alpha = 0.34 * distant * distant * (3 - 2 * distant)
                          + 0.66 * approaching * approaching * (3 - 2 * approaching)
                // One tint per palm keeps the trunk and all fronds flat even during a close pass.
                let fog = min(1, max(0, (depth - 8) / 96))
                var color = tint * tone
                color += (sky.light.haze - color) * (0.70 * fog * fog * (3 - 2 * fog))
                color.w = alpha
                let motion = SIMD4(cos(palm.angle), sin(palm.angle), Float(index) * 1.29, 0)
                instances[palm.variant].append(Tree(location: SIMD4(x, 0, depth, palm.scale),
                                                    motion: motion, silhouette: color))
            }
        }

        encoder.setRenderPipelineState(attachments.skyPipeline)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.setRenderPipelineState(attachments.palmPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 2)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        for (variant, visibleTrees) in instances.enumerated() where !visibleTrees.isEmpty {
            let mesh = meshes[variant]
            encoder.setVertexBuffer(mesh.buffer, offset: 0, index: 0)
            visibleTrees.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
            }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.count, indexType: .uint16,
                                          indexBuffer: mesh.indices, indexBufferOffset: 0,
                                          instanceCount: visibleTrees.count)
        }
    }
}
