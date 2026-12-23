//
//  Items.swift
//  꽃다발 벤치 맞은편의 빈 벤치, 분수 수반의 물 표면을 만들어요.
//

import SwiftUI
import RealityKit

// MARK: - 빈 벤치 (꽃다발 벤치와 같은 하얀 철제 벤치. 분수 둘레 벽돌길에서 분수를 바라봐요)

@MainActor
enum EmptyBench {
    /// 블렌더 좌표 (x, y, z-up) → 앱 좌표 (x, y-up, -y)
    static func b(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(x, z, -y) }

    static func make() -> Entity {
        let root = Entity()
        root.name = "EmptyBench"
        var iron = PhysicallyBasedMaterial()
        iron.baseColor = .init(tint: UIColor(red: 0.93, green: 0.92, blue: 0.88, alpha: 1))
        iron.roughness = .init(scale: 0.35)
        iron.metallic = .init(scale: 0.35)
        iron.faceCulling = .none
        func tube(_ pts: [SIMD3<Float>], _ r: Float) {
            root.addChild(ModelEntity(mesh: MeshKit.tube(pts, radius: r, sides: Perf.lite ? 6 : 10), materials: [iron]))
        }
        // 앉는 판 6줄
        let slat = MeshResource.generateBox(width: 1.30, height: 0.024, depth: 0.06, cornerRadius: 0.006)
        for k in 0..<6 {
            let e = ModelEntity(mesh: slat, materials: [iron])
            e.position = b(0, -0.2 + Float(k) * 0.08, 0.45)
            root.addChild(e)
        }
        // 다리와 팔걸이
        for x: Float in [-0.6, 0.6] {
            for y: Float in [-0.22, 0.2] {
                tube([b(x, y, 0), b(x * 1.02, y * 1.05, 0.45)], 0.018)
            }
            tube([b(x, -0.22, 0.45), b(x, -0.25, 0.65), b(x, 0.05, 0.68), b(x, 0.24, 0.62)], 0.016)
        }
        // 등받이 틀
        tube([b(-0.65, 0.26, 0.45), b(-0.66, 0.30, 0.95), b(-0.3, 0.30, 1.02), b(0, 0.30, 1.08),
              b(0.3, 0.30, 1.02), b(0.66, 0.30, 0.95), b(0.65, 0.26, 0.45)], 0.018)
        // 등받이 소용돌이 장식 (큰 고리 5개 + 작은 고리 5개)
        func loop(_ cx: Float, _ cz: Float, _ R: Float, _ r: Float) {
            let pts = (0...40).map { k -> SIMD3<Float> in
                let a = Float(k) / 40 * 2 * .pi
                return b(cx + cos(a) * R, 0.30, cz + sin(a) * R)
            }
            tube(pts, r)
        }
        for k in 0..<5 {
            let x = -0.48 + Float(k) * 0.24
            loop(x, 0.78, 0.1, 0.012)
            loop(x, 0.56, 0.06, 0.010)
        }
        return root
    }
}

// MARK: - 분수 수반의 물 표면 (돌 바닥 위로 살짝 비치는 물)

@MainActor
enum PoolWater {
    static var surfaces: [(entity: ModelEntity, material: PhysicallyBasedMaterial)] = []

    /// 물 표면: 잔물결 노멀맵이 천천히 흘러 불빛 반사가 일렁여요
    static func make(radius: Float = 1.335, y: Float = StudioLilySettings.fountainPoolY - 0.002,
                     name: String = "PoolWaterSurface", ripples: Float = 5) async -> ModelEntity {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.55, green: 0.70, blue: 0.70, alpha: 1))
        m.roughness = .init(scale: 0.04)
        m.metallic = .init(scale: 0.1)
        m.blending = .transparent(opacity: 0.45)
        m.faceCulling = .none
        if let image = Images.rippleNormal(size: 256),
           let texture = try? await TextureResource(image: image, options: .init(semantic: .normal)) {
            m.normal = .init(texture: .init(texture))
            m.textureCoordinateTransform.scale = [ripples, ripples]
        }
        let mesh = disc(radius: radius) ?? .generateCylinder(height: 0.004, radius: radius)
        let e = ModelEntity(mesh: mesh, materials: [m])
        e.name = name
        e.position = [0, y, 0]
        surfaces.append((e, m))
        return e
    }

    /// 위를 향한 원판 (노멀맵이 보이도록 UV와 접선을 넣어요)
    static func disc(radius r: Float, segments: Int = 96) -> MeshResource? {
        var pos: [SIMD3<Float>] = [[0, 0, 0]], uv: [SIMD2<Float>] = [[0.5, 0.5]], idx: [UInt32] = []
        for i in 0...segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            pos.append([cos(a) * r, 0, sin(a) * r])
            uv.append([0.5 + 0.5 * cos(a), 0.5 - 0.5 * sin(a)])
        }
        for i in 0..<segments { idx += [0, UInt32(i + 2), UInt32(i + 1)] }
        var d = MeshDescriptor(name: "WaterDisc")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(Array(repeating: [0, 1, 0], count: pos.count))
        d.tangents = MeshBuffers.Tangents(Array(repeating: [1, 0, 0], count: pos.count))
        d.bitangents = MeshBuffers.Tangents(Array(repeating: [0, 0, -1], count: pos.count))
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 매 프레임: 잔물결 무늬를 천천히 흘려요
    /// 잔물결은 아주 느리게 흘러서 초당 6번만 바꿔도 같아 보여요 (매 프레임 재질 교체는 렌더러를 멈칫하게 해요)
    static var lastUpdate: Float = -1
    static func update(time: Float) {
        guard time - lastUpdate >= 1.0 / 6 else { return }
        lastUpdate = time
        for s in surfaces {
            var m = s.material
            m.textureCoordinateTransform.offset = [time * 0.017, time * 0.011]
            s.entity.model?.materials = [m]
        }
    }
}
