//
//  AssetSwap.swift
//  맵의 오브젝트를 Tripo로 만든 사실적인 에셋으로 바꿔 끼워요.
//  Blender/convert_tripo.py 가 Tripo_<이름>.usdz 와 AssetSwap.json(숨길 이름, 놓을 자리)을 만들어요.
//

import RealityKit
import Foundation
import UIKit

@MainActor
enum AssetSwap {
    struct Spec: Decodable {
        struct Place: Decodable {
            let asset: String
            let position: [Float]
            let yaw: Float
            let height: Float?
        }
        let hidePrefix: [String]
        let hideExact: [String]
        let place: [Place]
    }

    /// 바꿔 끼운 에셋 묶음 (정원 아래)
    static weak var root: Entity?
    static var templates: [String: (entity: Entity, height: Float)] = [:]

    static func apply(garden: Entity) async {
        guard let url = Bundle.main.url(forResource: "AssetSwap", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let spec = try? JSONDecoder().decode(Spec.self, from: data) else { return }

        // 1) 원래 오브젝트 숨기기 (온실과 크리스마스 세트 안에서만)
        var removed = 0
        func sweep(_ e: Entity) {
            for child in Array(e.children) {
                let n = child.name
                if spec.hideExact.contains(n) || spec.hidePrefix.contains(where: { n.hasPrefix($0) }) {
                    child.removeFromParent()
                    removed += 1
                } else {
                    sweep(child)
                }
            }
        }
        for child in garden.children where child.name != "FlowerPivot" && !child.name.hasPrefix("Decor_") {
            sweep(child)
        }

        // 2) Tripo 에셋 놓기
        let holder = Entity()
        holder.name = "TripoAssets"
        garden.addChild(holder)
        root = holder
        var placed = 0
        var farTrees = 0
        for p in spec.place {
            // 가벼운 설정(구형 기기): 온실 밖 눈 덮인 나무는 하나 걸러 하나만 놓아요 (삼각형 수 절약)
            if Perf.lite, p.asset == "Tripo_SnowyCypress" {
                farTrees += 1
                if farTrees % 2 == 0 { continue }
            }
            guard let t = await template(p.asset) else { continue }
            let e = t.entity.clone(recursive: true)
            e.position = SIMD3(p.position[0], p.position[1], p.position[2])
            e.orientation = simd_quatf(angle: p.yaw, axis: [0, 1, 0])
            if let h = p.height, t.height > 0 { e.scale = SIMD3(repeating: h / t.height) }
            // Tripo 돔은 유리까지 불투명한 텍스처라, 안에서 밤하늘과 눈이 비쳐 보이도록 반투명하게
            // 돔·벽·입구 통로는 화이트톤으로 (따뜻한 조명에 물들어 갈색으로 보이지 않게, 은은하게 스스로 밝은 흰색)
            switch p.asset {
            case "Tripo_Dome": whiten(e, opacity: 0.62)        // 흰 천장, 밤하늘이 은은하게 비쳐요
            case "Tripo_Vestibule": whiten(e, opacity: 0.45)   // 시작 위치를 가리지 않게 조금 더 투명하게
            case "Tripo_WallPanel": whiten(e, opacity: 1)      // 흰 철골 (유리 부분은 원래 비어 있어요)
            default: break
            }
            // 따뜻한 조명 아래서 잎이 누렇게(시들어) 보이지 않도록 초록을 살려요
            // (크리스마스 트리는 원래의 밝은 초록 잎 그대로 써요)
            if ["Tripo_Topiary", "Tripo_SnowyCypress", "Tripo_Cypress"].contains(p.asset) {
                freshen(e, tint: [0.62, 1.08, 0.6])
            }
            holder.addChild(e)
            placed += 1
        }
        // 돔·입구 통로 지붕의 눈: 컨셉 렌더처럼 돔 위쪽에 눈이 소복이 쌓여, 안에서 올려다보면 흰 천장처럼 보여요
        // (전에는 아래에서 빛을 받지 못한 눈의 안쪽 면이 갈색으로 보여서 뺐어요 → StructureMaterials 가 흰 눈으로 칠해요)
        if !ChristmasSettings.snowOnDome {
            let caps = ["X_SnowDome", "X_SnowVestRoof"]
            func dropCaps(_ e: Entity) {
                for c in Array(e.children) {
                    if caps.contains(where: { c.name.hasPrefix($0) }) { c.removeFromParent(); removed += 1 } else { dropCaps(c) }
                }
            }
            dropCaps(garden)
        }
        print("AssetSwap: removed \(removed), placed \(placed) Tripo assets")
    }

    static func template(_ name: String) async -> (entity: Entity, height: Float)? {
        if let t = templates[name] { return t }
        guard let e = try? await Entity(named: Perf.asset(name), in: .main) else { return nil }
        e.name = name
        let h = e.visualBounds(relativeTo: e).extents.y
        templates[name] = (e, h)
        return (e, h)
    }

    static func whiten(_ e: Entity, opacity: Float) {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.97, green: 0.96, blue: 0.94, alpha: 1))
        m.roughness = .init(scale: 0.32)
        m.metallic = .init(scale: 0)
        m.clearcoat = .init(scale: 0.5); m.clearcoatRoughness = .init(scale: 0.1)
        m.emissiveColor = .init(color: UIColor(red: 1, green: 0.98, blue: 0.95, alpha: 1))
        m.emissiveIntensity = 0.35                           // 밤에도 흰 구조물이 화사하게 보이도록
        if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        for me in StudioLilyScene.modelEntities(in: e) {
            guard var model = me.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { _ in m }
            me.components.set(model)
        }
    }

    static func freshen(_ e: Entity, tint: SIMD3<Float>) {
        for m in StudioLilyScene.modelEntities(in: e) {
            guard var model = m.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { mat in
                guard var p = mat as? PhysicallyBasedMaterial else { return mat }
                p.baseColor.tint = UIColor(red: CGFloat(tint.x), green: CGFloat(min(1, tint.y)), blue: CGFloat(tint.z), alpha: 1)
                // 은박지처럼 번들거리지 않게: Tripo 텍스처의 금속 값(평균 0.03~0.13, 군데군데 더 높음)을 빼고
                // 거칠기를 올려서, 구겨진 잎 면마다 따뜻한 조명이 거울처럼 반사되지 않고 은은한 윤기만 남겨요
                p.metallic = .init(scale: 0)
                p.roughness = .init(scale: 0.74)
                p.specular = .init(scale: 0.4)
                p.clearcoat = .init(scale: 0)
                return p
            }
            m.components.set(model)
        }
    }

    static func has(_ name: String) -> Bool {
        Bundle.main.url(forResource: name, withExtension: "usdz") != nil
    }
}

// MARK: - Tripo 트리 표면을 따라 다는 전구

@MainActor
enum TreeLights {
    /// 메시의 꼭짓점 중 바깥쪽(가지·잎 끝)만 골라 전구 자리로 써요
    ///  from: 아래에서 몇 % 높이부터 (줄기 밑동은 빼요), outer: 그 높이에서 가장 바깥 반지름의 몇 % 보다 바깥만
    static func surfacePoints(of root: Entity, in garden: Entity, count: Int, seed: UInt64,
                              from low: Float, outer: Float) -> [SIMD3<Float>] {
        var pts: [SIMD3<Float>] = []
        func gather(_ e: Entity) {
            if let model = e.components[ModelComponent.self] {
                let m = e.transformMatrix(relativeTo: garden)
                for inst in model.mesh.contents.models {
                    for part in inst.parts {
                        for p in part.positions.elements {
                            let w = m * SIMD4(p, 1)
                            pts.append(SIMD3(w.x, w.y, w.z))
                        }
                    }
                }
            }
            e.children.forEach(gather)
        }
        gather(root)
        let center = root.position(relativeTo: garden)
        pts = pts.filter { $0.y > center.y + 0.02 }          // 화단 흙 아래로 내려간 가지는 빼요
        guard pts.count > 100 else { return [] }
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 1
        // 높이 구간마다 가장 바깥쪽 반지름을 알아 둬요
        let bins = 24
        var maxR = [Float](repeating: 0, count: bins)
        func bin(_ y: Float) -> Int { min(bins - 1, max(0, Int((y - minY) / (maxY - minY) * Float(bins)))) }
        for p in pts {
            let r = simd_length(SIMD2(p.x - center.x, p.z - center.z))
            maxR[bin(p.y)] = max(maxR[bin(p.y)], r)
        }
        var rng = SeededRandom(seed: seed)
        var chosen: [SIMD3<Float>] = []
        var tries = 0
        while chosen.count < count && tries < count * 40 {
            tries += 1
            let p = pts[Int(rng.next() * Float(pts.count - 1))]
            if p.y < minY + (maxY - minY) * low { continue }
            let r = simd_length(SIMD2(p.x - center.x, p.z - center.z))
            if r < maxR[bin(p.y)] * outer { continue }
            chosen.append(p)
        }
        return chosen
    }

    /// 트리: 바깥 가지 끝마다 따뜻한 백색 전구 (컨셉 렌더처럼 트리 전체가 반짝여요)
    static func build(on tree: Entity, in garden: Entity, count: Int = 4000) -> ModelEntity? {
        bulbs(surfacePoints(of: tree, in: garden, count: count, seed: 3, from: 0.06, outer: 0.78),
              name: "TripoTreeBulbs", group: .tree, in: garden)
    }

    /// 토피어리: 둥근 수관에 감은 전구 (컨셉 렌더의 조명 두른 나무)
    static func buildTopiaries(_ list: [Entity], in garden: Entity) -> ModelEntity? {
        var all: [SIMD3<Float>] = []
        for (i, t) in list.enumerated() {
            all += surfacePoints(of: t, in: garden, count: 330, seed: UInt64(40 + i), from: 0.45, outer: 0.8)
        }
        return bulbs(all, name: "TopiaryBulbs", group: .strings, in: garden)
    }

    /// 전구 알 + 둘레로 동그랗게 번지는 빛 (돔 전구와 같은 따뜻한 백색). 알은 ChristmasLights 가 밝기에 맞춰 칠해요
    static func bulbs(_ centers: [SIMD3<Float>], name: String, group: LightGroup, in garden: Entity) -> ModelEntity? {
        guard centers.count > 10, let core = DomeLights.bulbMesh(centers, size: 0.011, name: name) else { return nil }
        let e = ModelEntity(mesh: core, materials: [UnlitMaterial(color: .white)])
        e.name = name
        garden.addChild(e)
        if let mesh = DomeLights.glowMesh(centers, size: group == .tree ? 0.06 : 0.05, name: name + "Glow") {
            let opacity: Float = 0.45
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: opacity)])
            g.name = name + "Glow"
            garden.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: group, opacity: opacity))
        }
        return e
    }
}

// MARK: - 돔 철골 전구 줄 (갈빗대와 링을 따라 이어지고, 꼭대기 랜턴에서 아래로 늘어져요)

@MainActor
enum DomeLights {
    /// 전구 알: 따뜻한 흰빛 (주황빛보다 하얗게: 흰 철골과 어울리게)
    static let color = SIMD3<Float>(1.0, 0.90, 0.72)
    /// 전구 주위로 번지는 빛: 백열 전구다운 호박색
    static let glowColor = SIMD3<Float>(1.0, 0.76, 0.46)

    private struct Spec: Decodable { let bulbs: [[Float]] }

    /// Blender/dome_lights.py 가 돔의 갈빗대·링을 따라 계산한 전구 위치(DomeLights.json)로 만들어요
    static func build(in garden: Entity) -> ModelEntity? {
        guard let url = Bundle.main.url(forResource: "DomeLights", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let spec = try? JSONDecoder().decode(Spec.self, from: data),
              !spec.bulbs.isEmpty else { return nil }
        let centers = spec.bulbs.compactMap { $0.count == 3 ? SIMD3<Float>($0[0], $0[1], $0[2]) : nil }
        guard let core = bulbMesh(centers, size: 0.02, name: "DomeLights") else { return nil }
        let bulbs = ModelEntity(mesh: core, materials: [UnlitMaterial(color: .white)])
        bulbs.name = "DomeStringBulbs"
        garden.addChild(bulbs)
        // 밤에 전구를 보면 알 주위로 빛이 동그랗게 번져 보여요: 가운데가 진하고 가장자리로 부드럽게 사라지는 빛 무리
        if let mesh = glowMesh(centers, size: 0.065, name: "DomeGlow") {
            let opacity: Float = 0.5
            let glow = ModelEntity(mesh: mesh, materials: [glowMaterial(opacity: opacity)])
            glow.name = "DomeStringGlow"
            garden.addChild(glow)
            ChristmasLights.glows.append(.init(entity: glow, group: .strings, opacity: opacity))
        }
        return bulbs
    }

    /// 깊이를 쓰지 않는 투명한 발광 재질: 빛 무리끼리 겹쳐도 서로 가리지 않고 부드럽게 더해져요
    ///  투명도는 동그란 그라데이션(glowDot)이라 가까이서 봐도 모서리 없이 둥글게 번져요
    static func glowMaterial(opacity: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .black)
        m.metallic = .init(scale: 0)
        m.roughness = .init(scale: 1)
        m.specular = .init(scale: 0)
        m.emissiveColor = .init(color: UIColor(red: CGFloat(glowColor.x), green: CGFloat(glowColor.y),
                                               blue: CGFloat(glowColor.z), alpha: 1))
        m.emissiveIntensity = 1.2
        let k = max(0, min(1, opacity))
        if let dot = glowDot {
            m.blending = .transparent(opacity: .init(scale: k, texture: .init(dot)))
        } else {
            m.blending = .transparent(opacity: .init(floatLiteral: k * 0.4))
        }
        m.faceCulling = .none
        m.writesDepth = false
        return m
    }

    /// 빛 무리 한 점의 밝기 분포: 가운데 진한 심 + 넓게 옅은 번짐, 가장자리에서 0 (한 번만 만들어 같이 써요)
    static let glowDot: TextureResource? = {
        let n = 64
        guard let image = Images.makeImage(width: n, height: n, pixel: { x, y in
            let u = (Float(x) + 0.5) / Float(n) * 2 - 1, v = (Float(y) + 0.5) / Float(n) * 2 - 1
            let r = (u * u + v * v).squareRoot()
            let edge = max(0, min(1, (1 - r) / 0.25))
            let a = (0.85 * exp(-pow(r / 0.2, 2)) + 0.3 * exp(-pow(r / 0.5, 2))) * edge * edge * (3 - 2 * edge)
            return SIMD3(repeating: min(1, a))
        }) else { return nil }
        return try? TextureResource(image: image, withName: "GlowDot", options: .init(semantic: .raw))
    }()

    /// 점마다 서로 직각으로 엇갈린 사각판 세 장 (가로·세로·앞뒤): 어느 쪽에서 봐도 둥근 빛 무리로 보여요
    static func glowMesh(_ centers: [SIMD3<Float>], size s: Float, name: String) -> MeshResource? {
        guard !centers.isEmpty else { return nil }
        let planes: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [([s, 0, 0], [0, s, 0], [0, 0, 1]),
                                                                  ([0, 0, s], [0, s, 0], [1, 0, 0]),
                                                                  ([s, 0, 0], [0, 0, s], [0, 1, 0])]
        let corners: [SIMD2<Float>] = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        pos.reserveCapacity(centers.count * 12)
        for c in centers {
            for (a, b, n) in planes {
                let base = UInt32(pos.count)
                for q in corners {
                    pos.append(c + a * q.x + b * q.y); nrm.append(n); uv.append((q + 1) * 0.5)
                }
                idx += [base, base + 1, base + 2, base, base + 2, base + 3]
            }
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 삼각형 목록(세 점씩)으로 면이 각진 메시를 만들어요 (면마다 법선)
    static func flatMesh(_ tris: [SIMD3<Float>], name: String) -> MeshResource? {
        guard tris.count >= 3 else { return nil }
        var nrm: [SIMD3<Float>] = []
        for t in stride(from: 0, to: tris.count - 2, by: 3) {
            let n = simd_normalize(simd_cross(tris[t + 1] - tris[t], tris[t + 2] - tris[t]))
            nrm += [n, n, n]
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(tris)
        d.normals = MeshBuffers.Normals(nrm)
        d.primitives = .triangles((0..<UInt32(tris.count)).map { $0 })
        return try? MeshResource.generate(from: [d])
    }

    /// 점마다 작은 다면체를 놓아 한 메시로 합쳐요 (수천 개를 그려도 가볍게)
    /// round: 정이십면체 (가까이서 봐도 동그란 빛 무리), 아니면 정팔면체 (작은 전구 알)
    static func bulbMesh(_ centers: [SIMD3<Float>], size s: Float, name: String, round: Bool = false) -> MeshResource? {
        guard !centers.isEmpty else { return nil }
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let corners: [SIMD3<Float>]
        let faces: [[UInt32]]
        if round {
            let t: Float = (1 + Float(5).squareRoot()) / 2
            let raw: [SIMD3<Float>] = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t],
                                       [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]]
            corners = raw.map { simd_normalize($0) * s }
            faces = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2],
                     [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5],
                     [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        } else {
            corners = [[s, 0, 0], [-s, 0, 0], [0, s, 0], [0, -s, 0], [0, 0, s], [0, 0, -s]]
            faces = [[0, 2, 4], [2, 1, 4], [1, 3, 4], [3, 0, 4], [2, 0, 5], [1, 2, 5], [3, 1, 5], [0, 3, 5]]
        }
        positions.reserveCapacity(centers.count * corners.count)
        indices.reserveCapacity(centers.count * faces.count * 3)
        for c in centers {
            let base = UInt32(positions.count)
            positions += corners.map { c + $0 }
            for f in faces { indices += f.map { base + $0 } }
        }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(centers.flatMap { _ in corners.map { simd_normalize($0) } })
        d.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [d])
    }
}

// MARK: - 돔 갈빗대 (원래 구조: 반지름 6.5m, 벽 높이 3.4m, 돔 높이 4.6m, 벽 기둥과 같은 28칸)

@MainActor
enum DomeRibs {
    static let radius: Float = 6.5, wall: Float = 3.4, height: Float = 4.6, count = 28

    /// 갈빗대 k 위의 한 점 (φ: 0 = 벽 위, π/2 = 꼭대기). inset 만큼 돔 안쪽으로 들어와요.
    /// 블렌더 (x, y, z) → 앱 (x, z, -y)
    static func point(_ k: Int, phi: Float, inset: Float = 0) -> SIMD3<Float> {
        let a = Float(k) / Float(count) * 2 * .pi
        // 타원 단면 (반지름 R, 높이 H)의 바깥 법선 방향으로 inset 만큼 안쪽
        let n = simd_normalize(SIMD2<Float>(cos(phi) / radius, sin(phi) / height))
        let r = radius * cos(phi) - inset * n.x
        let y = wall + height * sin(phi) - inset * n.y
        return SIMD3(r * cos(a), y, -r * sin(a))
    }

    static func build(in garden: Entity) {
        let all = StudioLilyScene.modelEntities(in: garden)
        guard all.contains(where: { $0.name.hasPrefix("DomeGlass") }) else { return }   // 원래 유리 돔이 있을 때만
        // 입구 양옆에만 있던 갈빗대 2개는 28칸과 어긋나서 지우고 고르게 다시 그려요
        for e in all where e.name.hasPrefix("Rib") { e.removeFromParent() }
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
        let sides = 8, steps = 40, r: Float = 0.035
        for k in 0..<count {
            let a = Float(k) / Float(count) * 2 * .pi
            let radial = SIMD3<Float>(cos(a), 0, -sin(a))
            // 유리 바로 안쪽에 붙은 철골 (꼭대기 랜턴 아래에서 끝나요)
            let pts = (0...steps).map { point(k, phi: Float($0) / Float(steps) * (.pi / 2) * 0.985, inset: 0.04) }
            for (j, c) in pts.enumerated() {
                let t = simd_normalize(pts[min(j + 1, steps)] - pts[max(j - 1, 0)])
                let side = simd_normalize(simd_cross(t, radial))       // 돔 둘레 방향
                let out = simd_normalize(simd_cross(side, t))
                for s in 0..<sides {
                    let ang = Float(s) / Float(sides) * 2 * .pi
                    let n = side * cos(ang) + out * sin(ang)
                    positions.append(c + n * r); normals.append(n)
                }
            }
            let base = UInt32(k * (steps + 1) * sides)
            for j in 0..<steps {
                for s in 0..<sides {
                    let i0 = base + UInt32(j * sides + s), i1 = base + UInt32(j * sides + (s + 1) % sides)
                    let i2 = i0 + UInt32(sides), i3 = i1 + UInt32(sides)
                    indices += [i0, i2, i1, i1, i2, i3]
                }
            }
        }
        var desc = MeshDescriptor(name: "DomeRibs")
        desc.positions = MeshBuffers.Positions(positions)
        desc.normals = MeshBuffers.Normals(normals)
        desc.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [desc]) else { return }
        let ribs = ModelEntity(mesh: mesh, materials: [SimpleMaterial()])
        ribs.name = "Rib_All"            // "Rib"로 시작해서 아래에서 흰 철골 재질을 입어요
        garden.addChild(ribs)
    }
}

// MARK: - 건물 재질을 사실적으로 (형태는 그대로: 유리 돔, 철골, 벽, 바닥)

@MainActor
enum StructureMaterials {
    /// 유리만 받는 어두운 반사 환경 (Christmas.apply 에서 만들어요)
    static weak var glassLight: Entity?

    static func isGlass(_ n: String) -> Bool {
        ["DomeGlass", "WallGlass", "VestGlass", "VestEndGlass", "GlassPane", "DoorGlass"].contains { n.hasPrefix($0) }
    }

    /// 흰 페인트 칠한 주철: 반광 (갈빗대·기둥·유리창 살·출입문 틀)
    static let iron: PhysicallyBasedMaterial = {
        var iron = PhysicallyBasedMaterial()
        iron.baseColor = .init(tint: UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1))
        iron.metallic = .init(scale: 0); iron.roughness = .init(scale: 0.38)
        iron.clearcoat = .init(scale: 0.4); iron.clearcoatRoughness = .init(scale: 0.25)
        iron.emissiveColor = .init(color: UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1))
        iron.emissiveIntensity = 0.12                  // 전구 수천 개가 흰 철골을 비추는 은은한 밝기
        iron.faceCulling = .none
        return iron
    }()

    /// StudioLilyScene.lit 다음에 불러요: 유리는 밝은 실내 환경 대신 어두운 반사 환경을 받아요
    static func useGlassReflection(in garden: Entity) {
        guard let glassLight else { return }
        for e in StudioLilyScene.modelEntities(in: garden) where isGlass(e.name) {
            e.components.set(ImageBasedLightReceiverComponent(imageBasedLight: glassLight))
        }
    }

    static func apply(garden: Entity) {
        // 원래 구조의 돔에는 갈빗대가 입구 양옆 2개뿐이에요 (build_conservatory.py 에서 반복문 들여쓰기 실수) → 28개를 그려요
        DomeRibs.build(in: garden)
        // 관람객은 온실 안에 서 있어요: 한 겹짜리 유리·벽 면도 안쪽에서 보이도록 양면으로 그려요
        let iron = Self.iron                           // 흰 페인트 칠한 주철: 반광
        var glass = PhysicallyBasedMaterial()          // 얇은 판유리: 거의 투명, 반사는 매끈하게
        // 유리는 빛을 흩뜨리지 않아요(난반사 없음): 바탕색을 검게 해야 벽 가까이 있는 따뜻한 조명에 유리 면이 갈색으로 물들지 않아요
        glass.baseColor = .init(tint: UIColor(white: 0.0, alpha: 1))
        glass.roughness = .init(scale: 0.03); glass.metallic = .init(scale: 0)
        glass.blending = .transparent(opacity: .init(floatLiteral: 0.12))
        // 반사는 아주 옅게: 밤 반사 환경은 따뜻한 온실 안을 찍은 360° 사진이라, 강하게 비치면 유리 전체에 갈색 막이 껴요
        glass.specular = .init(scale: 0.25)
        glass.clearcoat = .init(scale: 0.15); glass.clearcoatRoughness = .init(scale: 0.02)
        glass.faceCulling = .none
        var panel = PhysicallyBasedMaterial()          // 낮은 벽: 흰 칠을 한 판
        panel.baseColor = .init(tint: UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1))
        panel.roughness = .init(scale: 0.55); panel.metallic = .init(scale: 0)
        panel.emissiveColor = .init(color: UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1))
        panel.emissiveIntensity = 0.15                 // 세로 면이라 위 조명을 덜 받아요: 흰 벽이 갈색으로 가라앉지 않게
        var vault = iron                               // 입구 통로의 흰 아치 천장: 아래를 향해 빛을 덜 받아서 조금 더 밝게
        vault.emissiveIntensity = 0.32
        panel.faceCulling = .none
        var snow = PhysicallyBasedMaterial()           // 돔 위에 쌓인 눈: 안에서는 유리 너머 눈의 아랫면을 봐요
        snow.baseColor = .init(tint: UIColor(red: 0.96, green: 0.955, blue: 0.94, alpha: 1))
        snow.roughness = .init(scale: 0.9); snow.metallic = .init(scale: 0); snow.specular = .init(scale: 0.2)
        // 눈은 빛을 안으로 받아 흩뜨려요: 온실 안 전구 수천 개의 빛이 아랫면까지 배어 나와 따뜻한 흰색으로 보여요
        snow.emissiveColor = .init(color: UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1))
        snow.emissiveIntensity = 0.55
        snow.faceCulling = .none
        for e in StudioLilyScene.modelEntities(in: garden) {
            let n = e.name
            let parent = e.parent?.name ?? ""
            let mat: PhysicallyBasedMaterial?
            if isGlass(n) { mat = glass }
            else if ["X_SnowDome", "X_SnowVestRoof"].contains(where: { n.hasPrefix($0) || parent.hasPrefix($0) }) { mat = snow }
            else if ["Basin", "Pedestal", "UpperBowl", "UpperStem", "Finial"].contains(where: { n.hasPrefix($0) }) {
                MarbleStone.remap(e, in: garden)       // 돌림 모양에 대리석 무늬 좌표를 넣어요
                mat = MarbleStone.material
            }
            else if n.hasPrefix("VestRoof") { mat = vault }
            else if ["Rib", "Post", "Ring", "DomeRing", "Scroll", "Lantern", "Door", "VestArch", "VestRail"].contains(where: { n.hasPrefix($0) }) { mat = iron }
            else if n.hasPrefix("KneeWall") || n.hasPrefix("VestKnee") || n.hasPrefix("VestEndKnee") { mat = panel }
            else { mat = nil }
            guard let mat, var model = e.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { _ in mat }
            e.components.set(model)
        }
        // 벽돌 바닥: 원래 벽돌 무늬 텍스처는 두고 젖은 듯한 은은한 광택만 더해요
        for e in StudioLilyScene.modelEntities(in: garden) where e.name.hasPrefix("Floor") {
            guard var model = e.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { m in
                guard var p = m as? PhysicallyBasedMaterial else { return m }
                p.roughness = .init(scale: 0.35); p.clearcoat = .init(scale: 0.4); p.clearcoatRoughness = .init(scale: 0.25)
                return p
            }
            e.components.set(model)
        }
    }
}

// MARK: - Tripo 트리 장식: 빨강·금색 오너먼트, 빨간 리본, 금색 별, 트리 밑 흰 스커트 (참고: 스타필드, 현대백화점)

@MainActor
enum TreeDecor {
    /// 장식 탭에서 꺼낸 오너먼트를 걸 자리: 트리 중심, 높이별 잎 표면 반지름, 잎 표면에 있는 실제 가지 끝 점들 (정원 좌표)
    struct Surface {
        let center: SIMD3<Float>, minY: Float, maxY: Float
        let radii: [Float]
        let tips: [SIMD3<Float>]
        func radius(at y: Float) -> Float {
            radii[min(radii.count - 1, max(0, Int((y - minY) / (maxY - minY) * Float(radii.count))))]
        }
    }
    static var surface: Surface?

    static func build(on tree: Entity, in garden: Entity) {
        // 트리 표면 점과 높이별 바깥 반지름
        var pts: [SIMD3<Float>] = []
        func gather(_ e: Entity) {
            if let model = e.components[ModelComponent.self] {
                let m = e.transformMatrix(relativeTo: garden)
                for inst in model.mesh.contents.models {
                    for part in inst.parts {
                        for p in part.positions.elements { let w = m * SIMD4(p, 1); pts.append(SIMD3(w.x, w.y, w.z)) }
                    }
                }
            }
            e.children.forEach(gather)
        }
        gather(tree)
        let c = tree.position(relativeTo: garden)
        pts = pts.filter { $0.y > c.y + 0.02 }               // 겹친 트리(TreeFullness)가 화단 아래로 내려간 부분은 빼요
        guard pts.count > 100 else { return }
        let minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
        let bins = 30
        // 높이별 "잎 표면" 반지름: 튀어나온 가지 끝(최댓값) 대신 80% 지점을 써서 장식이 허공에 뜨지 않게
        var rs = [[Float]](repeating: [], count: bins)
        func bin(_ y: Float) -> Int { min(bins - 1, max(0, Int((y - minY) / (maxY - minY) * Float(bins)))) }
        for p in pts { rs[bin(p.y)].append(simd_length(SIMD2(p.x - c.x, p.z - c.z))) }
        var maxR = rs.map { v -> Float in v.isEmpty ? 0 : v.sorted()[Int(Float(v.count - 1) * 0.8)] }
        for i in stride(from: bins - 2, through: 0, by: -1) where maxR[i] == 0 { maxR[i] = maxR[i + 1] }
        func radius(at y: Float) -> Float { maxR[bin(y)] }

        // 오너먼트를 걸 가지 끝: 잎 표면(위 반지름) 근처에 있는 실제 메시 점만, 밑동과 별 자리는 빼고
        let stride_ = max(1, pts.count / 16000)
        var tips: [SIMD3<Float>] = []
        for i in Swift.stride(from: 0, to: pts.count, by: stride_) {
            let p = pts[i]
            guard p.y > minY + (maxY - minY) * 0.05, p.y < minY + (maxY - minY) * 0.9 else { continue }
            let r = simd_length(SIMD2(p.x - c.x, p.z - c.z)), R = radius(at: p.y)
            if r > R * 0.9 && r < R * 1.12 { tips.append(p) }
        }
        surface = Surface(center: c, minY: minY, maxY: maxY, radii: maxR, tips: tips)

        let root = Entity(); root.name = "TreeDecor"; garden.addChild(root)
        func pbr(_ r: Float, _ g: Float, _ b: Float, rough: Float, metal: Float) -> PhysicallyBasedMaterial {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1))
            m.roughness = .init(scale: rough); m.metallic = .init(scale: metal)
            m.clearcoat = .init(scale: 1); m.clearcoatRoughness = .init(scale: 0.05)
            return m
        }
        let gold = pbr(0.95, 0.72, 0.32, rough: 0.2, metal: 1)

        // 오너먼트는 처음엔 걸지 않아요: 앱을 열면 트리는 전구·별만 단 맨 트리이고, 장식은 HUD 장식 탭에서 사용자가 직접 걸어요

        // 트리 속 짙은 잎 그늘: 가지 사이로 뒤편 유리와 화단 바닥이 비쳐 보이지 않게, 안쪽을 짙은 초록 원뿔로 채워요
        var cp: [SIMD3<Float>] = [], cn: [SIMD3<Float>] = [], ci: [UInt32] = []
        let ringN = 48, rowN = 24
        for j in 0...rowN {
            let y = c.y + (maxY - c.y) * 0.9 * Float(j) / Float(rowN)
            let r = j == rowN ? 0 : radius(at: max(y, minY + 0.05)) * 0.62
            for i in 0...ringN {
                let a = Float(i) / Float(ringN) * 2 * .pi
                cp.append([c.x + cos(a) * r, y, c.z + sin(a) * r]); cn.append([cos(a), 0.35, sin(a)])
            }
        }
        for j in 0..<UInt32(rowN) {
            for i in 0..<UInt32(ringN) {
                let a = j * UInt32(ringN + 1) + i, b = a + UInt32(ringN + 1)
                ci += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        var cd = MeshDescriptor(name: "TreeCore")
        cd.positions = MeshBuffers.Positions(cp); cd.normals = MeshBuffers.Normals(cn.map { simd_normalize($0) })
        cd.primitives = .triangles(ci)
        if let mesh = try? MeshResource.generate(from: [cd]) {
            var shade = pbr(0.035, 0.11, 0.045, rough: 0.95, metal: 0)
            shade.clearcoat = .init(scale: 0); shade.specular = .init(scale: 0.2); shade.faceCulling = .none
            let core = ModelEntity(mesh: mesh, materials: [shade]); core.name = "TreeCore"
            root.addChild(core)
        }

        // 노란 줄조명 (참고 사진: 트리를 층층이 두른 금빛 전구 줄): 층마다 트리 둘레에 늘어진 전구 줄
        var swagBulbs: [SIMD3<Float>] = []
        func place(_ path: [SIMD3<Float>], spacing: Float, into out: inout [SIMD3<Float>]) {
            var carry: Float = 0
            for (p0, p1) in zip(path, path.dropFirst()) {
                let seg = simd_distance(p0, p1); var d = carry
                while d < seg { out.append(p0 + (p1 - p0) * (d / seg)); d += spacing }
                carry = d - seg
            }
        }
        let tiers: [Float] = [0.16, 0.28, 0.4, 0.52, 0.64, 0.75, 0.85]
        for (ti, h) in tiers.enumerated() {
            let y0 = minY + (maxY - minY) * h
            let r0 = radius(at: y0)
            let count = max(4, Int((2 * .pi * r0 / 1.05).rounded()))
            let sag = min(0.36, 0.12 + 0.12 * r0)
            let off = Float(ti % 2) * .pi / Float(count) + Float(ti) * 0.3
            for k in 0..<count {
                let a0 = off + Float(k) / Float(count) * 2 * .pi, a1 = a0 + 2 * .pi / Float(count)
                var path: [SIMD3<Float>] = []
                for j in 0...40 {
                    let t = Float(j) / 40
                    let a = a0 + (a1 - a0) * t
                    let y = y0 - sag * 4 * t * (1 - t)            // 줄 가운데가 무게로 늘어져요
                    let r = radius(at: y) * 0.98 + 0.05
                    path.append([c.x + cos(a) * r, y, c.z + sin(a) * r])
                }
                place(path, spacing: 0.042, into: &swagBulbs)
            }
        }
        if let mesh = DomeLights.bulbMesh(swagBulbs, size: 0.012, name: "TreeSwagBulbs") {
            let e = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)]); e.name = "TreeSwagBulbs"
            root.addChild(e)
            ChristmasLights.emitters.append(.init(entity: e, group: .tree, color: [1.0, 0.8, 0.34]))
        }
        if let mesh = DomeLights.glowMesh(swagBulbs, size: 0.06, name: "TreeSwagGlow") {
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: 0.55)]); g.name = "TreeSwagGlow"
            root.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: .tree, opacity: 0.55))
        }
        // 금색 별: 트리 맨 꼭대기 가지 끝에 금색 꽂이로 단단히 꽂은 입체 별 (입구를 향해요)
        let topPts = pts.filter { $0.y > maxY - (maxY - minY) * 0.015 }
        let tipXZ = topPts.reduce(SIMD2<Float>(0, 0)) { $0 + SIMD2($1.x, $1.z) } / Float(max(1, topPts.count))
        let tip = SIMD3<Float>(tipXZ.x, maxY, tipXZ.y)
        let top = tip + [0, 0.19, 0]
        var tris: [SIMD3<Float>] = []
        let front = SIMD3<Float>(0, 0, 0.055), back = SIMD3<Float>(0, 0, -0.055)
        let rim = (0..<10).map { i -> SIMD3<Float> in
            let a = Float.pi / 2 + Float(i) * .pi / 5, rr: Float = i % 2 == 0 ? 0.24 : 0.1
            return [cos(a) * rr, sin(a) * rr, 0]
        }
        for i in 0..<10 {
            let a = rim[i], b = rim[(i + 1) % 10]
            tris += [front, a, b, back, b, a]
        }
        if let mesh = DomeLights.flatMesh(tris, name: "Star") {
            let s = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .yellow)]); s.name = "TreeStar"
            s.position = top
            s.orientation = simd_quatf(angle: atan2(0 - top.x, 8.9 - top.z), axis: [0, 1, 0])
            root.addChild(s)
            Twinkle.star = s
        }
        // 별을 받치는 금색 꽂이: 꼭대기 가지 끝을 감싸고 별 아랫부분까지 이어져요
        let stemLow = tip.y - 0.14, stemHigh = top.y - 0.17
        let stem = ModelEntity(mesh: .generateCylinder(height: stemHigh - stemLow, radius: 0.018), materials: [gold])
        stem.position = [tip.x, (stemLow + stemHigh) / 2, tip.z]
        root.addChild(stem)
        if let mesh = DomeLights.glowMesh([top], size: 0.42, name: "StarGlow") {
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: 0.45)]); g.name = "StarGlow"
            root.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: .tree, opacity: 0.45))
        }
        let glow = Entity(); glow.position = top
        glow.components.set(PointLightComponent(color: UIColor(red: 1, green: 0.8, blue: 0.5, alpha: 1), intensity: 8000, attenuationRadius: 3))
        root.addChild(glow)
        Twinkle.glow = glow
        // 트리 안쪽에서 퍼지는 따뜻한 빛 (전구가 트리 전체를 감싼 느낌)
        // 가벼운 설정(구형 기기): 세 개 대신 가운데 하나만, 그만큼 밝고 넓게
        for h in (Perf.lite ? [Float(0.55)] : [Float(0.3), 0.55, 0.8]) {
            let l = Entity(); l.position = [c.x, minY + (maxY - minY) * h, c.z]
            l.components.set(PointLightComponent(color: UIColor(red: 1, green: 0.66, blue: 0.32, alpha: 1),
                                                 intensity: Perf.lite ? 50000 : 22000, attenuationRadius: Perf.lite ? 5.5 : 4))
            root.addChild(l)
        }

        // 흰 트리 스커트
        let skirt = ModelEntity(mesh: .generateCylinder(height: 0.04, radius: radius(at: minY + 0.3) * 1.05),
                                materials: [pbr(0.95, 0.94, 0.9, rough: 0.9, metal: 0)])
        skirt.position = [c.x, c.y + 0.02, c.z]
        root.addChild(skirt)
        StudioLilyScene.lit(root)
    }
}

// MARK: - 크림 대리석 바닥 (백화점 로비처럼 따뜻한 광택)

@MainActor
enum MarbleFloor {
    /// 크림색 석회암 판석 (참고: 빅토리아 온실의 연한 크림 돌바닥). 타일마다 무늬가 달라 반복이 안 보이게 4가지를 섞어 써요
    static func apply(garden: Entity) {
        guard ChristmasSettings.creamMarbleFloor else { return }
        var mats: [PhysicallyBasedMaterial] = []
        // 바닥 무늬는 512로 그려요 (1024의 1/4 메모리, 서서 보는 거리에서는 차이 없음)
        for seed in 0..<4 {
            guard let image = ChristmasSettings.redBrickFloor ? makeBrick(size: 512, seed: UInt64(201 + seed))
                                                               : makeFlagstone(size: 512, seed: UInt64(101 + seed)),
                  let tex = try? TextureResource(image: image, options: .init(semantic: .color)) else { return }
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: .init(tex))
            m.roughness = .init(scale: 0.42)       // 결 있는 돌을 곱게 간(honed) 은은한 윤기
            if ChristmasSettings.redBrickFloor { m.roughness = .init(scale: 0.62); m.clearcoat = .init(scale: 0.08) }
            m.metallic = .init(scale: 0)
            m.clearcoat = .init(scale: 0.25); m.clearcoatRoughness = .init(scale: 0.3)
            mats.append(m)
        }
        // Tripo 벽돌 타일은 표면이 울퉁불퉁해서 돌 무늬가 구겨져 보여요 → 같은 자리에 평평한 1m 판석을 깔아요
        var tiles: [Entity] = []
        func find(_ e: Entity) {
            for c in e.children { if c.name.hasPrefix("Tripo_BrickTile") { tiles.append(c) } else { find(c) } }
        }
        find(garden)
        let plane = MeshResource.generatePlane(width: 1, depth: 1)
        var applied = 0
        for t in tiles {
            let p = t.position(relativeTo: garden)
            t.isEnabled = false
            let i = abs(Int((p.x * 7.0).rounded()) &* 31 &+ Int((p.z * 7.0).rounded()) &* 17) % mats.count
            let slab = ModelEntity(mesh: plane, materials: [mats[i]])
            slab.name = "Flagstone"
            slab.position = [p.x, p.y + 0.005, p.z]
            garden.addChild(slab)
            applied += 1
        }
        StudioLilyScene.lit(garden)
        print("FlagstoneFloor: \(applied) tiles")
    }

    /// 붉은 벽돌 (참고: 컨셉 렌더). 길이 방향이 길을 가로지르는 바른쌓기, 밝은 줄눈, 벽돌마다 조금씩 다른 주황빛 붉은색
    static func makeBrick(size: Int, seed: UInt64) -> CGImage? {
        var rng = SeededRandom(seed: seed)
        let rows = 15, perRow = 5                       // 벽돌 약 20cm × 6.7cm
        var tones: [SIMD3<Float>] = []
        for _ in 0..<(rows * (perRow + 1)) {
            let k = 0.9 + rng.next() * 0.16, o = rng.next() * 0.05
            tones.append(SIMD3(0.74 * k, (0.36 + o) * k, (0.27 + o * 0.6) * k))
        }
        let grout = SIMD3<Float>(0.86, 0.80, 0.72)
        return Images.makeImage(width: size, height: size) { px, py in
            let u = Float(px) / Float(size), v = Float(py) / Float(size)
            let r = Int(v * Float(rows)); let fy = v * Float(rows) - Float(r)
            let shift: Float = r % 2 == 0 ? 0 : 0.5
            let xs = u * Float(perRow) + shift
            let c = Int(xs); let fx = xs - Float(c)
            if fy < 0.07 || fy > 0.93 || fx < 0.025 || fx > 0.975 { return grout }
            var t = tones[(r * (perRow + 1) + c) % tones.count]
            let grain = Float((px &* 73_856_093 ^ py &* 19_349_663) & 255) / 255
            t *= 0.96 + 0.08 * grain
            let edge = min(min(fx, 1 - fx) * 3, min(fy, 1 - fy))
            if edge < 0.12 { t *= 0.92 + 0.65 * edge }
            return t
        }
    }

    /// 1m 안에 두 줄(0.5m 폭) 판석. 줄마다 길이가 다른 돌을 이어 붙이고, 돌마다 크림 색조와 잔무늬를 조금씩 다르게
    static func makeFlagstone(size: Int, seed: UInt64) -> CGImage? {
        var rng = SeededRandom(seed: seed)
        struct Slab { let x0: Float; let x1: Float; let tone: SIMD3<Float> }
        var rows: [[Slab]] = []
        for _ in 0..<2 {
            var x: Float = -rng.next() * 0.5, row: [Slab] = []
            while x < 1 {
                let len = 0.38 + rng.next() * 0.5
                let shade = 0.96 + rng.next() * 0.07
                let warm = rng.next() * 0.03
                row.append(Slab(x0: x, x1: x + len,
                                tone: SIMD3(0.91 * shade, (0.855 - warm) * shade, (0.745 - warm * 1.6) * shade)))
                x += len
            }
            rows.append(row)
        }
        let grout = SIMD3<Float>(0.80, 0.74, 0.64)
        let gw: Float = 0.0035
        var spots: [(SIMD2<Float>, Float)] = []
        for _ in 0..<26 { spots.append((SIMD2(rng.next(), rng.next()), 0.004 + rng.next() * 0.012)) }
        let ph = (0..<4).map { _ in rng.next() * 6.28 }
        return Images.makeImage(width: size, height: size) { px, py in
            let u = Float(px) / Float(size), v = Float(py) / Float(size)
            let r = v < 0.5 ? 0 : 1
            let lv = v.truncatingRemainder(dividingBy: 0.5)
            if lv < gw || lv > 0.5 - gw || u < gw || u > 1 - gw { return grout }
            guard let slab = rows[r].first(where: { u >= $0.x0 && u < $0.x1 }) else { return grout }
            if u - slab.x0 < gw || slab.x1 - u < gw { return grout }
            // 돌 안: 아주 옅은 구름 무늬 + 고운 입자 + 드문 화석 점
            let cloud = 0.5 + 0.25 * sin(u * 9 + ph[0] + sin(v * 7 + ph[1])) + 0.25 * sin(v * 13 + ph[2] + sin(u * 5 + ph[3]))
            let grain = Float((px &* 73_856_093 ^ py &* 19_349_663) & 255) / 255
            var c = slab.tone * (0.975 + 0.035 * cloud + 0.018 * (grain - 0.5))
            for (sp, rad) in spots where simd_distance(SIMD2(u, v), sp) < rad { c *= 0.94 }
            // 판석 가장자리가 살짝 닳아 어두워져요
            let edge = min(min(u - slab.x0, slab.x1 - u), min(lv, 0.5 - lv))
            if edge < 0.012 { c *= 0.97 + 2.5 * edge }
            return c
        }
    }
}


// MARK: - 별 반짝임 (실제 LED 토퍼처럼 은은하게 숨 쉬듯 밝아졌다가 가끔 반짝)

@MainActor
enum Twinkle {
    static weak var star: ModelEntity?
    static weak var glow: Entity?
    static var t: Float = 0
    static var starLevel: Float = -1
    static func update(dt: Float) {
        t += dt
        let breathe = 0.82 + 0.18 * sin(t * 2.2)
        let sparkle: Float = fmod(t, 3.7) < 0.12 ? 1.35 : 1     // 3.7초마다 짧게 반짝
        let k = breathe * sparkle * ChristmasLights.level(.tree)
        if let star {
            // 숨쉬기·반짝임은 크기와 빛으로만 (재질을 매 프레임 새로 만들면 렌더러가 멈칫해요)
            star.scale = SIMD3(repeating: 0.94 + 0.08 * breathe * sparkle)
            // 별 재질은 트리 조명 밝기가 바뀔 때만 다시 입혀요
            let level = ChristmasLights.level(.tree)
            if abs(level - starLevel) > 0.01 {
                starLevel = level
                var m = PhysicallyBasedMaterial()
                m.baseColor = .init(tint: UIColor(red: 1, green: 0.8, blue: 0.42, alpha: 1))
                m.metallic = .init(scale: 0.75); m.roughness = .init(scale: 0.25)
                m.emissiveColor = .init(color: UIColor(red: 1, green: 0.78, blue: 0.4, alpha: 1))
                m.emissiveIntensity = 0.35 + 1.25 * level
                star.model?.materials = [m]
            }
        }
        if let glow, var l = glow.components[PointLightComponent.self] {
            l.intensity = 9000 * k; glow.components.set(l)
        }
    }
}

// MARK: - 크림톤 대리석 분수

@MainActor
enum MarbleStone {
    /// 곱게 간 크림 대리석: 따뜻한 상아색 바탕에 금빛 도는 회갈색 결, 물에 젖은 듯한 윤기
    static let material: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        if let image = texture(size: 512),
           let tex = try? TextureResource(image: image, withName: "CreamMarble", options: .init(semantic: .color)) {
            m.baseColor = .init(tint: .white, texture: .init(tex))
            m.emissiveColor = .init(color: UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1), texture: .init(tex))
        } else {
            m.baseColor = .init(tint: UIColor(red: 0.94, green: 0.885, blue: 0.78, alpha: 1))
            m.emissiveColor = .init(color: UIColor(red: 0.94, green: 0.885, blue: 0.78, alpha: 1))
        }
        m.emissiveIntensity = 0.12                     // 밤에도 크림색이 회색으로 가라앉지 않게
        m.roughness = .init(scale: 0.2); m.metallic = .init(scale: 0)
        m.clearcoat = .init(scale: 0.6); m.clearcoatRoughness = .init(scale: 0.08)
        return m
    }()

    /// 대리석 무늬 (좌우·위아래로 이어져 반복): 굽이치는 굵은 결 + 가는 실금 + 은은한 구름 얼룩
    static func texture(size n: Int) -> CGImage? {
        var random = SeededRandom(seed: 911)
        var waves: [(kx: Float, ky: Float, ph: Float, amp: Float)] = []
        while waves.count < 14 {
            let kx = Float(Int(random.next() * 9) - 4), ky = Float(Int(random.next() * 9) - 4)
            if kx == 0 && ky == 0 { continue }
            waves.append((kx, ky, random.next() * 2 * .pi, 1 / (kx * kx + ky * ky).squareRoot()))
        }
        let cream = SIMD3<Float>(0.92, 0.845, 0.71), cloud = SIMD3<Float>(0.965, 0.92, 0.82), vein = SIMD3<Float>(0.62, 0.52, 0.4)
        return Images.makeImage(width: n, height: n) { x, y in
            let u = Float(x) / Float(n), v = Float(y) / Float(n)
            var turb: Float = 0
            for w in waves { turb += w.amp * sin(2 * .pi * (w.kx * u + w.ky * v) + w.ph) }
            let t = 2 * .pi * (u + 2 * v) + 2.6 * turb
            let main = pow(1 - abs(sin(t)), 14)
            let fine = pow(1 - abs(sin(3 * t + 4 * turb)), 40)
            let base = cream + (cloud - cream) * max(0, min(1, 0.5 + 0.4 * turb))
            return base + (vein - base) * min(1, 0.5 * main + 0.22 * fine)
        }
    }

    /// 블렌더의 돌림 모양(lathe)에는 무늬 좌표가 없어요 → 둘레 방향(옆면)과 위에서 내려다본 방향(평평한 면)으로 좌표를 넣어 다시 만들어요
    static func remap(_ e: Entity, in garden: Entity) {
        guard var model = e.components[ModelComponent.self] else { return }
        let m = e.transformMatrix(relativeTo: garden)
        var descs: [MeshDescriptor] = []
        for inst in model.mesh.contents.models {
            for part in inst.parts {
                let local = part.positions.elements
                guard let idx = part.triangleIndices?.elements, !local.isEmpty else { continue }
                let normals = part.normals?.elements
                let world = local.map { p -> SIMD3<Float> in let w = m * SIMD4(p, 1); return SIMD3(w.x, w.y, w.z) }
                let rAvg = world.map { simd_length(SIMD2($0.x, $0.z)) }.reduce(0, +) / Float(world.count)
                let reps = max(1, (2 * .pi * rAvg / 0.8).rounded())       // 둘레를 한 바퀴 돌 때 무늬가 딱 맞게 이어지는 횟수
                var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
                for t in stride(from: 0, to: idx.count - 2, by: 3) {
                    let ids = [Int(idx[t]), Int(idx[t + 1]), Int(idx[t + 2])]
                    let w = ids.map { world[$0] }
                    let fn = simd_normalize(simd_cross(w[1] - w[0], w[2] - w[0]))
                    var uvs: [SIMD2<Float>]
                    if abs(fn.y) > 0.7 {
                        uvs = w.map { SIMD2($0.x * 0.8, $0.z * 0.8) }
                    } else {
                        uvs = w.map { SIMD2((atan2($0.z, $0.x) / (2 * .pi) + 0.5) * reps, $0.y * 0.8) }
                        let hi = uvs.map(\.x).max()!, lo = uvs.map(\.x).min()!
                        if hi - lo > reps / 2 { uvs = uvs.map { $0.x < reps / 2 ? SIMD2($0.x + reps, $0.y) : $0 } }
                        // 축 위의 점(뾰족한 끝)은 둘레 방향이 없어요: 이웃 두 점의 가운데로
                        for k in 0..<3 where simd_length(SIMD2(w[k].x, w[k].z)) < 0.003 {
                            uvs[k].x = (uvs[(k + 1) % 3].x + uvs[(k + 2) % 3].x) / 2
                        }
                    }
                    let localN = simd_normalize(simd_cross(local[ids[1]] - local[ids[0]], local[ids[2]] - local[ids[0]]))
                    for k in 0..<3 {
                        pos.append(local[ids[k]]); uv.append(uvs[k])
                        nrm.append(normals?[ids[k]] ?? localN)
                    }
                }
                var d = MeshDescriptor(name: e.name + "Marble")
                d.positions = MeshBuffers.Positions(pos)
                d.normals = MeshBuffers.Normals(nrm)
                d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
                d.primitives = .triangles((0..<UInt32(pos.count)).map { $0 })
                descs.append(d)
            }
        }
        guard !descs.isEmpty, let mesh = try? MeshResource.generate(from: descs) else { return }
        model.mesh = mesh
        e.components.set(model)
    }
}

// MARK: - 크고 웅장한 트리: 옆으로 넓히고 잎을 빽빽하게

@MainActor
enum TreeFullness {
    /// 옆으로 넓히는 비율 (높이는 돔 유리에 닿지 않게 그대로)
    static let widen: Float = 1.3

    /// 같은 트리를 돌리고 조금 작게 두 겹 더 안쪽에 겹쳐 가지 사이 빈틈을 메워요.
    /// 겹친 트리는 조금 아래로 내려 맨 아래 가지가 화단 바닥까지 덮게 해요 (밑동과 바닥이 보이지 않게)
    static func apply(to tree: Entity) {
        let s = tree.scale.y
        guard s > 0 else { return }
        let parts = Array(tree.children)
        for (yaw, k, drop) in [(Float(0.83), Float(0.94), Float(0.45)), (Float(-0.61), Float(0.85), Float(0.22))] {
            let layer = Entity()
            layer.name = "TreeFill"
            for p in parts { layer.addChild(p.clone(recursive: true)) }
            layer.transform = Transform(scale: SIMD3(repeating: k), rotation: simd_quatf(angle: yaw, axis: [0, 1, 0]),
                                        translation: [0, -drop / s, 0])
            tree.addChild(layer)
        }
        tree.scale = [s * widen, s, s * widen]
    }
}

// MARK: - 군데군데 켜진 조명: 길 볼라드와 랜턴

@MainActor
enum PathLights {
    struct Lantern { let entity: ModelEntity; let material: [PhysicallyBasedMaterial] }
    static var lanterns: [Lantern] = []

    static func build(in garden: Entity) {
        // 길 볼라드: 머리가 따뜻한 흰빛으로 켜지고 둘레로 빛이 동그랗게 번져요 (바닥 빛 웅덩이는 볼라드 점광원이 만들어요)
        var heads: [SIMD3<Float>] = []
        for e in StudioLilyScene.modelEntities(in: garden)
        where e.name.contains("BollardLamp") || (e.parent?.name.contains("BollardLamp") ?? false) {
            let p = e.visualBounds(relativeTo: garden).center
            if !heads.contains(where: { simd_distance($0, p) < 0.05 }) { heads.append(p) }
        }
        if let mesh = DomeLights.glowMesh(heads, size: 0.26, name: "BollardGlow") {
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: 0.8)]); g.name = "BollardGlow"
            garden.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: .path, opacity: 0.8))
        }
        // 볼라드 발밑 벽돌에 번진 따뜻한 빛 웅덩이 (천장 조명에 묻히지 않게 바닥에 은은한 빛 자국을 그려요)
        var pools: [SIMD3<Float>] = [], pi: [UInt32] = [], puv: [SIMD2<Float>] = []
        for h in heads {
            let base = UInt32(pools.count), r: Float = 0.75
            for q in [SIMD2<Float>(-1, -1), [1, -1], [1, 1], [-1, 1]] {
                pools.append([h.x + q.x * r, 0.006, h.z + q.y * r]); puv.append((q + 1) * 0.5)
            }
            pi += [base, base + 2, base + 1, base, base + 3, base + 2]
        }
        var pd = MeshDescriptor(name: "BollardPool")
        pd.positions = MeshBuffers.Positions(pools)
        pd.normals = MeshBuffers.Normals(Array(repeating: [0, 1, 0], count: pools.count))
        pd.textureCoordinates = MeshBuffers.TextureCoordinates(puv)
        pd.primitives = .triangles(pi)
        if !heads.isEmpty, let mesh = try? MeshResource.generate(from: [pd]) {
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: 0.42)]); g.name = "BollardPool"
            garden.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: .path, opacity: 0.42))
        }
        // Tripo 랜턴: 유리처럼 밝은 부분이 안쪽 촛불빛으로 환하게 (텍스처의 밝은 곳만 빛나고 검은 철제 틀은 그대로), 둘레로 은은한 빛 무리
        var centers: [SIMD3<Float>] = []
        for lantern in AssetSwap.root?.children.filter({ $0.name.hasPrefix("Tripo_Lantern") }) ?? [] {
            let b = lantern.visualBounds(relativeTo: garden)
            centers.append([b.center.x, b.min.y + b.extents.y * 0.42, b.center.z])
            for me in StudioLilyScene.modelEntities(in: lantern) {
                guard let me = me as? ModelEntity, let model = me.model else { continue }
                let mats = model.materials.compactMap { $0 as? PhysicallyBasedMaterial }
                guard mats.count == model.materials.count, mats.contains(where: { $0.baseColor.texture != nil }) else { continue }
                lanterns.append(.init(entity: me, material: mats))
            }
        }
        if let mesh = DomeLights.glowMesh(centers, size: 0.24, name: "LanternGlow") {
            let g = ModelEntity(mesh: mesh, materials: [DomeLights.glowMaterial(opacity: 0.5)]); g.name = "LanternGlow"
            garden.addChild(g)
            ChristmasLights.glows.append(.init(entity: g, group: .candles, opacity: 0.5))
        }
    }

    /// 촛불 밝기에 맞춰 랜턴 유리의 빛을 조절해요 (ChristmasLights.apply 에서 불러요)
    static func apply(level k: Float) {
        for l in lanterns {
            l.entity.model?.materials = l.material.map { base in
                var m = base
                m.emissiveColor = .init(color: UIColor(red: 1, green: 0.7, blue: 0.38, alpha: 1), texture: base.baseColor.texture)
                m.emissiveIntensity = 0.9 * k
                return m
            }
        }
    }
}

// MARK: - 코드로 만드는 메시 묶음 (상자, 관, 면을 한 메시에 모아요)

struct MeshBuilder {
    var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []

    /// 네 점 면 (a→b→c→d 반시계, 법선 n)
    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal n: SIMD3<Float>,
                       uv q: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) = ([0, 0], [1, 0], [1, 1], [0, 1])) {
        let base = UInt32(pos.count)
        pos += [a, b, c, d]; nor += [n, n, n, n]; uv += [q.0, q.1, q.2, q.3]
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    /// 축에 맞춘 상자
    mutating func box(center c: SIMD3<Float>, size s: SIMD3<Float>) {
        let h = s / 2
        func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { c + SIMD3(x * h.x, y * h.y, z * h.z) }
        let k: Float = 1.6                                 // 무늬 좌표 (미터당)
        quad(p(-1, -1, 1), p(1, -1, 1), p(1, 1, 1), p(-1, 1, 1), normal: [0, 0, 1], uv: ([0, 0], [s.x * k, 0], [s.x * k, s.y * k], [0, s.y * k]))
        quad(p(1, -1, -1), p(-1, -1, -1), p(-1, 1, -1), p(1, 1, -1), normal: [0, 0, -1], uv: ([0, 0], [s.x * k, 0], [s.x * k, s.y * k], [0, s.y * k]))
        quad(p(1, -1, 1), p(1, -1, -1), p(1, 1, -1), p(1, 1, 1), normal: [1, 0, 0], uv: ([0, 0], [s.z * k, 0], [s.z * k, s.y * k], [0, s.y * k]))
        quad(p(-1, -1, -1), p(-1, -1, 1), p(-1, 1, 1), p(-1, 1, -1), normal: [-1, 0, 0], uv: ([0, 0], [s.z * k, 0], [s.z * k, s.y * k], [0, s.y * k]))
        quad(p(-1, 1, 1), p(1, 1, 1), p(1, 1, -1), p(-1, 1, -1), normal: [0, 1, 0], uv: ([0, 0], [s.x * k, 0], [s.x * k, s.z * k], [0, s.z * k]))
        quad(p(-1, -1, -1), p(1, -1, -1), p(1, -1, 1), p(-1, -1, 1), normal: [0, -1, 0], uv: ([0, 0], [s.x * k, 0], [s.x * k, s.z * k], [0, s.z * k]))
    }

    /// 점들을 잇는 둥근 관 (유리창 살, 손잡이)
    mutating func tube(_ pts: [SIMD3<Float>], radius r: Float, sides: Int = 6) {
        guard pts.count >= 2 else { return }
        var prevN: SIMD3<Float>?
        let base = UInt32(pos.count)
        for (i, p) in pts.enumerated() {
            let t = simd_normalize(pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)])
            var n: SIMD3<Float>
            if let pn = prevN { n = pn - simd_dot(pn, t) * t } else { n = abs(t.y) < 0.9 ? simd_cross(t, [0, 1, 0]) : simd_cross(t, [1, 0, 0]) }
            n = simd_normalize(n); prevN = n
            let bn = simd_cross(t, n)
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi
                let d = n * cos(a) + bn * sin(a)
                pos.append(p + d * r); nor.append(d); uv.append([Float(j) / Float(sides), Float(i)])
            }
        }
        let w = UInt32(sides + 1)
        for i in 0..<UInt32(pts.count - 1) {
            for j in 0..<UInt32(sides) {
                let a = base + i * w + j, b = a + 1, c = a + w, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
    }

    func entity(name: String, material: RealityKit.Material) -> ModelEntity? {
        guard !idx.isEmpty else { return nil }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nor)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        guard let mesh = try? MeshResource.generate(from: [d]) else { return nil }
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.name = name
        return e
    }
}

// MARK: - 화단 테두리 (크림 석회암 띠돌: 흙 둘레를 끊김 없이 감싸요)
// 예전 Tripo 테두리 돌(Tripo_Curb)은 거친 바위 덩어리 50개를 1m씩 띄엄띄엄 놓은 것이라 길 위로 비뚤게 튀어나와 보였어요.
// 화단 모양(부채꼴)을 따라 하나로 이어진 띠돌을 코드로 만들어요. 화단 배치는 Blender/build_conservatory.py 와 같아요.

@MainActor
enum BedEdging {
    static let paths: [Float] = [-90, 0, 90, 180]       // 길 방향 (블렌더 각도, 도)
    static func rad(_ d: Float) -> Float { d * .pi / 180 }
    /// 블렌더 각도 a·반지름 r → 정원 좌표 바닥점 (블렌더 (x, y, z) → 앱 (x, z, -y))
    static func plan(_ r: Float, _ a: Float) -> SIMD3<Float> { [r * cos(a), 0, -r * sin(a)] }
    static func radial(_ a: Float) -> SIMD3<Float> { [cos(a), 0, -sin(a)] }
    static func along(_ a: Float) -> SIMD3<Float> { [-sin(a), 0, -cos(a)] }   // 각도가 커지는 쪽

    static func build(in garden: Entity) {
        var m = MeshBuilder()
        for k in 0..<4 {
            let p0 = rad(paths[k]), p1 = rad(paths[(k + 1) % 4] + (k == 3 ? 360 : 0))
            // 바깥 큰 화단의 흙: 각도 a0+0.01…a1-0.01, 반지름 2.66~6.09, 높이 0.30
            sector(&m, a0: p0 + rad(11) + 0.01, a1: p1 - rad(11) - 0.01, r0: 2.66, r1: 6.09, height: 0.34, width: 0.09)
            // 분수 둘레 작은 화단의 흙: 반지름 1.6~2.0, 높이 0.20
            sector(&m, a0: p0 + rad(22) + 0.02, a1: p1 - rad(22) - 0.02, r0: 1.6, r1: 2.0, height: 0.24, width: 0.07)
        }
        var stone = MarbleStone.material                // 분수와 같은 크림 석회암, 테두리는 물기 없이 곱게 간 면
        stone.roughness = .init(scale: 0.5); stone.clearcoat = .init(scale: 0.15)
        stone.faceCulling = .none
        if let e = m.entity(name: "BedEdging", material: stone) {
            e.components.set(GroundingShadowComponent(castsShadow: false))
            garden.addChild(e)
        }
    }

    /// 부채꼴 흙 둘레를 따라 단면(안쪽 면 → 모서리 → 윗면 → 모서리 → 바깥 면)을 쓸어 띠돌을 만들어요
    static func sector(_ m: inout MeshBuilder, a0: Float, a1: Float, r0: Float, r1: Float, height h: Float, width t: Float) {
        let steps = max(8, Int((a1 - a0) / rad(2)))
        // 네 변: (점들, 각 점의 바깥 방향, 꺾인 모서리에서 옆 변의 바깥 방향)
        var sides: [(pts: [SIMD3<Float>], out: [SIMD3<Float>], start: SIMD3<Float>, end: SIMD3<Float>)] = []
        let outerA = (0...steps).map { a0 + (a1 - a0) * Float($0) / Float(steps) }
        sides.append((outerA.map { plan(r1, $0) }, outerA.map { radial($0) }, -along(a0), along(a1)))
        sides.append(([plan(r1, a1), plan(r0, a1)], [along(a1), along(a1)], radial(a1), -radial(a1)))
        let innerA = Array(outerA.reversed())
        sides.append((innerA.map { plan(r0, $0) }, innerA.map { -radial($0) }, along(a1), -along(a0)))
        sides.append(([plan(r0, a0), plan(r1, a0)], [-along(a0), -along(a0)], -radial(a0), radial(a0)))
        let c: Float = 0.012                             // 모서리 깎기
        let profile: [(SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)] = [      // (시작 (밖, 높이), 끝, 단면 법선)
            ([0.002, -0.01], [0.002, h - c], [-1, 0]),
            ([0.002, h - c], [c, h], simd_normalize(SIMD2<Float>(-1, 1))),
            ([c, h], [t - c, h], [0, 1]),
            ([t - c, h], [t, h - c], simd_normalize(SIMD2<Float>(1, 1))),
            ([t, h - c], [t, -0.01], [1, 0]),
        ]
        for side in sides {
            let n = side.pts.count
            // 꺾인 모서리에서는 두 변의 바깥 방향을 더해 맞물리게 (부채꼴 모서리는 직각)
            let offs: [SIMD3<Float>] = (0..<n).map { i in
                if i == 0 { return side.out[0] + side.start }
                if i == n - 1 { return side.out[n - 1] + side.end }
                return side.out[i]
            }
            var len: [Float] = [0]
            for i in 1..<n { len.append(len[i - 1] + simd_distance(side.pts[i], side.pts[i - 1])) }
            for (s0, s1, pn) in profile {
                for i in 0..<(n - 1) {
                    func v(_ j: Int, _ q: SIMD2<Float>) -> SIMD3<Float> { side.pts[j] + offs[j] * q.x + SIMD3(0, q.y, 0) }
                    let nrm = simd_normalize(side.out[i] * pn.x + SIMD3(0, pn.y, 0))
                    let u0 = len[i] / 0.6, u1 = len[i + 1] / 0.6
                    let w0 = (s0.x + s0.y) / 0.6, w1 = (s1.x + s1.y) / 0.6
                    // 바깥 법선 쪽에서 반시계로 보이도록 감는 순서를 맞춰요
                    m.quad(v(i, s1), v(i + 1, s1), v(i + 1, s0), v(i, s0), normal: nrm,
                           uv: ([u0, w1], [u1, w1], [u1, w0], [u0, w0]))
                }
            }
        }
    }
}

// MARK: - 유리창 (돔·벽·입구 통로): 판유리 + 가는 유리창 살 + 겨울밤 유리 아랫단에 서린 성에
// 예전 유리는 거의 투명(불투명도 0.12, 반사 거의 없음)이라 안에서 보면 유리가 없는 것처럼 보였어요.
// 창 칸마다 가운데 살을 더해 실제 온실 유리처럼 칸을 나누고, 칸마다 아랫단과 모서리에 옅은 성에를 그려 유리가 있다는 걸 보여 줘요.

@MainActor
enum GlassPanes {
    static let R: Float = 6.5, wall: Float = 3.4, domeH: Float = 4.6, count = 28
    static let doorHalf: Float = 8.5 * .pi / 180

    /// 벽 유리 위의 점 (블렌더 각도 a, 높이 y)
    static func wallPoint(_ a: Float, _ y: Float, inset: Float = 0.003) -> SIMD3<Float> {
        let r = R - inset
        return [r * cos(a), y, -r * sin(a)]
    }
    /// 돔 유리 위의 점 (φ: 0 = 벽 위, π/2 = 꼭대기)
    static func domePoint(_ a: Float, _ phi: Float, inset: Float = 0.004) -> SIMD3<Float> {
        let n = simd_normalize(SIMD2<Float>(cos(phi) / R, sin(phi) / domeH))
        let r = R * cos(phi) - inset * n.x, y = wall + domeH * sin(phi) - inset * n.y
        return [r * cos(a), y, -r * sin(a)]
    }

    /// 한 칸 유리: 곡면을 따라 잘게 나눠요. 무늬 좌표는 칸마다 (0,0) 왼쪽 아래 → (1,1) 오른쪽 위
    static func pane(_ m: inout MeshBuilder, cols: Int, rows: Int, at f: (Float, Float) -> SIMD3<Float>, inward: (Float, Float) -> SIMD3<Float>) {
        for i in 0..<cols {
            for j in 0..<rows {
                let u0 = Float(i) / Float(cols), u1 = Float(i + 1) / Float(cols)
                let v0 = Float(j) / Float(rows), v1 = Float(j + 1) / Float(rows)
                m.quad(f(u0, v0), f(u1, v0), f(u1, v1), f(u0, v1), normal: inward((u0 + u1) / 2, (v0 + v1) / 2),
                       uv: ([u0, v0], [u1, v0], [u1, v1], [u0, v1]))
            }
        }
    }

    static func build(in garden: Entity) {
        let old = StudioLilyScene.modelEntities(in: garden).filter { n in
            ["DomeGlass", "WallGlass", "VestGlass"].contains { n.name.hasPrefix($0) }
        }
        guard !old.isEmpty else { return }
        var glass = MeshBuilder(), bars = MeshBuilder()
        let barR: Float = 0.012

        // 1) 벽 유리 (높이 0.7~3.4, 입구 자리는 비워요): 기둥 사이 칸마다 세로 살 하나, 위 칸은 가로 살로 한 번 더 나눠요
        let a0 = -Float.pi / 2 + doorHalf, a1 = 1.5 * Float.pi - doorHalf
        var cuts: [Float] = [a0]
        for i in 0..<count {
            var a = Float(i) / Float(count) * 2 * .pi
            while a <= a0 { a += 2 * .pi }
            while a > a0 + 2 * .pi { a -= 2 * .pi }
            if a > a0 + 0.01 && a < a1 - 0.01 { cuts.append(a) }
        }
        cuts.sort(); cuts.append(a1)
        for (s, e) in zip(cuts, cuts.dropFirst()) {
            let cols = (e - s) > 0.15 ? 2 : 1
            for c in 0..<cols {
                let ca = s + (e - s) * Float(c) / Float(cols), cb = s + (e - s) * Float(c + 1) / Float(cols)
                let steps = max(1, Int((cb - ca) / 0.05))
                for (y0, y1) in [(Float(0.7), Float(1.9)), (1.9, 2.65), (2.65, 3.4)] {
                    pane(&glass, cols: steps, rows: 1, at: { u, v in wallPoint(ca + (cb - ca) * u, y0 + (y1 - y0) * v) },
                         inward: { u, _ in let a = ca + (cb - ca) * u; return [-cos(a), 0, sin(a)] })
                }
            }
            if cols == 2 { bars.tube([wallPoint((s + e) / 2, 0.7, inset: 0.02), wallPoint((s + e) / 2, 3.4, inset: 0.02)], radius: barR) }
            bars.tube((0...8).map { wallPoint(s + (e - s) * Float($0) / 8, 2.65, inset: 0.02) }, radius: barR)
        }

        // 2) 돔 유리: 갈빗대 28칸 × 링 사이 층. 아래 두 층은 가운데 세로 살과 가로 살로 4칸씩
        let tiers: [Float] = [0, 18, 36, 54, 70, 88.6].map { $0 * .pi / 180 }
        for k in 0..<count {
            let ka = Float(k) / Float(count) * 2 * .pi, kb = Float(k + 1) / Float(count) * 2 * .pi
            for t in 0..<(tiers.count - 1) {
                let p0 = tiers[t], p1 = tiers[t + 1]
                let split = t < 2
                let us: [(Float, Float)] = split ? [(0, 0.5), (0.5, 1)] : [(0, 1)]
                let vs: [(Float, Float)] = split ? [(0, 0.5), (0.5, 1)] : [(0, 1)]
                for (ua, ub) in us {
                    for (va, vb) in vs {
                        let ca = ka + (kb - ka) * ua, cb = ka + (kb - ka) * ub
                        let pa = p0 + (p1 - p0) * va, pb = p0 + (p1 - p0) * vb
                        pane(&glass, cols: 3, rows: 4, at: { u, v in domePoint(ca + (cb - ca) * u, pa + (pb - pa) * v) },
                             inward: { u, v in
                                 let a = ca + (cb - ca) * u, ph = pa + (pb - pa) * v
                                 let n = simd_normalize(SIMD2<Float>(cos(ph) / R, sin(ph) / domeH))
                                 return -simd_normalize(SIMD3<Float>(n.x * cos(a), n.y, -n.x * sin(a)))
                             })
                    }
                }
                if split {
                    let mid = (ka + kb) / 2
                    bars.tube((0...8).map { domePoint(mid, p0 + (p1 - p0) * Float($0) / 8, inset: 0.025) }, radius: barR)
                }
            }
        }
        for t in 0..<2 {                                   // 아래 두 층의 가운데 가로 살 (한 바퀴)
            let ph = (tiers[t] + tiers[t + 1]) / 2
            bars.tube((0...112).map { domePoint(Float($0) / 112 * 2 * .pi, ph, inset: 0.025) }, radius: barR)
        }

        // 3) 입구 통로 옆 유리 (x = ±0.95, 아치 사이 5칸, 높이 0.7~2.45): 칸마다 가로 살 하나
        let vw: Float = 0.95, z0: Float = 6.45, bay: Float = 0.64
        for sx in [Float(-1), 1] {
            for j in 0..<5 {
                let za = z0 + Float(j) * bay, zb = za + bay
                pane(&glass, cols: 1, rows: 2, at: { u, v in [sx * (vw - 0.002), 0.7 + 1.75 * v, za + (zb - za) * u] },
                     inward: { _, _ in [-sx, 0, 0] })
                bars.tube([[sx * (vw - 0.015), 1.575, za], [sx * (vw - 0.015), 1.575, zb]], radius: barR)
            }
        }

        for e in old { e.removeFromParent() }
        if let e = glass.entity(name: "GlassPane", material: material) { garden.addChild(e) }
        if let e = bars.entity(name: "GlassPaneBars", material: StructureMaterials.iron) { garden.addChild(e) }
    }

    /// 판유리: 가운데는 맑고, 아랫단·모서리에 옅은 성에. 따뜻한 실내 빛을 받아 성에가 은은히 밝아요
    static let material: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.roughness = .init(scale: 0.04); m.metallic = .init(scale: 0)
        m.specular = .init(scale: 0.6)
        m.clearcoat = .init(scale: 0.6); m.clearcoatRoughness = .init(scale: 0.03)
        m.faceCulling = .none
        if let tex = frostTextures {
            m.baseColor = .init(tint: .white, texture: .init(tex.color))
            m.emissiveColor = .init(color: UIColor(red: 1, green: 0.94, blue: 0.86, alpha: 1), texture: .init(tex.color))
            m.emissiveIntensity = 0.3
            m.blending = .transparent(opacity: .init(scale: 1, texture: .init(tex.opacity)))
        } else {
            m.baseColor = .init(tint: UIColor(white: 0, alpha: 1))
            m.blending = .transparent(opacity: .init(floatLiteral: 0.14))
        }
        return m
    }()

    /// 성에 무늬 (색, 불투명도). v = 0 이 칸 아래쪽
    static let frostTextures: (color: TextureResource, opacity: TextureResource)? = {
        let n = 256
        func hash(_ x: Int, _ y: Int) -> Float {
            var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
            h = (h ^ (h >> 13)) &* 1274126177
            return Float(h & 0xFFFF) / 65535
        }
        func noise(_ x: Float, _ y: Float) -> Float {
            let xi = Int(floor(x)), yi = Int(floor(y))
            let fx = x - floor(x), fy = y - floor(y)
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
            return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
        }
        func fbm(_ x: Float, _ y: Float) -> Float {
            var s: Float = 0, amp: Float = 0.5, f: Float = 1
            for _ in 0..<4 { s += amp * noise(x * f, y * f); amp *= 0.5; f *= 2.03 }
            return s / 0.9375
        }
        func smooth(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
            let t = max(0, min(1, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t)
        }
        var amount = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let u = (Float(x) + 0.5) / Float(n)
                let v = 1 - (Float(y) + 0.5) / Float(n)          // 그림 위쪽 줄 = 칸 위쪽
                let side = min(u, 1 - u)
                let line = 0.12 + 0.09 * (fbm(u * 5, 1.7) - 0.5) * 2   // 물결치는 성에 끝선
                var f = smooth(line + 0.05, line - 0.05, v)
                f = max(f, smooth(0.07, 0, side) * smooth(0.7, 0.08, v) * 0.75)       // 양옆으로 타고 올라가요
                f = max(f, smooth(0.03, 0, 1 - v) * 0.35)                            // 윗단은 아주 가늘게
                f = max(f, exp(-(u * u + v * v) / 0.018) * 0.9, exp(-((1 - u) * (1 - u) + v * v) / 0.018) * 0.9)
                f *= 0.5 + 0.5 * fbm(u * 26 + 3, v * 26 + 7)                         // 얼음 결정 결
                amount[y * n + x] = max(0, min(1, f))
            }
        }
        let frost = SIMD3<Float>(0.9, 0.93, 0.96)
        guard let colorImage = Images.makeImage(width: n, height: n, pixel: { x, y in frost * amount[y * n + x] }),
              let opacityImage = Images.makeImage(width: n, height: n, pixel: { x, y in SIMD3(repeating: 0.07 + 0.48 * amount[y * n + x]) }),
              let color = try? TextureResource(image: colorImage, withName: "FrostColor", options: .init(semantic: .color)),
              let opacity = try? TextureResource(image: opacityImage, withName: "FrostOpacity", options: .init(semantic: .raw))
        else { return nil }
        return (color, opacity)
    }()
}

// MARK: - 출입문 (입구 통로 바깥 끝): 흰 철제 틀의 유리 양여닫이문 + 위쪽 부채꼴 유리창 + 금색 손잡이
// 예전에는 입구 통로 끝이 낮은 벽과 통유리로 막혀 있었어요 (VestEndKnee, VestEndGlass → AssetSwap.json 에서 숨겨요)

@MainActor
enum EntranceDoor {
    static let z: Float = 9.65, half: Float = 0.95, top: Float = 2.45, rise: Float = 0.55

    static func build(in garden: Entity) {
        var frame = MeshBuilder(), glass = MeshBuilder(), brass = MeshBuilder()
        // 문틀: 양옆 기둥, 위 가로대
        for sx in [Float(-1), 1] { frame.box(center: [sx * (half - 0.04), top / 2, z], size: [0.08, top, 0.1]) }
        frame.box(center: [0, top + 0.04, z], size: [2 * half, 0.08, 0.1])
        // 문짝 두 개 (가운데에서 만나요)
        let inner = half - 0.08
        let stile: Float = 0.075, depth: Float = 0.045
        for side in [Float(-1), 1] {
            let xa = side < 0 ? -inner : 0.004, xb = side < 0 ? -0.004 : inner
            let mid = (xa + xb) / 2, w = xb - xa
            frame.box(center: [xa + stile / 2, 0.02 + 2.42 / 2, z], size: [stile, 2.42, depth])     // 문짝 높이 0.02~2.44
            frame.box(center: [xb - stile / 2, 0.02 + 2.42 / 2, z], size: [stile, 2.42, depth])
            let gx0 = xa + stile, gx1 = xb - stile, gw = gx1 - gx0
            frame.box(center: [mid, 0.13, z], size: [gw, 0.22, depth])              // 아래 가로대 (발판)
            frame.box(center: [mid, 0.99, z], size: [gw, 0.08, depth])              // 가운데 가로대
            frame.box(center: [mid, 2.395, z], size: [gw, 0.09, depth])             // 위 가로대
            frame.box(center: [mid, 0.595, z], size: [gw, 0.71, 0.02])              // 아래 막힌 판
            for dz in [Float(-1), 1] {                                               // 판 테두리 몰딩
                frame.box(center: [mid, 0.595, z + dz * 0.012], size: [gw - 0.08, 0.63, 0.006])
            }
            // 위쪽 유리: 2열 × 3행 작은 창, 가는 살
            let gy0: Float = 1.03, gy1: Float = 2.35
            for c in 0..<2 {
                for r in 0..<3 {
                    let x0 = gx0 + gw * Float(c) / 2, x1 = gx0 + gw * Float(c + 1) / 2
                    let y0 = gy0 + (gy1 - gy0) * Float(r) / 3, y1 = gy0 + (gy1 - gy0) * Float(r + 1) / 3
                    glass.quad([x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z], normal: [0, 0, -1])
                }
            }
            frame.box(center: [gx0 + gw / 2, (gy0 + gy1) / 2, z], size: [0.024, gy1 - gy0, 0.03])
            for r in 1..<3 {
                frame.box(center: [mid, gy0 + (gy1 - gy0) * Float(r) / 3, z], size: [gw, 0.024, 0.03])
            }
            // 금색 손잡이: 문이 만나는 쪽 기둥에 세로로, 안팎 모두
            let hx = side * (0.004 + stile / 2)
            for dz in [Float(-1), 1] {
                let zz = z + dz * (depth / 2 + 0.045)
                brass.tube([[hx, 0.86, zz], [hx, 1.26, zz]], radius: 0.012, sides: 10)
                for hy in [Float(0.9), 1.22] {
                    brass.tube([[hx, hy, z + dz * depth / 2], [hx, hy, zz]], radius: 0.008, sides: 8)
                }
            }
        }
        // 문지방: 금색 띠
        brass.box(center: [0, 0.025, z], size: [2 * inner, 0.01, 0.1])
        // 위쪽 부채꼴 유리창: 가로대 위에서 통로 아치까지, 가운데에서 퍼지는 살 5개
        let base: Float = top + 0.08
        let arch = (0...24).map { k -> SIMD3<Float> in
            let t = Float.pi * Float(k) / 24
            return [-half * cos(t), max(base, top + rise * sin(t)), z]
        }
        let center = SIMD3<Float>(0, base, z)
        for (p, q) in zip(arch, arch.dropFirst()) {
            func uvOf(_ v: SIMD3<Float>) -> SIMD2<Float> { [(v.x + half) / (2 * half), (v.y - base) / (top + rise - base)] }
            glass.quad(center, q, p, center, normal: [0, 0, -1], uv: (uvOf(center), uvOf(q), uvOf(p), uvOf(center)))
        }
        for k in 1...5 {
            let t = Float.pi * Float(k) / 6
            let end = SIMD3<Float>(-half * cos(t), top + rise * sin(t), z)
            frame.tube([center, end], radius: 0.012)
        }
        frame.box(center: [0, base + 0.03, z], size: [0.16, 0.06, 0.03])               // 부채 중심의 반원 장식 자리

        var gold = PhysicallyBasedMaterial()
        gold.baseColor = .init(tint: UIColor(red: 0.86, green: 0.68, blue: 0.38, alpha: 1))
        gold.metallic = .init(scale: 1); gold.roughness = .init(scale: 0.22)
        gold.faceCulling = .none
        if let e = frame.entity(name: "EntranceDoorFrame", material: StructureMaterials.iron) { garden.addChild(e) }
        if let e = glass.entity(name: "DoorGlass", material: GlassPanes.material) { garden.addChild(e) }
        if let e = brass.entity(name: "EntranceDoorBrass", material: gold) { garden.addChild(e) }
    }
}
