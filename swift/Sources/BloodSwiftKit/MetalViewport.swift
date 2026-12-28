import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import simd

// MARK: - C-ABI Struct Layouts (Zero JSON Per Frame)

/// Matches Blood `blood_swift_kit.MetalCamera` (48 bytes).
public struct BSKMetalCamera: Sendable {
    public var eye: SIMD3<Float>
    public var fovDeg: Float
    public var target: SIMD3<Float>
    public var nearZ: Float
    public var up: SIMD3<Float>
    public var farZ: Float

    public static func read(from ptr: UnsafeRawPointer) -> BSKMetalCamera {
        let f = ptr.assumingMemoryBound(to: Float.self)
        return BSKMetalCamera(
            eye: SIMD3<Float>(f[0], f[1], f[2]),
            fovDeg: f[3],
            target: SIMD3<Float>(f[4], f[5], f[6]),
            nearZ: f[7],
            up: SIMD3<Float>(f[8], f[9], f[10]),
            farZ: f[11]
        )
    }
}

/// Matches Blood `blood_swift_kit.MetalInstance` (96 bytes) and MSL `InstanceData`.
private struct BSKMetalInstanceLayout {
    static let stride = 96
}

/// Matches Blood `blood_swift_kit.MetalLineVertex` (32 bytes) and MSL `LineVertex`.
private struct BSKMetalLineLayout {
    static let stride = 32
}

/// Frame-level uniforms passed to MSL shaders.
private struct BSKMetalFrameUniforms {
    var viewProj: simd_float4x4
    var cameraPos: SIMD4<Float>
    var timeAndFlags: SIMD4<Float> // x=time, y=wireframe, z=selectedPickId, w=0
}

/// Flat C-ABI input event (32 bytes, zero JSON) matching Blood `MetalInputEvent`.
public struct BSKMetalInputEvent: Sendable {
    public static let kindNone: UInt32 = 0
    public static let kindOrbit: UInt32 = 1
    public static let kindPan: UInt32 = 2
    public static let kindZoom: UInt32 = 3
    public static let kindPickDown: UInt32 = 4
    public static let kindPickDrag: UInt32 = 5
    public static let kindPickUp: UInt32 = 6
    public static let kindPreset: UInt32 = 7
    public static let kindWireframe: UInt32 = 8
    public static let kindPlayToggle: UInt32 = 9
    public static let kindResize: UInt32 = 10

    public var kind: UInt32 = 0
    public var pickId: UInt32 = 0
    public var modifiers: UInt32 = 0 // bit0=shift, bit1=option(altitude), bit2=cmd
    public var pad: UInt32 = 0
    public var f0: Float = 0
    public var f1: Float = 0
    public var f2: Float = 0
    public var f3: Float = 0

    public func write(to ptr: UnsafeMutableRawPointer) {
        ptr.storeBytes(of: kind, toByteOffset: 0, as: UInt32.self)
        ptr.storeBytes(of: pickId, toByteOffset: 4, as: UInt32.self)
        ptr.storeBytes(of: modifiers, toByteOffset: 8, as: UInt32.self)
        ptr.storeBytes(of: pad, toByteOffset: 12, as: UInt32.self)
        ptr.storeBytes(of: f0, toByteOffset: 16, as: Float.self)
        ptr.storeBytes(of: f1, toByteOffset: 20, as: Float.self)
        ptr.storeBytes(of: f2, toByteOffset: 24, as: Float.self)
        ptr.storeBytes(of: f3, toByteOffset: 28, as: Float.self)
    }
}

private enum BSKMetalMath {
    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(eye - target)
        let xRaw = simd_cross(up, z)
        let x = simd_length_squared(xRaw) > 1e-8 ? simd_normalize(xRaw) : SIMD3<Float>(1, 0, 0)
        let y = simd_cross(z, x)
        let t = SIMD3<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye))
        return simd_float4x4(columns: (
            SIMD4<Float>(x.x, y.x, z.x, 0),
            SIMD4<Float>(x.y, y.y, z.y, 0),
            SIMD4<Float>(x.z, y.z, z.z, 0),
            SIMD4<Float>(t.x, t.y, t.z, 1)
        ))
    }

    static func perspectiveRH(fovDeg: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        let f = 1.0 / tan(fovDeg * Float.pi / 360.0)
        let a = max(aspect, 0.01)
        let dz = max(farZ - nearZ, 0.01)
        return simd_float4x4(columns: (
            SIMD4<Float>(f / a, 0, 0, 0),
            SIMD4<Float>(0, f, 0, 0),
            SIMD4<Float>(0, 0, -farZ / dz, -1),
            SIMD4<Float>(0, 0, -(farZ * nearZ) / dz, 0)
        ))
    }
}

// MARK: - Embedded Metal Shading Language (MSL 3.0)

private enum BSKMetalShaders {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct FrameUniforms {
        float4x4 viewProj;
        float4 cameraPos;
        float4 timeAndFlags;
    };

    struct GpuVertex {
        packed_float3 pos;
        packed_float3 normal;
        packed_float4 color;
        float emissive;
        float roughness;
    };

    struct InstanceData {
        float4x4 model;
        float4 tint;
        uint meshId;
        uint pickId;
        uint flags;
        uint pad;
    };

    struct LineVertex {
        float4 posDist;
        float4 color;
    };

    struct MeshOut {
        float4 position [[position]];
        float3 worldPos;
        float3 worldNormal;
        float4 color;
        float emissive;
        float roughness;
        uint flags;
    };

    vertex MeshOut bsk_mesh_vertex(
        const device GpuVertex* vertices [[buffer(0)]],
        const device InstanceData* instances [[buffer(1)]],
        constant FrameUniforms& uniforms [[buffer(2)]],
        constant uint& instanceOffset [[buffer(3)]],
        uint vid [[vertex_id]],
        uint iid [[instance_id]]
    ) {
        GpuVertex v = vertices[vid];
        InstanceData inst = instances[instanceOffset + iid];

        float4 wp = inst.model * float4(float3(v.pos), 1.0);
        float3x3 m3 = float3x3(inst.model[0].xyz, inst.model[1].xyz, inst.model[2].xyz);
        float3 wn = normalize(m3 * float3(v.normal));

        MeshOut out;
        out.position = uniforms.viewProj * wp;
        out.worldPos = wp.xyz;
        out.worldNormal = wn;
        out.color = float4(v.color) * inst.tint;
        out.emissive = v.emissive;
        out.roughness = v.roughness;
        out.flags = inst.flags;
        return out;
    }

    static float3 bsk_aces(float3 x) {
        const float a = 2.51;
        const float b = 0.03;
        const float c = 2.43;
        const float d = 0.59;
        const float e = 0.14;
        return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
    }

    fragment float4 bsk_mesh_fragment(
        MeshOut in [[stage_in]],
        constant FrameUniforms& uniforms [[buffer(2)]]
    ) {
        float3 N = normalize(in.worldNormal);
        float3 V = normalize(uniforms.cameraPos.xyz - in.worldPos);
        if (dot(N, V) < 0.0) {
            N = -N;
        }

        if (uniforms.timeAndFlags.y > 0.5) {
            float3 wireCol = mix(in.color.rgb, float3(0.42, 0.88, 1.0), 0.55);
            if ((in.flags & 2u) != 0u) {
                wireCol = in.color.rgb * 1.15;
            }
            return float4(pow(clamp(wireCol, 0.0, 1.0), float3(1.0 / 2.2)), 1.0);
        }

        float3 albedo = in.color.rgb;
        float ndotv = clamp(dot(N, V), 0.0, 1.0);
        float fresnel = pow(1.0 - ndotv, 3.0);

        if ((in.flags & 2u) != 0u) {
            float3 L = normalize(float3(0.45, 0.85, 0.50));
            float ndotl = clamp(dot(N, L), 0.0, 1.0);
            float3 lit = albedo * (0.52 + 0.58 * ndotl) + float3(0.28) * pow(clamp(dot(N, normalize(L + V)), 0.0, 1.0), 28.0);
            lit += albedo * fresnel * 0.45;
            if ((in.flags & 1u) != 0u) {
                lit += float3(0.45, 0.42, 0.18) * (0.4 + 0.6 * fresnel);
            }
            return float4(pow(bsk_aces(lit), float3(1.0 / 2.2)), in.color.a);
        }

        if (in.emissive > 0.5) {
            return float4(pow(bsk_aces(albedo * 1.85), float3(1.0 / 2.2)), in.color.a);
        }

        float3 Lkey  = normalize(float3(0.55, 0.82, 0.52));
        float3 Lfill = normalize(float3(-0.72, 0.44, -0.35));
        float3 Lrim  = normalize(float3(-0.22, 0.36, -0.90));

        float diffKey  = max(dot(N, Lkey), 0.0);
        float diffFill = max(dot(N, Lfill), 0.0);
        float diffRim  = max(dot(N, Lrim), 0.0);

        float3 skyAmb = float3(0.18, 0.23, 0.31);
        float3 gndAmb = float3(0.10, 0.09, 0.08);
        float3 hemi = mix(gndAmb, skyAmb, N.y * 0.5 + 0.5);

        float rough = clamp(in.roughness, 0.08, 0.95);
        float shininess = mix(96.0, 8.0, rough);
        float specStrength = mix(0.65, 0.10, rough);

        float3 Hkey = normalize(Lkey + V);
        float specKey = pow(max(dot(N, Hkey), 0.0), shininess) * specStrength;

        float3 Hrim = normalize(Lrim + V);
        float specRim = pow(max(dot(N, Hrim), 0.0), shininess * 0.6) * (specStrength * 0.45);

        float3 light = hemi
            + float3(1.38, 1.28, 1.15) * diffKey
            + float3(0.36, 0.48, 0.68) * diffFill
            + float3(0.45, 0.42, 0.38) * diffRim;

        float3 col = albedo * light
            + float3(1.0, 0.96, 0.90) * specKey
            + float3(0.55, 0.72, 0.95) * specRim
            + float3(0.14, 0.22, 0.34) * fresnel * 0.55;

        if ((in.flags & 1u) != 0u) {
            col += float3(0.22, 0.82, 1.0) * (0.25 + 0.75 * fresnel);
        }

        return float4(pow(bsk_aces(col), float3(1.0 / 2.2)), in.color.a);
    }

    struct LineOut {
        float4 position [[position]];
        float4 color;
        float dist;
        float camDist;
    };

    vertex LineOut bsk_line_vertex(
        const device LineVertex* verts [[buffer(0)]],
        constant FrameUniforms& uniforms [[buffer(2)]],
        uint vid [[vertex_id]]
    ) {
        LineVertex v = verts[vid];
        float3 wp = v.posDist.xyz;
        LineOut out;
        out.position = uniforms.viewProj * float4(wp, 1.0);
        out.color = v.color;
        out.dist = v.posDist.w;
        out.camDist = length(uniforms.cameraPos.xyz - wp);
        return out;
    }

    fragment float4 bsk_line_solid_fragment(LineOut in [[stage_in]]) {
        float fade = clamp(1.15 - in.camDist / 420.0, 0.25, 1.0);
        return float4(in.color.rgb, in.color.a * fade);
    }

    fragment float4 bsk_line_dashed_fragment(LineOut in [[stage_in]]) {
        float phase = fmod(abs(in.dist), 4.2);
        if (phase > 2.45) {
            discard_fragment();
        }
        return in.color;
    }

    struct PickOut {
        float4 position [[position]];
        uint pickId [[flat]];
    };

    vertex PickOut bsk_pick_vertex(
        const device GpuVertex* vertices [[buffer(0)]],
        const device InstanceData* instances [[buffer(1)]],
        constant FrameUniforms& uniforms [[buffer(2)]],
        constant uint& instanceOffset [[buffer(3)]],
        uint vid [[vertex_id]],
        uint iid [[instance_id]]
    ) {
        GpuVertex v = vertices[vid];
        InstanceData inst = instances[instanceOffset + iid];
        float4 wp = inst.model * float4(float3(v.pos), 1.0);
        PickOut out;
        out.position = uniforms.viewProj * wp;
        out.pickId = inst.pickId;
        return out;
    }

    fragment uint bsk_pick_fragment(PickOut in [[stage_in]]) {
        return in.pickId;
    }
    """
}

// MARK: - Retained Metal 3 Renderer

private struct BSKRetainedMesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    let triangleCount: UInt32
}

/// Retained Metal 3 renderer powering `metal_viewport` (4x MSAA, Depth32Float, hardware `r32Uint` GPU Pick ID,
/// solid/wireframe/dashed-line pipelines, and offscreen PNG snapshots using the identical render pass).
public final class BSKMetalRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue

    private let meshPSO: MTLRenderPipelineState
    private let lineSolidPSO: MTLRenderPipelineState
    private let lineDashedPSO: MTLRenderPipelineState
    private let pickPSO: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let lineDepthState: MTLDepthStencilState

    private let lock = NSLock()
    private var nextMeshId: UInt32 = 1
    private var meshes: [UInt32: BSKRetainedMesh] = [:]

    private var instanceBuffer: MTLBuffer?
    private var instanceCapacity: Int = 0
    private var instanceCount: Int = 0
    private var instanceMeta: [(meshId: UInt32, pickId: UInt32)] = []

    private var solidLineBuffer: MTLBuffer?
    private var solidLineCapacity: Int = 0
    private var solidLineCount: Int = 0

    private var dashedLineBuffer: MTLBuffer?
    private var dashedLineCapacity: Int = 0
    private var dashedLineCount: Int = 0

    private var camera = BSKMetalCamera(
        eye: SIMD3<Float>(0, 35, 95),
        fovDeg: 46,
        target: SIMD3<Float>(0, 12, 0),
        nearZ: 0.4,
        up: SIMD3<Float>(0, 1, 0),
        farZ: 1400
    )
    private var wireframe: Bool = false
    private var timeSec: Float = 0
    private var selectedPickId: UInt32 = 0

    // Cached offscreen targets
    private var offW: Int = 0
    private var offH: Int = 0
    private var offMSAATex: MTLTexture?
    private var offResolveTex: MTLTexture?
    private var offDepthTex: MTLTexture?

    // Cached GPU Pick ID targets
    private var pickW: Int = 0
    private var pickH: Int = 0
    private var pickIdTex: MTLTexture?
    private var pickDepthTex: MTLTexture?

    // Per-viewport flat event queue (zero JSON)
    private var flatEvents: [BSKMetalInputEvent] = []

    public init?(device dev: MTLDevice) {
        guard let queue = dev.makeCommandQueue() else { return nil }
        self.device = dev
        self.commandQueue = queue

        do {
            let lib = try dev.makeLibrary(source: BSKMetalShaders.source, options: nil)
            guard let meshV = lib.makeFunction(name: "bsk_mesh_vertex"),
                  let meshF = lib.makeFunction(name: "bsk_mesh_fragment"),
                  let lineV = lib.makeFunction(name: "bsk_line_vertex"),
                  let lineSF = lib.makeFunction(name: "bsk_line_solid_fragment"),
                  let lineDF = lib.makeFunction(name: "bsk_line_dashed_fragment"),
                  let pickV = lib.makeFunction(name: "bsk_pick_vertex"),
                  let pickF = lib.makeFunction(name: "bsk_pick_fragment") else {
                return nil
            }

            let meshDesc = MTLRenderPipelineDescriptor()
            meshDesc.vertexFunction = meshV
            meshDesc.fragmentFunction = meshF
            meshDesc.rasterSampleCount = 4
            meshDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            meshDesc.colorAttachments[0].isBlendingEnabled = true
            meshDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            meshDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            meshDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            meshDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            meshDesc.depthAttachmentPixelFormat = .depth32Float
            self.meshPSO = try dev.makeRenderPipelineState(descriptor: meshDesc)

            let lineSolidDesc = MTLRenderPipelineDescriptor()
            lineSolidDesc.vertexFunction = lineV
            lineSolidDesc.fragmentFunction = lineSF
            lineSolidDesc.rasterSampleCount = 4
            lineSolidDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            lineSolidDesc.colorAttachments[0].isBlendingEnabled = true
            lineSolidDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            lineSolidDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            lineSolidDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            lineSolidDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            lineSolidDesc.depthAttachmentPixelFormat = .depth32Float
            self.lineSolidPSO = try dev.makeRenderPipelineState(descriptor: lineSolidDesc)

            let lineDashedDesc = MTLRenderPipelineDescriptor()
            lineDashedDesc.vertexFunction = lineV
            lineDashedDesc.fragmentFunction = lineDF
            lineDashedDesc.rasterSampleCount = 4
            lineDashedDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            lineDashedDesc.colorAttachments[0].isBlendingEnabled = true
            lineDashedDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            lineDashedDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            lineDashedDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            lineDashedDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            lineDashedDesc.depthAttachmentPixelFormat = .depth32Float
            self.lineDashedPSO = try dev.makeRenderPipelineState(descriptor: lineDashedDesc)

            let pickDesc = MTLRenderPipelineDescriptor()
            pickDesc.vertexFunction = pickV
            pickDesc.fragmentFunction = pickF
            pickDesc.rasterSampleCount = 1
            pickDesc.colorAttachments[0].pixelFormat = .r32Uint
            pickDesc.depthAttachmentPixelFormat = .depth32Float
            self.pickPSO = try dev.makeRenderPipelineState(descriptor: pickDesc)

            let dsDesc = MTLDepthStencilDescriptor()
            dsDesc.depthCompareFunction = .lessEqual
            dsDesc.isDepthWriteEnabled = true
            guard let ds = dev.makeDepthStencilState(descriptor: dsDesc) else { return nil }
            self.depthState = ds

            let ldsDesc = MTLDepthStencilDescriptor()
            ldsDesc.depthCompareFunction = .lessEqual
            ldsDesc.isDepthWriteEnabled = false
            guard let lds = dev.makeDepthStencilState(descriptor: ldsDesc) else { return nil }
            self.lineDepthState = lds
        } catch {
            return nil
        }

        super.init()
    }

    public func uploadMesh(vertsPtr: UnsafePointer<Float>, floatCount: Int, indicesPtr: UnsafePointer<UInt32>, indexCount: Int) -> UInt32 {
        guard floatCount >= 36, indexCount >= 3 else { return 0 }
        let vBytes = floatCount * MemoryLayout<Float>.stride
        let iBytes = indexCount * MemoryLayout<UInt32>.stride
        guard let vb = device.makeBuffer(bytes: vertsPtr, length: vBytes, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: indicesPtr, length: iBytes, options: .storageModeShared) else {
            return 0
        }
        lock.lock()
        let id = nextMeshId
        nextMeshId += 1
        meshes[id] = BSKRetainedMesh(
            vertexBuffer: vb,
            indexBuffer: ib,
            indexCount: indexCount,
            triangleCount: UInt32(indexCount / 3)
        )
        lock.unlock()
        return id
    }

    public func clearMeshes() {
        lock.lock()
        meshes.removeAll(keepingCapacity: true)
        nextMeshId = 1
        instanceCount = 0
        instanceMeta.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    public func setCamera(_ cam: BSKMetalCamera, wireframe: Bool, timeSec: Float, selectedPickId: UInt32) {
        lock.lock()
        self.camera = cam
        self.wireframe = wireframe
        self.timeSec = timeSec
        self.selectedPickId = selectedPickId
        lock.unlock()
    }

    public func submitInstances(ptr: UnsafeRawPointer?, count: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let ptr, count > 0 else {
            instanceCount = 0
            instanceMeta.removeAll(keepingCapacity: true)
            return
        }
        let neededBytes = count * BSKMetalInstanceLayout.stride
        if instanceBuffer == nil || count > instanceCapacity {
            let cap = max(count, 64)
            instanceBuffer = device.makeBuffer(length: cap * BSKMetalInstanceLayout.stride, options: .storageModeShared)
            instanceCapacity = cap
        }
        if let buf = instanceBuffer {
            memcpy(buf.contents(), ptr, neededBytes)
        }
        instanceCount = count
        instanceMeta.removeAll(keepingCapacity: true)
        for i in 0..<count {
            let base = i * BSKMetalInstanceLayout.stride
            let meshId = ptr.load(fromByteOffset: base + 80, as: UInt32.self)
            let pickId = ptr.load(fromByteOffset: base + 84, as: UInt32.self)
            instanceMeta.append((meshId, pickId))
        }
    }

    public func submitLines(
        solidPtr: UnsafeRawPointer?, solidCount: Int,
        dashedPtr: UnsafeRawPointer?, dashedCount: Int
    ) {
        lock.lock()
        defer { lock.unlock() }

        if let solidPtr, solidCount > 0 {
            let needed = solidCount * BSKMetalLineLayout.stride
            if solidLineBuffer == nil || solidCount > solidLineCapacity {
                let cap = max(solidCount, 2048)
                solidLineBuffer = device.makeBuffer(length: cap * BSKMetalLineLayout.stride, options: .storageModeShared)
                solidLineCapacity = cap
            }
            if let buf = solidLineBuffer {
                memcpy(buf.contents(), solidPtr, needed)
            }
            solidLineCount = solidCount
        } else {
            solidLineCount = 0
        }

        if let dashedPtr, dashedCount > 0 {
            let needed = dashedCount * BSKMetalLineLayout.stride
            if dashedLineBuffer == nil || dashedCount > dashedLineCapacity {
                let cap = max(dashedCount, 256)
                dashedLineBuffer = device.makeBuffer(length: cap * BSKMetalLineLayout.stride, options: .storageModeShared)
                dashedLineCapacity = cap
            }
            if let buf = dashedLineBuffer {
                memcpy(buf.contents(), dashedPtr, needed)
            }
            dashedLineCount = dashedCount
        } else {
            dashedLineCount = 0
        }
    }

    public func pushFlatEvent(_ ev: BSKMetalInputEvent) {
        lock.lock()
        defer { lock.unlock() }
        if let last = flatEvents.last, last.kind == ev.kind {
            if ev.kind == BSKMetalInputEvent.kindOrbit || ev.kind == BSKMetalInputEvent.kindPan {
                var m = last
                m.f0 += ev.f0
                m.f1 += ev.f1
                flatEvents[flatEvents.count - 1] = m
                return
            } else if ev.kind == BSKMetalInputEvent.kindZoom {
                var m = last
                m.f0 += ev.f0
                flatEvents[flatEvents.count - 1] = m
                return
            } else if ev.kind == BSKMetalInputEvent.kindPickDrag || ev.kind == BSKMetalInputEvent.kindResize {
                flatEvents[flatEvents.count - 1] = ev
                return
            }
        }
        flatEvents.append(ev)
    }

    public func popFlatEvent() -> BSKMetalInputEvent? {
        lock.lock()
        defer { lock.unlock() }
        if flatEvents.isEmpty { return nil }
        return flatEvents.removeFirst()
    }

    private func makeUniforms(aspect: Float) -> BSKMetalFrameUniforms {
        let view = BSKMetalMath.lookAt(eye: camera.eye, target: camera.target, up: camera.up)
        let proj = BSKMetalMath.perspectiveRH(
            fovDeg: camera.fovDeg,
            aspect: aspect,
            nearZ: max(camera.nearZ, 0.05),
            farZ: max(camera.farZ, 100.0)
        )
        return BSKMetalFrameUniforms(
            viewProj: proj * view,
            cameraPos: SIMD4<Float>(camera.eye.x, camera.eye.y, camera.eye.z, 1.0),
            timeAndFlags: SIMD4<Float>(timeSec, wireframe ? 1.0 : 0.0, Float(selectedPickId), 0.0)
        )
    }

    private func encodeScene(encoder: MTLRenderCommandEncoder, width: Int, height: Int) -> (drawCalls: UInt32, trisDrawn: UInt32) {
        let aspect = Float(width) / Float(max(height, 1))
        var uniforms = makeUniforms(aspect: aspect)
        var drawCalls: UInt32 = 0
        var trisDrawn: UInt32 = 0

        if instanceCount > 0, let instBuf = instanceBuffer {
            encoder.setRenderPipelineState(meshPSO)
            encoder.setDepthStencilState(depthState)
            encoder.setTriangleFillMode(wireframe ? .lines : .fill)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(instBuf, offset: 0, index: 1)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<BSKMetalFrameUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BSKMetalFrameUniforms>.stride, index: 2)

            for i in 0..<instanceCount {
                let meta = instanceMeta[i]
                guard let mesh = meshes[meta.meshId] else { continue }
                var offset = UInt32(i)
                encoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&offset, length: MemoryLayout<UInt32>.stride, index: 3)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: mesh.indexCount,
                    indexType: .uint32,
                    indexBuffer: mesh.indexBuffer,
                    indexBufferOffset: 0,
                    instanceCount: 1
                )
                drawCalls += 1
                trisDrawn += mesh.triangleCount
            }
        }

        if solidLineCount >= 2, let lineBuf = solidLineBuffer {
            encoder.setRenderPipelineState(lineSolidPSO)
            encoder.setDepthStencilState(lineDepthState)
            encoder.setTriangleFillMode(.fill)
            encoder.setVertexBuffer(lineBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<BSKMetalFrameUniforms>.stride, index: 2)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: solidLineCount)
            drawCalls += 1
        }

        if dashedLineCount >= 2, let dashBuf = dashedLineBuffer {
            encoder.setRenderPipelineState(lineDashedPSO)
            encoder.setDepthStencilState(lineDepthState)
            encoder.setTriangleFillMode(.fill)
            encoder.setVertexBuffer(dashBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<BSKMetalFrameUniforms>.stride, index: 2)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: dashedLineCount)
            drawCalls += 1
        }

        return (drawCalls, trisDrawn)
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let passDesc = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return
        }
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0.058, green: 0.074, blue: 0.106, alpha: 1.0)
        passDesc.depthAttachment.clearDepth = 1.0

        lock.lock()
        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) {
            _ = encodeScene(encoder: enc, width: Int(view.drawableSize.width), height: Int(view.drawableSize.height))
            enc.endEncoding()
        }
        lock.unlock()

        cmdBuf.present(drawable)
        cmdBuf.commit()
    }

    public func pickAt(normX: Float, normY: Float, viewWidth: Int, viewHeight: Int) -> UInt32 {
        let pw = max(min(viewWidth, 1280), 64)
        let ph = max(min(viewHeight, 720), 64)

        lock.lock()
        defer { lock.unlock() }

        if pickIdTex == nil || pickW != pw || pickH != ph {
            let cDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Uint, width: pw, height: ph, mipmapped: false)
            cDesc.usage = [.renderTarget]
            cDesc.storageMode = .shared
            let dDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: pw, height: ph, mipmapped: false)
            dDesc.usage = [.renderTarget]
            dDesc.storageMode = .private
            pickIdTex = device.makeTexture(descriptor: cDesc)
            pickDepthTex = device.makeTexture(descriptor: dDesc)
            pickW = pw
            pickH = ph
        }

        guard let idTex = pickIdTex,
              let dTex = pickDepthTex,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let instBuf = instanceBuffer,
              instanceCount > 0 else {
            return 0
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = idTex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = dTex
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1.0

        let aspect = Float(pw) / Float(max(ph, 1))
        var uniforms = makeUniforms(aspect: aspect)

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(pickPSO)
            enc.setDepthStencilState(depthState)
            enc.setCullMode(.none)
            enc.setVertexBuffer(instBuf, offset: 0, index: 1)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<BSKMetalFrameUniforms>.stride, index: 2)
            for i in 0..<instanceCount {
                let meta = instanceMeta[i]
                if meta.pickId == 0 { continue }
                guard let mesh = meshes[meta.meshId] else { continue }
                var offset = UInt32(i)
                enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                enc.setVertexBytes(&offset, length: MemoryLayout<UInt32>.stride, index: 3)
                enc.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: mesh.indexCount,
                    indexType: .uint32,
                    indexBuffer: mesh.indexBuffer,
                    indexBufferOffset: 0,
                    instanceCount: 1
                )
            }
            enc.endEncoding()
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let cx = max(0, min(pw - 1, Int(normX * Float(pw))))
        let cy = max(0, min(ph - 1, Int(normY * Float(ph))))
        let rad = 4
        let x0 = max(0, cx - rad)
        let y0 = max(0, cy - rad)
        let rw = min(pw - x0, rad * 2 + 1)
        let rh = min(ph - y0, rad * 2 + 1)
        var pixels = [UInt32](repeating: 0, count: rw * rh)
        idTex.getBytes(&pixels, bytesPerRow: rw * 4, from: MTLRegionMake2D(x0, y0, rw, rh), mipmapLevel: 0)

        var bestHandle: UInt32 = 0
        var bestHandleDist = Int.max
        var hitActor: UInt32 = 0
        for py in 0..<rh {
            for px in 0..<rw {
                let pid = pixels[py * rw + px]
                if pid >= 100 {
                    let dx = (x0 + px) - cx
                    let dy = (y0 + py) - cy
                    let d2 = dx * dx + dy * dy
                    if d2 < bestHandleDist {
                        bestHandleDist = d2
                        bestHandle = pid
                    }
                } else if pid > 0 && hitActor == 0 {
                    hitActor = pid
                }
            }
        }
        return bestHandle != 0 ? bestHandle : hitActor
    }

    private func ensureOffscreen(width: Int, height: Int) -> Bool {
        if offW == width && offH == height && offMSAATex != nil && offResolveTex != nil && offDepthTex != nil {
            return true
        }
        let msaaDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        msaaDesc.textureType = .type2DMultisample
        msaaDesc.sampleCount = 4
        msaaDesc.usage = [.renderTarget]
        msaaDesc.storageMode = .private

        let resolveDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        resolveDesc.usage = [.renderTarget, .shaderRead]
        resolveDesc.storageMode = .shared

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDesc.textureType = .type2DMultisample
        depthDesc.sampleCount = 4
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = .private

        guard let m = device.makeTexture(descriptor: msaaDesc),
              let r = device.makeTexture(descriptor: resolveDesc),
              let d = device.makeTexture(descriptor: depthDesc) else {
            return false
        }
        offMSAATex = m
        offResolveTex = r
        offDepthTex = d
        offW = width
        offH = height
        return true
    }

    public func renderOffscreen(width: Int, height: Int) -> (ok: Bool, cpuMs: Double, gpuMs: Double, drawCalls: UInt32, trisDrawn: UInt32) {
        let t0 = CACurrentMediaTime()
        lock.lock()
        guard ensureOffscreen(width: width, height: height),
              let msaaTex = offMSAATex,
              let resolveTex = offResolveTex,
              let depthTex = offDepthTex,
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            lock.unlock()
            return (false, 0, 0, 0, 0)
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaaTex
        pass.colorAttachments[0].resolveTexture = resolveTex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.058, green: 0.074, blue: 0.106, alpha: 1.0)
        pass.depthAttachment.texture = depthTex
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1.0

        var stats: (drawCalls: UInt32, trisDrawn: UInt32) = (0, 0)
        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass) {
            stats = encodeScene(encoder: enc, width: width, height: height)
            enc.endEncoding()
        }
        lock.unlock()

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        let t1 = CACurrentMediaTime()

        let cpuMs = (t1 - t0) * 1000.0
        let gpuSec = cmdBuf.gpuEndTime - cmdBuf.gpuStartTime
        let gpuMs = gpuSec > 0 ? gpuSec * 1000.0 : cpuMs
        return (true, cpuMs, gpuMs, stats.drawCalls, stats.trisDrawn)
    }

    public func saveSnapshotPNG(to path: String, width: Int, height: Int) -> Bool {
        let res = renderOffscreen(width: width, height: height)
        guard res.ok, let resolveTex = offResolveTex else { return false }

        let bytesPerRow = width * 4
        var raw = Data(count: bytesPerRow * height)
        raw.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            resolveTex.getBytes(base, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }

        guard let provider = CGDataProvider(data: raw as CFData) else { return false }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else {
            return false
        }

        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Multi-Viewport Registry

@MainActor
public final class BSKMetalRegistry {
    public static let shared = BSKMetalRegistry()
    private var renderers: [String: BSKMetalRenderer] = [:]
    private let sharedDevice: MTLDevice? = MTLCreateSystemDefaultDevice()

    private init() {}

    public var deviceName: String {
        sharedDevice?.name ?? "Unavailable"
    }

    public func normalizedId(_ raw: String) -> String {
        raw.isEmpty ? "main" : raw
    }

    public func ensureRenderer(id: String) -> BSKMetalRenderer? {
        let key = normalizedId(id)
        if let existing = renderers[key] { return existing }
        guard let dev = sharedDevice, let created = BSKMetalRenderer(device: dev) else { return nil }
        renderers[key] = created
        return created
    }

    public func renderer(id: String) -> BSKMetalRenderer? {
        renderers[normalizedId(id)]
    }
}

// MARK: - Interactive MTKView Embedded in BSKWindow

@MainActor
final class BSKMetalMTKView: MTKView {
    weak var bskRenderer: BSKMetalRenderer?
    var actionPrefix: String = "viewport"
    var onEmit: ((String, String, Int64) -> Void)?

    private var lastPoint: NSPoint = .zero
    private var draggingPickId: UInt32 = 0
    private var draggingPan: Bool = false
    private var lastDragMods: UInt32 = 0
    private var lastDragEmitTime: CFTimeInterval = 0
    private var pendingOrbit = SIMD2<Float>(0, 0)
    private var pendingPan = SIMD2<Float>(0, 0)
    private var lastReportedSize: (Int, Int) = (0, 0)

    override var acceptsFirstResponder: Bool { true }

    private func normalized(_ event: NSEvent) -> (nx: Float, ny: Float, w: Float, h: Float) {
        let p = convert(event.locationInWindow, from: nil)
        let w = max(Float(bounds.width), 1.0)
        let h = max(Float(bounds.height), 1.0)
        let nx = Float(p.x) / w
        let ny = 1.0 - (Float(p.y) / h)
        return (nx, ny, w, h)
    }

    private func modBits(_ event: NSEvent) -> UInt32 {
        var m: UInt32 = 0
        if event.modifierFlags.contains(.shift) { m |= 1 }
        if event.modifierFlags.contains(.option) { m |= 2 }
        if event.modifierFlags.contains(.command) { m |= 4 }
        return m
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let iw = max(1, Int(newSize.width.rounded()))
        let ih = max(1, Int(newSize.height.rounded()))
        if iw != lastReportedSize.0 || ih != lastReportedSize.1 {
            lastReportedSize = (iw, ih)
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindResize, f0: Float(iw), f1: Float(ih)))
            onEmit?("\(actionPrefix):resize", "\(iw),\(ih)", 0)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        lastPoint = convert(event.locationInWindow, from: nil)
        let c = normalized(event)
        let mods = modBits(event)
        let alt = (mods & 2) != 0 ? 1 : 0
        lastDragMods = mods

        if (mods & 1) != 0 {
            draggingPan = true
            draggingPickId = 0
            pendingPan = .zero
            pendingOrbit = .zero
            lastDragEmitTime = CACurrentMediaTime()
            return
        }

        let scale = Float(window?.backingScaleFactor ?? 2.0)
        let pid = bskRenderer?.pickAt(
            normX: c.nx,
            normY: c.ny,
            viewWidth: Int(c.w * scale),
            viewHeight: Int(c.h * scale)
        ) ?? 0

        bskRenderer?.pushFlatEvent(BSKMetalInputEvent(
            kind: BSKMetalInputEvent.kindPickDown,
            pickId: pid,
            modifiers: mods,
            f0: c.nx, f1: c.ny, f2: c.w, f3: c.h
        ))
        onEmit?("\(actionPrefix):pick_down", String(format: "%.4f,%.4f,%.0f,%.0f,%d", c.nx, c.ny, c.w, c.h, alt), Int64(pid))

        draggingPickId = pid >= 100 ? pid : 0
        draggingPan = false
        pendingOrbit = .zero
        pendingPan = .zero
        lastDragEmitTime = CACurrentMediaTime()
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = convert(event.locationInWindow, from: nil)
        let dx = Float(cur.x - lastPoint.x)
        let dy = Float(cur.y - lastPoint.y)
        lastPoint = cur
        let mods = modBits(event)
        let alt = (mods & 2) != 0 ? 1 : 0
        lastDragMods = mods
        let now = CACurrentMediaTime()

        if draggingPickId >= 100 {
            let c = normalized(event)
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(
                kind: BSKMetalInputEvent.kindPickDrag,
                pickId: draggingPickId,
                modifiers: mods,
                f0: c.nx, f1: c.ny, f2: c.w, f3: c.h
            ))
            if now - lastDragEmitTime >= 0.012 {
                lastDragEmitTime = now
                onEmit?("\(actionPrefix):pick_drag", String(format: "%.4f,%.4f,%.0f,%.0f,%d", c.nx, c.ny, c.w, c.h, alt), Int64(draggingPickId))
            }
        } else if draggingPan || (mods & 1) != 0 {
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPan, modifiers: mods, f0: dx, f1: dy))
            pendingPan += SIMD2<Float>(dx, dy)
            if now - lastDragEmitTime >= 0.012 {
                lastDragEmitTime = now
                let out = pendingPan
                pendingPan = .zero
                onEmit?("\(actionPrefix):pan", String(format: "%.2f,%.2f", out.x, out.y), Int64(mods))
            }
        } else {
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindOrbit, modifiers: mods, f0: dx, f1: dy))
            pendingOrbit += SIMD2<Float>(dx, dy)
            if now - lastDragEmitTime >= 0.012 {
                lastDragEmitTime = now
                let out = pendingOrbit
                pendingOrbit = .zero
                onEmit?("\(actionPrefix):orbit", String(format: "%.2f,%.2f", out.x, out.y), Int64(mods))
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let mods = modBits(event) | lastDragMods
        if draggingPickId >= 100 {
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPickUp, pickId: draggingPickId))
            onEmit?("\(actionPrefix):pick_up", "", Int64(draggingPickId))
        } else if simd_length_squared(pendingOrbit) > 0.001 {
            let out = pendingOrbit
            pendingOrbit = .zero
            onEmit?("\(actionPrefix):orbit", String(format: "%.2f,%.2f", out.x, out.y), Int64(mods))
        } else if simd_length_squared(pendingPan) > 0.001 {
            let out = pendingPan
            pendingPan = .zero
            onEmit?("\(actionPrefix):pan", String(format: "%.2f,%.2f", out.x, out.y), Int64(mods))
        }
        draggingPickId = 0
        draggingPan = false
        lastDragMods = 0
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        lastPoint = convert(event.locationInWindow, from: nil)
        lastDragMods = modBits(event)
        pendingPan = .zero
        lastDragEmitTime = CACurrentMediaTime()
    }

    override func rightMouseDragged(with event: NSEvent) {
        let cur = convert(event.locationInWindow, from: nil)
        let dx = Float(cur.x - lastPoint.x)
        let dy = Float(cur.y - lastPoint.y)
        lastPoint = cur
        let mods = modBits(event)
        lastDragMods = mods
        bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPan, modifiers: mods, f0: dx, f1: dy))
        pendingPan += SIMD2<Float>(dx, dy)
        let now = CACurrentMediaTime()
        if now - lastDragEmitTime >= 0.012 {
            lastDragEmitTime = now
            let out = pendingPan
            pendingPan = .zero
            onEmit?("\(actionPrefix):pan", String(format: "%.2f,%.2f", out.x, out.y), Int64(mods))
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if simd_length_squared(pendingPan) > 0.001 {
            let out = pendingPan
            pendingPan = .zero
            onEmit?("\(actionPrefix):pan", String(format: "%.2f,%.2f", out.x, out.y), Int64(modBits(event) | lastDragMods))
        }
        lastDragMods = 0
    }

    override func otherMouseDown(with event: NSEvent) {
        rightMouseDown(with: event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        rightMouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        rightMouseUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let mods = modBits(event)
        let dy = Float(event.scrollingDeltaY)
        let dx = Float(event.scrollingDeltaX)
        // On macOS, Shift + vertical mouse wheel automatically rotates scrollingDeltaY into scrollingDeltaX.
        let delta = ((mods & 1) != 0 && abs(dy) < 0.01) ? dx : dy
        if abs(delta) > 0.01 {
            let scaled = event.hasPreciseScrollingDeltas ? delta * 0.06 : delta * 0.65
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindZoom, modifiers: mods, f0: scaled))
            onEmit?("\(actionPrefix):zoom", String(format: "%.3f", scaled), Int64(mods))
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "0":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPreset, pickId: 0))
            onEmit?("\(actionPrefix):preset", "reset", 0)
        case "1":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPreset, pickId: 1))
            onEmit?("\(actionPrefix):preset", "front", 1)
        case "2":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPreset, pickId: 2))
            onEmit?("\(actionPrefix):preset", "side", 2)
        case "3":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPreset, pickId: 3))
            onEmit?("\(actionPrefix):preset", "top", 3)
        case "w":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindWireframe))
            onEmit?("\(actionPrefix):wireframe", "", 0)
        case " ":
            bskRenderer?.pushFlatEvent(BSKMetalInputEvent(kind: BSKMetalInputEvent.kindPlayToggle))
            onEmit?("\(actionPrefix):play_toggle", "", 0)
        default:
            super.keyDown(with: event)
        }
    }
}

struct BSKMetalViewportView: NSViewRepresentable {
    let viewportId: String
    let action: String
    let store: BSKStore<BSKWindow>

    func makeNSView(context: Context) -> BSKMetalMTKView {
        let renderer = BSKMetalRegistry.shared.ensureRenderer(id: viewportId)
        let view = BSKMetalMTKView(frame: .zero, device: renderer?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 4
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.delegate = renderer
        view.bskRenderer = renderer
        view.actionPrefix = action.isEmpty ? (viewportId.isEmpty ? "viewport" : viewportId) : action
        view.onEmit = { [weak store] act, val, num in
            store?.send(act, value: val, number: num)
        }
        return view
    }

    func updateNSView(_ nsView: BSKMetalMTKView, context: Context) {
        let nextPrefix = action.isEmpty ? (viewportId.isEmpty ? "viewport" : viewportId) : action
        if nsView.actionPrefix != nextPrefix {
            nsView.actionPrefix = nextPrefix
        }
    }
}

// MARK: - Flat C-ABI (@_cdecl("bsk_metal_*")) Exports — Zero JSON Per Frame

private func decodeMetalId(_ ptr: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let ptr, len > 0 else { return "main" }
    return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
}

@_cdecl("bsk_metal_init")
public func bsk_metal_init(_ idPtr: UnsafePointer<UInt8>?, _ idLen: Int) -> UInt8 {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        return MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id) != nil ? 1 : 0
        }
    }
}

@_cdecl("bsk_metal_device_name")
public func bsk_metal_device_name(_ buf: UnsafeMutablePointer<UInt8>?, _ cap: Int) -> UInt64 {
    autoreleasepool {
        let name: String = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.deviceName
        }
        let bytes = Array(name.utf8)
        let n = min(bytes.count, max(cap, 0))
        if let buf, n > 0 {
            bytes.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    buf.update(from: base, count: n)
                }
            }
        }
        return UInt64(n)
    }
}

@_cdecl("bsk_metal_upload_mesh")
public func bsk_metal_upload_mesh(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ vertsPtr: UnsafePointer<Float>?,
    _ vertsCount: Int,
    _ idxPtr: UnsafePointer<UInt32>?,
    _ idxCount: Int
) -> UInt32 {
    autoreleasepool {
        guard let vertsPtr, let idxPtr else { return 0 }
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        return renderer?.uploadMesh(
            vertsPtr: vertsPtr,
            floatCount: vertsCount,
            indicesPtr: idxPtr,
            indexCount: idxCount
        ) ?? 0
    }
}

@_cdecl("bsk_metal_clear_meshes")
public func bsk_metal_clear_meshes(_ idPtr: UnsafePointer<UInt8>?, _ idLen: Int) {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.renderer(id: id)
        }
        renderer?.clearMeshes()
    }
}

@_cdecl("bsk_metal_set_camera")
public func bsk_metal_set_camera(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ camPtr: UnsafeRawPointer?,
    _ wireframe: UInt8,
    _ timeSec: Float,
    _ selectedPickId: UInt32
) {
    autoreleasepool {
        guard let camPtr else { return }
        let id = decodeMetalId(idPtr, idLen)
        let cam = BSKMetalCamera.read(from: camPtr)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        renderer?.setCamera(
            cam,
            wireframe: wireframe != 0,
            timeSec: timeSec,
            selectedPickId: selectedPickId
        )
    }
}

@_cdecl("bsk_metal_submit_instances")
public func bsk_metal_submit_instances(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ instPtr: UnsafeRawPointer?,
    _ instCount: Int
) {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        renderer?.submitInstances(ptr: instPtr, count: instCount)
    }
}

@_cdecl("bsk_metal_submit_lines")
public func bsk_metal_submit_lines(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ solidPtr: UnsafeRawPointer?,
    _ solidCount: Int,
    _ dashedPtr: UnsafeRawPointer?,
    _ dashedCount: Int
) {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        renderer?.submitLines(
            solidPtr: solidPtr,
            solidCount: solidCount,
            dashedPtr: dashedPtr,
            dashedCount: dashedCount
        )
    }
}

@_cdecl("bsk_metal_render_offscreen")
public func bsk_metal_render_offscreen(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ width: UInt32,
    _ height: UInt32,
    _ outStats: UnsafeMutableRawPointer?
) -> UInt8 {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        guard let res = renderer?.renderOffscreen(width: Int(width), height: Int(height)), res.ok else { return 0 }
        if let outStats {
            outStats.storeBytes(of: res.cpuMs, toByteOffset: 0, as: Double.self)
            outStats.storeBytes(of: res.gpuMs, toByteOffset: 8, as: Double.self)
            outStats.storeBytes(of: res.drawCalls, toByteOffset: 16, as: UInt32.self)
            outStats.storeBytes(of: res.trisDrawn, toByteOffset: 20, as: UInt32.self)
        }
        return 1
    }
}

@_cdecl("bsk_metal_render_snapshot")
public func bsk_metal_render_snapshot(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ pathPtr: UnsafePointer<UInt8>?,
    _ pathLen: Int,
    _ width: UInt32,
    _ height: UInt32
) -> UInt8 {
    autoreleasepool {
        guard let pathPtr, pathLen > 0 else { return 0 }
        let id = decodeMetalId(idPtr, idLen)
        let path = String(decoding: UnsafeBufferPointer(start: pathPtr, count: pathLen), as: UTF8.self)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.ensureRenderer(id: id)
        }
        return (renderer?.saveSnapshotPNG(to: path, width: Int(width), height: Int(height)) ?? false) ? 1 : 0
    }
}

@_cdecl("bsk_metal_poll_event")
public func bsk_metal_poll_event(
    _ idPtr: UnsafePointer<UInt8>?,
    _ idLen: Int,
    _ outEv: UnsafeMutableRawPointer?
) -> UInt8 {
    autoreleasepool {
        let id = decodeMetalId(idPtr, idLen)
        let renderer: BSKMetalRenderer? = MainActor.assumeIsolated {
            BSKMetalRegistry.shared.renderer(id: id)
        }
        guard let ev = renderer?.popFlatEvent() else { return 0 }
        if let outEv {
            ev.write(to: outEv)
        }
        return 1
    }
}
