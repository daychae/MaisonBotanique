//
//  StudioLily.swift
//  프로토타입 v1: 뮤트톤 스튜디오 배경 + 보석 박힌 흰 백합 한 송이
//
//  이 파일 하나에 배경, 조명, 꽃, 보석을 만드는 코드가 다 들어 있어요.
//  외부 3D 파일이나 이미지 없이 코드로만 만듭니다. (visionOS 2 이상)
//

import Foundation
import CoreGraphics
import ImageIO
import simd
import UIKit
import SwiftUI
import RealityKit

// MARK: - 여기 숫자만 바꿔도 분위기가 바뀌어요

enum StudioLilySettings {
    /// 어떤 장면을 띄울지: .conservatory = 돔 유리 온실 가든, .studio = 예전 스튜디오 + 꽃다발
    static let sceneMode: SceneMode = .conservatory
    /// 꽃 전체 크기 배율 (1.0 = 실제 백합에 가까운 크기, 2.5 = 2.5배)
    static let flowerScale: Float = 1.5
    /// 꽃 위치 (미터). x: 좌우, y: 높이(발바닥 기준), z: 앞뒤(마이너스가 앞쪽)
    static let flowerPosition: SIMD3<Float> = [0, 1.25, -1.2]
    /// 꽃을 보는 사람 쪽으로 기울이는 각도 (라디안, 0.3 ≈ 17도)
    static let flowerTilt: Float = 0.3
    /// 받침대 높이 (미터)
    static let plinthHeight: Float = 0.75
    /// 꽃잎 투명도 (1.0 = 불투명, 0.9 = 살짝 비침)
    static let petalOpacity: Float = 0.93
    /// 꽃잎 연두빛이 꽃잎 끝에 보이면 true 로 바꾸세요 (원래는 꽃 안쪽에 있어야 함)
    static let flipPetalTexture = true
    /// true: 블렌더에서 만든 GemLily.usdz 사용, false: 코드로 만든 백합 사용
    static let useBlenderModel = true
    /// 꽃꽂이에 꽂을 개수 (꽃, 봉오리, 잎 포함. 최대 bouquetHeads 개수)
    static let bouquetCount = 19
    /// 꽃다발 퍼짐 정도 (1.0 기본, 작을수록 촘촘)
    static let bouquetSpread: Float = 1.0
    /// 꽃이 보는 사람 쪽으로 고개 돌리는 정도 (0 = 줄기 방향 그대로)
    static let bouquetFaceViewer: Float = 0.8
    /// 화병 높이 (미터)
    static let vaseHeight: Float = 0.24
    /// 꽃잎 하나당 보석 개수
    static let gemsPerPetal = 9

    /// 배경색: 수평선 쪽 크림, 위아래 쪽 그레이지
    static let horizonColor: SIMD3<Float> = [0.93, 0.90, 0.85]
    static let edgeColor: SIMD3<Float> = [0.74, 0.71, 0.67]
    /// 온실 분수 수반의 물 높이 (발바닥 기준, 미터). 물줄기가 여기서 사라져요
    static let fountainPoolY: Float = 0.53

    /// 온실 반사 환경 밝기 (2의 거듭제곱: 0 = 그대로, 1 = 2배). 낮출수록 그림자가 진해져요
    static let environmentExposure: Float = 0.9
    /// 온실 햇빛 세기 (lux). 하늘빛 대비 해가 셀수록 그림자와 하이라이트가 또렷해요
    static let sunIntensity: Float = 3600
    /// true: 블렌더에서 그림자를 구워 넣은 바닥·화단·벽(ConservatoryBaked.usdz)을 써요
    static let useBakedLighting = !ChristmasSettings.enabled   // 구운 그림자는 낮 햇빛 기준이라 크리스마스 밤에는 꺼요
}

enum SceneMode { case studio, conservatory }

// MARK: - 장면 조립

@MainActor
enum StudioLilyScene {

    static func build() async -> Entity {
        if StudioLilySettings.sceneMode == .conservatory, let garden = await buildConservatory() {
            return garden
        }
        return await buildStudio()
    }

    // MARK: 돔 유리 온실 가든

    /// 블렌더에서 내보낸 Conservatory.usdz(건물, 분수, 벤치, 화단)를 불러오고,
    /// ConservatoryFocal.json 에 적힌 자리에 탭해서 크게 볼 수 있는 포인트 꽃들을 심어요.
    static func buildConservatory() async -> Entity? {
        guard let house = try? await Entity(named: "Conservatory", in: .main),
              let url = Bundle.main.url(forResource: "ConservatoryFocal", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let spec = try? JSONDecoder().decode(FocalSpec.self, from: data)
        else { return nil }

        let root = Entity()
        root.name = "ConservatoryRoot"

        // 블렌더 카메라 자리가 내 발밑(원점)에 오도록 온실 전체를 옮겨요
        let garden = Entity()
        garden.name = "Garden"
        garden.position = -v3(spec.viewer)
        root.addChild(garden)
        garden.addChild(house)
        await swapInBakedLighting(house: house, garden: garden)
        // 하늘도 정원과 함께 커지도록 정원 안에 넣어요 (작아졌을 때 하늘이 건물 안으로 들어오지 않게)
        if let sky = await makeSky() {
            sky.position = v3(spec.viewer)
            garden.addChild(sky)
        }

        var templates: [String: Entity] = [:]
        let names = Array(Set(spec.flowers.map(\.model)).union(bouquetHeads.map(\.model)))
        // Tripo로 만든 사실적인 꽃이 있으면 같은 크기로 바꿔 써요 (백합, 난초, 안스리움)
        // 크리스마스 모드에서는 보석·실크 꽃 대신 실제 꽃으로 (판타지 요소 제거)
        let realOf = ["Lily": "Tripo_Lily", "Orchid": "Tripo_Orchid", "Anthurium": "Tripo_Anthurium",
                      "Bud": "Tripo_Hellebore", "Silk": "Tripo_Poinsettia", "Glass": "Tripo_Lily", "Gem": "Tripo_Lily"]
        func real(_ name: String) -> String? { realOf.first { name.hasPrefix($0.key) }?.value }
        // 실행을 빠르게: 원래 꽃과 Tripo 꽃을 한꺼번에 불러오고, 같은 Tripo 꽃은 한 번만 불러와요
        // 원래 꽃은 크기만 재고 버리므로, 미리 잰 높이(미터)가 있으면 아예 불러오지 않아요 (메모리·시간 절약)
        let knownHeight: [String: Float] = [
            "Anthurium_Burgundy": 0.078900, "Anthurium_Coral": 0.078863, "Anthurium_Pink": 0.078972,
            "Bud_Cream": 0.075, "Bud_Pink": 0.075, "Lily_White": 0.1105,
            "Orchid_Lilac": 0.03565, "Orchid_White": 0.03565, "Silk_Peony": 0.114898, "Silk_Ranunculus": 0.084441]
        let skipOriginal = Set(names.filter { knownHeight[$0] != nil && real($0) != nil })
        let files = Set(names).subtracting(skipOriginal).union(names.compactMap(real))
        // 한꺼번에 불러오면 순간적으로 메모리와 처리량이 치솟아요 → 하나씩 차례로 불러와요
        var loaded: [String: Entity] = [:]
        for file in files.sorted() {
            if let e = try? await Entity(named: Perf.asset(file), in: .main) { loaded[file] = e }
        }
        for name in skipOriginal {
            guard let r = real(name), let tripoSource = loaded[r], let target = knownHeight[name] else { continue }
            let tripo = tripoSource.clone(recursive: true)
            let h = tripo.visualBounds(relativeTo: tripo).extents.y
            let holder = Entity()
            holder.name = name
            if h > 0 { tripo.scale = SIMD3(repeating: target / h) }
            holder.addChild(tripo)
            templates[name] = holder
        }
        for name in names where !skipOriginal.contains(name) {
            guard let model = loaded[name] else { continue }
            if name.hasPrefix("Glass") { makeGlass(model) }
            templates[name] = model
            if let r = real(name), let tripoSource = loaded[r] {
                let tripo = tripoSource.clone(recursive: true)
                let target = model.visualBounds(relativeTo: model).extents.y
                let h = tripo.visualBounds(relativeTo: tripo).extents.y
                let holder = Entity()
                holder.name = name
                if h > 0 { tripo.scale = SIMD3(repeating: target / h) }
                holder.addChild(tripo)
                templates[name] = holder
            }
        }
        // 크기만 재고 쓰지 않는 원래 꽃·Tripo 원본은 바로 놓아 메모리를 비워요
        loaded.removeAll()
        let fallback = await makeLily()

        // 화단에서 솟은 포인트 꽃 (줄기 + 꽃머리)
        var mothChapters = Set<String>()
        for (index, f) in spec.flowers.enumerated() {
            // 가벼운 설정(구형 기기): 화단의 포인트 꽃은 하나 걸러 하나만 심어요
            if Perf.lite, index % 2 == 1 { continue }
            let head = v3(f.position), start = v3(f.stemStart)
            // 줄기 밑동을 축으로 줄기와 꽃을 한 묶음으로 (숨은 꽃은 이 축을 중심으로 흔들려요)
            let pivot = Entity()
            pivot.name = "FlowerPivot"
            pivot.position = start
            garden.addChild(pivot)
            let flower = (templates[f.model] ?? fallback).clone(recursive: true)
            flower.name = f.model
            flower.position = head - start
            flower.scale = SIMD3(repeating: f.scale)
            flower.orientation = orientation(facing: v3(f.facing), up: v3(f.up))
            pivot.addChild(flower)
            attachStem(from: .zero, to: flower, in: pivot, radius: f.role == "hero" ? 0.007 : 0.006)
            if f.role == "hidden" { Sway.add(pivot: pivot, flower: flower) }
            // 벌새와 나비가 찾아갈 수 있는 꽃으로 등록
            let spot = Flight.add(flower: flower, pivot: pivot)
            // 첫 벌새는 한낮 화단 대표 꽃 앞에서 시작
            if f.role == "hero", f.chapter == Hummingbird.chapter { Hummingbird.home = spot }
            // 나비 몇 마리는 아침·오후·해질녘 화단의 첫 숨은 꽃에 앉은 채로 시작
            if f.role == "hidden", let ch = f.chapter, ["morning", "afternoon", "dusk"].contains(ch), !mothChapters.contains(ch) {
                mothChapters.insert(ch)
                Moths.startSpots.append(spot)
            }
        }

        // 벌새와 나비를 정원에 풀어요 (꽃 사이를 자유롭게 날아다녀요)
        Flight.garden = garden
        // 크리스마스 밤에는 벌새와 나비가 날지 않아요 (한겨울 밤 실내에는 없으니까요)
        if !ChristmasSettings.enabled {
            Hummingbird.spawn(in: garden)
            await Moths.spawn(in: garden)
        }

        // 벤치 위 꽃다발
        let bench = Entity()
        bench.name = "BenchBouquet"
        bench.position = v3(spec.bouquet.position)
        bench.orientation = simd_quatf(angle: spec.bouquet.yaw, axis: [0, 1, 0])
        bench.scale = SIMD3(repeating: spec.bouquet.scale)
        garden.addChild(bench)
        // 가벼운 설정(구형 기기): 작은 꽃다발 하나가 삼각형 15만 개라서 놓지 않아요
        if !Perf.lite { addArrangement(to: bench, base: .zero, templates: templates, fallback: fallback) }

        // 빈 벤치: 분수 둘레 벽돌길(오른쪽 앞)에서 분수를 바라봐요
        let emptyBench = EmptyBench.make()
        emptyBench.position = [1.52, 0, 1.52]
        emptyBench.orientation = simd_quatf(angle: -0.75 * .pi, axis: [0, 1, 0])
        garden.addChild(emptyBench)

        // 분수: 물줄기 + 넘쳐흐르는 물 + 물보라 + 물소리 (블렌더 분수 중심이 온실 원점)
        await addFountainWater(to: garden)

        await addDaylight(to: root, target: garden.position)
        await Christmas.apply(root: root, garden: garden)
        return root
    }

    static func v3(_ a: [Float]) -> SIMD3<Float> { SIMD3<Float>(a[0], a[1], a[2]) }

    // MARK: 분수의 물 (코드로 만들어서 3D 파일 크기는 그대로)

    static func addFountainWater(to garden: Entity) async {
        let water = Entity()
        water.name = "FountainWater"
        garden.addChild(water)

        // 블렌더에서 만든 반투명 원뿔(임시 물 모양)은 숨겨요
        for name in ["WaterCurtain", "TopSpray"] {
            while let old = garden.findEntity(named: name) { old.removeFromParent() }
        }
        water.addChild(FountainFlow.makeLight())
        // 수반과 윗접시의 물 표면 (블렌더 물은 돌 바닥 아래에 묻혀 있어서 코드로 다시 깔아요). 잔물결이 천천히 일렁여요
        water.addChild(await PoolWater.make())
        water.addChild(await PoolWater.make(radius: 0.7, y: FountainFlow.bowlWaterY, name: "BowlWaterSurface", ripples: 2.6))

        // 물: 윗접시 둘레에서 넘쳐 흐르는 얇은 물막과 수반의 거품 고리
        water.addChild(await FountainFlow.makeSheets())
        // 물방울 수천 개 (꼭지에서 솟는 물 → 윗접시 → 물막 위로 떨어지는 굵은 물방울 → 수반의 물보라)
        water.addChild(FountainFlow.makeWater())

        // 물소리: 분수 위치에서 나는 공간 오디오 (가까이 가면 커져요)
        if let sound = try? await AudioFileResource(named: "FountainLoop.wav",
                                                     configuration: .init(loadingStrategy: .stream, shouldLoop: true)) {
            let speaker = Entity()
            speaker.name = "FountainSound"
            speaker.position = [0, 1.0, 0]
            speaker.components.set(SpatialAudioComponent(gain: 0, distanceAttenuation: .rolloff(factor: 0.5)))   // 멀리서도 들리게 천천히 작아져요
            water.addChild(speaker)
            Soundscape.pending.append((speaker, sound, false))
        }
    }


    // MARK: 스튜디오 (예전 장면)

    static func buildStudio() async -> Entity {
        let s = StudioLilySettings.self
        let root = Entity()
        root.name = "StudioLilyRoot"

        // 1) 둘러싼 배경 (안쪽에서 보이는 큰 구)
        if let backdrop = await makeBackdrop() {
            root.addChild(backdrop)
        }

        // 2) 바닥과 받침대
        root.addChild(makeFloor())
        root.addChild(makePlinth(z: s.flowerPosition.z))

        // 3) 블렌더에서 만든 꽃 모델들 불러오기 (없으면 코드로 만든 백합으로 대체)
        var templates: [String: Entity] = [:]
        if StudioLilySettings.useBlenderModel {
            for name in Set(bouquetHeads.map(\.model)) {
                if let model = try? await Entity(named: name, in: .main) {
                    templates[name] = model
                }
            }
        }
        let fallback = await makeLily()

        // 4) 화병 + 꽃꽂이
        addArrangement(to: root, templates: templates, fallback: fallback)

        // 5) 스튜디오 조명
        await addStudioLighting(to: root)

        return root
    }

    // MARK: 꽃꽂이 (화병 하나에 여러 송이)

    /// 꽃다발 구성: 어떤 꽃(USDZ 파일 이름)을 화병 입구 기준 어디에 둘지
    /// 위치: x 좌우, y 위, z 앞쪽이 +. 레퍼런스 포스터처럼 부채꼴로 겹치게 손으로 배치
    /// face: 보는 사람 쪽으로 고개 돌리는 정도 (nil이면 bouquetFaceViewer 사용)
    struct BouquetHead {
        let model: String; let offset: SIMD3<Float>; let scale: Float; var face: Float? = nil
    }
    static let bouquetHeads: [BouquetHead] = [
        // 뒷줄: 가장 높은 꽃들
        .init(model: "Anthurium_Pink",     offset: [ 0.00, 0.58, -0.06], scale: 1.10),
        .init(model: "Anthurium_Burgundy", offset: [-0.18, 0.50, -0.04], scale: 1.05),
        .init(model: "Lily_White",         offset: [ 0.19, 0.52, -0.05], scale: 0.85),
        .init(model: "Orchid_Lilac",       offset: [-0.32, 0.38, -0.02], scale: 1.00),
        .init(model: "Anthurium_Coral",    offset: [ 0.32, 0.36, -0.03], scale: 1.00),
        // 가운데 줄
        .init(model: "Orchid_White",       offset: [-0.09, 0.40,  0.04], scale: 1.10),
        .init(model: "Anthurium_Pink",     offset: [ 0.13, 0.40,  0.04], scale: 1.00),
        .init(model: "Lily_White",         offset: [-0.22, 0.26,  0.06], scale: 0.80),
        .init(model: "Anthurium_Burgundy", offset: [ 0.24, 0.24,  0.07], scale: 0.95),
        // 앞줄: 화병 입구 가까이 낮게
        .init(model: "Orchid_Lilac",       offset: [ 0.03, 0.24,  0.12], scale: 1.05),
        .init(model: "Orchid_White",       offset: [ 0.15, 0.14,  0.14], scale: 0.95),
        .init(model: "Anthurium_Coral",    offset: [-0.10, 0.14,  0.13], scale: 1.00),
        // 꽃봉오리: 위로 삐죽 솟게 (face 작게)
        .init(model: "Bud_Pink",           offset: [-0.06, 0.72, -0.08], scale: 1.30, face: 0.1),
        .init(model: "Bud_Cream",          offset: [ 0.28, 0.64, -0.08], scale: 1.30, face: 0.1),
        .init(model: "Bud_Cream",          offset: [-0.38, 0.54, -0.06], scale: 1.20, face: 0.1),
        // 안스리움 잎: 아래쪽과 뒤에서 빈 곳 채우기
        .init(model: "Leaf_Anthurium",     offset: [-0.30, 0.16, -0.06], scale: 0.70, face: 0.9),
        .init(model: "Leaf_Anthurium",     offset: [ 0.32, 0.14, -0.07], scale: 0.70, face: 0.9),
        .init(model: "Leaf_Anthurium",     offset: [-0.10, 0.32, -0.14], scale: 0.75, face: 1.2),
        .init(model: "Leaf_Anthurium",     offset: [ 0.18, 0.05,  0.06], scale: 0.55, face: 0.9),
    ]

    static func addArrangement(to root: Entity, base baseOverride: SIMD3<Float>? = nil,
                               templates: [String: Entity], fallback: Entity) {
        let s = StudioLilySettings.self
        var random = SeededRandom(seed: 5)
        let base = baseOverride ?? SIMD3<Float>(s.flowerPosition.x, s.plinthHeight, s.flowerPosition.z)

        // 화병: 크림색 유광 도자기
        var vaseMat = PhysicallyBasedMaterial()
        vaseMat.baseColor = .init(tint: UIColor(red: 0.95, green: 0.93, blue: 0.89, alpha: 1))
        vaseMat.roughness = .init(scale: 0.25)
        vaseMat.metallic = .init(scale: 0)
        vaseMat.clearcoat = .init(scale: 1.0)
        let vaseHeight = s.vaseHeight
        let vase = ModelEntity(mesh: .generateCylinder(height: vaseHeight, radius: 0.075), materials: [vaseMat])
        vase.position = base + [0, vaseHeight / 2, 0]
        root.addChild(vase)

        let mouth = base + [0, vaseHeight - 0.02, 0]
        let count = min(s.bouquetCount, bouquetHeads.count)
        for i in 0..<count {
            let spec = bouquetHeads[i]
            let head = mouth + spec.offset * s.bouquetSpread
            // 줄기: 화병 입구 근처 한 점에서 꽃 머리까지
            let start = mouth + SIMD3<Float>((random.next() - 0.5) * 0.03, 0, (random.next() - 0.5) * 0.03)
            let delta = head - start
            let length = simd_length(delta)

            // 꽃 머리: 줄기 방향 + 보는 사람 쪽(+z)으로 얼굴을 돌리고, 꽃의 위쪽은 하늘을 향하게
            let facing = simd_normalize(delta / length + SIMD3<Float>(0, 0, spec.face ?? s.bouquetFaceViewer))
            let template = templates[spec.model] ?? fallback
            let flower = template.clone(recursive: true)
            flower.position = head
            flower.scale = SIMD3(repeating: s.flowerScale * spec.scale * (0.95 + random.next() * 0.1))
            let roll = (random.next() - 0.5) * 0.5
            flower.orientation = simd_quatf(angle: roll, axis: facing) * faceOrientation(facing: facing)
            flower.name = spec.model
            root.addChild(flower)
            attachStem(from: start, to: flower, in: root, radius: 0.005)
        }
    }

    // MARK: 줄기 (꽃 목까지 끊김 없이 이어지는 둥근 관)

    /// 꽃 모델 안의 목(Neck)이나 씨방(Ovary)을 찾아 줄기 끝을 거기에 정확히 맞춰요.
    /// 줄기는 아래에서 위로 살짝 휘며 점점 가늘어지고, 끝은 목 굵기와 같아서 이음매가 보이지 않아요.
    /// 유리 꽃: 블렌더에서 온 재질을 반투명 + 매끈한 유리로 맞춰요 (꽃잎 안쪽도 보이게 양면)
    static func makeGlass(_ entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { mat in
                guard var m = mat as? PhysicallyBasedMaterial else { return mat }
                if case .opaque = m.blending { m.blending = .transparent(opacity: .init(scale: 0.45)) }
                m.faceCulling = .none
                m.roughness = .init(scale: 0.06)
                m.clearcoat = .init(scale: 1.0)
                m.clearcoatRoughness = .init(scale: 0.02)
                return m
            }
            entity.components.set(model)
        }
        for child in entity.children { makeGlass(child) }
    }

    static func attachStem(from start: SIMD3<Float>, to flower: Entity, in parent: Entity, radius: Float) {
        let glass = flower.name.hasPrefix("Glass")
        let stemMaterial: RealityKit.Material = glass ? Materials.glassStem() : Materials.stem()
        var end = flower.position(relativeTo: parent)
        var tipRadius = radius * 0.8
        if let neck = findDescendant(of: flower, where: { $0.contains("Neck") || $0.contains("Ovary") }) {
            let b = neck.visualBounds(relativeTo: parent)
            if b.extents.x > 0 {
                end = b.center
                let e = b.extents
                tipRadius = max(min(e.x, min(e.y, e.z)) * 0.5, 0.002)
            }
        }
        let delta = end - start
        let length = simd_length(delta)
        guard length > 0.01 else { return }
        // 아래쪽은 곧게 서 있다가 꽃 쪽으로 부드럽게 휘어 들어가는 2차 곡선
        let control = start + SIMD3<Float>(0, length * 0.55, 0)
        let n = 24
        var pts: [SIMD3<Float>] = []
        for i in 0...n {
            let t = Float(i) / Float(n), u = 1 - t
            pts.append(u * u * start + 2 * u * t * control + t * t * end)
        }
        let bottom = max(radius, tipRadius * 1.15)
        guard let mesh = tubeMesh(pts, r0: bottom, r1: tipRadius) else { return }
        let stem = ModelEntity(mesh: mesh, materials: [stemMaterial])
        stem.name = "Stem"
        parent.addChild(stem)
        // 끝을 둥글게 막아서 목 안으로 자연스럽게 들어가게
        let cap = ModelEntity(mesh: .generateSphere(radius: tipRadius), materials: [stemMaterial])
        cap.position = end
        parent.addChild(cap)
    }

    static func findDescendant(of e: Entity, where match: (String) -> Bool) -> Entity? {
        for child in e.children {
            if match(child.name) { return child }
            if let found = findDescendant(of: child, where: match) { return found }
        }
        return nil
    }

    /// 점들을 따라가는 매끈한 관 (반지름 r0 → r1)
    static func tubeMesh(_ pts: [SIMD3<Float>], r0: Float, r1: Float, sides: Int = 12) -> MeshResource? {
        guard pts.count >= 2 else { return nil }
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
        var prevN: SIMD3<Float>?
        for (i, p) in pts.enumerated() {
            let a = pts[max(i - 1, 0)], b = pts[min(i + 1, pts.count - 1)]
            let t = simd_normalize(b - a)
            var nrm: SIMD3<Float>
            if let pn = prevN {
                nrm = pn - simd_dot(pn, t) * t          // 비틀림 없이 이어가기
            } else {
                nrm = abs(t.y) < 0.9 ? simd_cross(t, [0, 1, 0]) : simd_cross(t, [1, 0, 0])
            }
            nrm = simd_normalize(nrm); prevN = nrm
            let bin = simd_cross(t, nrm)
            let k = Float(i) / Float(pts.count - 1)
            let r = r0 + (r1 - r0) * k
            for j in 0..<sides {
                let ang = Float(j) / Float(sides) * 2 * .pi
                let dir = nrm * cos(ang) + bin * sin(ang)
                positions.append(p + dir * r)
                normals.append(dir)
            }
        }
        for i in 0..<(pts.count - 1) {
            for j in 0..<sides {
                let a = UInt32(i * sides + j), b = UInt32(i * sides + (j + 1) % sides)
                let c = a + UInt32(sides), d = b + UInt32(sides)
                indices += [a, c, b, b, c, d]
            }
        }
        var descriptor = MeshDescriptor(name: "stem")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// 모델의 +Y(꽃이 바라보는 방향)를 facing에, 모델의 -Z(블렌더에서 꽃의 위쪽)를 최대한 하늘 쪽에 맞추는 회전
    static func faceOrientation(facing f: SIMD3<Float>) -> simd_quatf {
        var up = SIMD3<Float>(0, 1, 0) - simd_dot(SIMD3<Float>(0, 1, 0), f) * f
        if simd_length(up) < 1e-3 { up = SIMD3<Float>(0, 0, -1) - simd_dot(SIMD3<Float>(0, 0, -1), f) * f }
        up = simd_normalize(up)
        let localZ = -up
        let localX = simd_normalize(simd_cross(f, localZ))
        return simd_quatf(simd_float3x3(columns: (localX, f, localZ)))
    }

    /// facing(꽃이 바라보는 방향)과 up(꽃의 위쪽)을 둘 다 지정하는 회전
    static func orientation(facing fIn: SIMD3<Float>, up upIn: SIMD3<Float>) -> simd_quatf {
        let f = simd_normalize(fIn)
        var up = upIn - simd_dot(upIn, f) * f
        if simd_length(up) < 1e-3 { return faceOrientation(facing: f) }
        up = simd_normalize(up)
        let localZ = -up
        let localX = simd_normalize(simd_cross(f, localZ))
        return simd_quatf(simd_float3x3(columns: (localX, f, localZ)))
    }

    // MARK: 구운 그림자 (바닥, 화단, 연석, 벽, 분수)

    /// ConservatoryBaked.usdz 에는 블렌더에서 햇빛 그림자와 AO를 텍스처에 구워 넣은 오브젝트만 들어 있어요
    /// (Blender/bake_conservatory.py). 온실에서 같은 이름의 메시를 빼고 구운 것으로 바꿔 끼워요.
    /// 파일이 없으면 아무것도 바꾸지 않아요.
    static func swapInBakedLighting(house: Entity, garden: Entity) async {
        guard StudioLilySettings.useBakedLighting,
              let baked = try? await Entity(named: "ConservatoryBaked", in: .main) else { return }
        var swapped = 0
        for mesh in modelEntities(in: baked) {
            guard let original = modelEntities(in: house).first(where: { $0.name == mesh.name }) else { continue }
            original.removeFromParent()
            swapped += 1
        }
        baked.name = "ConservatoryBaked"
        baked.transform = house.transform
        garden.addChild(baked)
        print("Baked lighting: swapped \(swapped) meshes")
    }

    static func modelEntities(in entity: Entity) -> [Entity] {
        var found: [Entity] = entity.components.has(ModelComponent.self) ? [entity] : []
        for child in entity.children { found += modelEntities(in: child) }
        return found
    }

    // MARK: 낮 하늘과 햇빛 (온실 장면)

    static func makeSky() async -> ModelEntity? {
        guard let image = Images.skyGradient(width: 1024, height: 512, sun: false),
              let texture = try? await TextureResource(image: image, options: .init(semantic: .color))
        else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        let sphere = ModelEntity(mesh: .generateSphere(radius: 40), materials: [material])
        sphere.name = "Sky"
        sphere.scale = [-1, 1, 1]
        return sphere
    }

    static func addDaylight(to root: Entity, target: SIMD3<Float>) async {
        // 반사와 전체 밝기: 블렌더에서 온실 안 관람자 자리에서 렌더한 360° HDR (ConservatoryEnv.exr)
        // → 유리·물·보석·꽃잎에 철골 돔과 화단이 비쳐요. 파일이 없으면 예전 하늘 그라데이션으로.
        if let image = loadHDR("ConservatoryEnv", ext: "exr"),
           let environment = try? await EnvironmentResource(equirectangular: image) {
            root.components.set(ImageBasedLightComponent(source: .single(environment),
                                                         intensityExponent: StudioLilySettings.environmentExposure))
            applyLightReceiver(root, light: root)
            lightRoot = root
        } else if let image = Images.skyGradient(width: 512, height: 256, sun: true),
           let environment = try? await EnvironmentResource(equirectangular: image) {
            root.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 1.4))
            applyLightReceiver(root, light: root)
            lightRoot = root
        }
        // 햇빛: 오른쪽 앞 높은 곳에서 비스듬히 (블렌더 프리뷰와 같은 방향), 유리 프레임 그림자
        let sun = Entity()
        sun.name = "Sun"
        var light = DirectionalLightComponent()
        light.intensity = StudioLilySettings.sunIntensity
        light.color = UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
        sun.components.set(light)
        sun.components.set(DirectionalLightComponent.Shadow(maximumDistance: 15, depthBias: 2))
        sun.look(at: target, from: target + SIMD3<Float>(3.35, 7.4, -5.8), relativeTo: nil)
        root.addChild(sun)
    }

    /// 번들의 HDR 이미지(EXR 등)를 밝기 범위를 자르지 않고 그대로 불러와요
    static func loadHDR(_ name: String, ext: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [kCGImageSourceShouldAllowFloat: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }

    // MARK: 배경

    static func makeBackdrop() async -> ModelEntity? {
        guard let image = Images.studioGradient(width: 1024, height: 512, withSoftboxes: false),
              let texture = try? await TextureResource(image: image, options: .init(semantic: .color))
        else { return nil }

        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))

        let sphere = ModelEntity(mesh: .generateSphere(radius: 40), materials: [material])
        sphere.name = "Backdrop"
        // x를 -1로 뒤집으면 구의 안쪽 면이 보여요 (우리가 구 안에 서 있으니까)
        sphere.scale = [-1, 1, 1]
        return sphere
    }

    static func makeFloor() -> ModelEntity {
        let c = StudioLilySettings.edgeColor
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        material.roughness = .init(scale: 0.95)
        material.metallic = .init(scale: 0)

        let floor = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 30), materials: [material])
        floor.name = "Floor"
        floor.position = [0, -0.01, 0]
        return floor
    }

    static func makePlinth(z: Float) -> ModelEntity {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(red: 0.90, green: 0.88, blue: 0.84, alpha: 1))
        material.roughness = .init(scale: 0.7)
        material.metallic = .init(scale: 0)

        let h = StudioLilySettings.plinthHeight
        let plinth = ModelEntity(mesh: .generateCylinder(height: h, radius: 0.22), materials: [material])
        plinth.name = "Plinth"
        plinth.position = [0, h / 2, z]
        return plinth
    }

    // MARK: 조명

    static func addStudioLighting(to root: Entity) async {
        // 반사용 환경 조명: 같은 그라데이션 + 밝은 소프트박스 3개
        // (보석과 꽃잎에 반짝이는 하이라이트가 생기게 하는 역할)
        if let image = Images.studioGradient(width: 512, height: 256, withSoftboxes: true),
           let environment = try? await EnvironmentResource(equirectangular: image) {
            root.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 0.8))
            applyLightReceiver(root, light: root)
            lightRoot = root
        }

        // 위쪽 비스듬한 키 라이트 + 그림자
        let key = Entity()
        key.name = "KeyLight"
        var light = DirectionalLightComponent()
        light.intensity = 1200
        key.components.set(light)
        key.components.set(DirectionalLightComponent.Shadow())
        key.look(at: StudioLilySettings.flowerPosition, from: [1.2, 3.2, 0.6], relativeTo: nil)
        root.addChild(key)
    }

    /// 하늘빛(IBL)을 가진 루트. 나중에 만들어지는 것(장식 등)도 여기 빛을 받게 해요
    static weak var lightRoot: Entity?
    /// 새로 만든 것에 하늘빛을 받게 해요 (안 하면 몰입 공간에서 까맣게 보여요)
    static func lit(_ entity: Entity) {
        guard let lightRoot else { return }
        applyLightReceiver(entity, light: lightRoot)
    }

    static func applyLightReceiver(_ entity: Entity, light: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
        }
        for child in entity.children {
            applyLightReceiver(child, light: light)
        }
    }

    // MARK: 백합

    static func makeLily() async -> Entity {
        let flower = Entity()
        flower.name = "GemLily"

        var petalMaterial = Materials.petal()
        if let image = Images.petalTexture(),
           let texture = try? await TextureResource(image: image, options: .init(semantic: .color)) {
            petalMaterial.baseColor = .init(tint: .white, texture: .init(texture))
        }

        let gems = GemKit()
        var random = SeededRandom(seed: 2026)

        // 바깥 꽃잎 3장 + 안쪽 꽃잎 3장 (백합은 꽃잎이 6장)
        let outer = PetalShape(length: 0.115, halfWidth: 0.024, startAngle: 1.25, endAngle: -0.50, cup: 0.35, ruffle: 0.00)
        let inner = PetalShape(length: 0.108, halfWidth: 0.031, startAngle: 1.32, endAngle: -0.38, cup: 0.45, ruffle: 0.05)

        for i in 0..<6 {
            let isInner = i % 2 == 1
            let shape = isInner ? inner : outer
            guard let mesh = try? shape.makeMesh() else { continue }

            let petal = ModelEntity(mesh: mesh, materials: [petalMaterial])
            petal.name = "Petal\(i)"
            let azimuth = Float(i) * (.pi / 3)
            petal.orientation = simd_quatf(angle: azimuth, axis: [0, 1, 0])
            petal.position = petal.orientation.act([0, isInner ? 0.002 : 0, 0.004])
            flower.addChild(petal)

            gems.decorate(petal: petal, shape: shape, count: StudioLilySettings.gemsPerPetal, random: &random)
        }

        // 꽃 중심 (씨방)
        let center = ModelEntity(mesh: .generateSphere(radius: 0.007), materials: [Materials.stem()])
        center.scale = [1, 1.4, 1]
        flower.addChild(center)

        // 수술 6개
        for i in 0..<6 {
            let azimuth = Float(i) * (.pi / 3) + .pi / 6
            let elevation: Float = 0.95
            let length: Float = 0.085
            let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))

            let filament = ModelEntity(mesh: .generateCylinder(height: length, radius: 0.0009), materials: [Materials.filament()])
            filament.orientation = simd_quatf(from: [0, 1, 0], to: direction)
            filament.position = direction * (length / 2)
            flower.addChild(filament)

            let anther = ModelEntity(mesh: .generateSphere(radius: 0.0032), materials: [Materials.anther()])
            anther.position = direction * length
            anther.orientation = simd_quatf(angle: azimuth, axis: [0, 1, 0])
            anther.scale = [2.0, 0.6, 0.6]
            flower.addChild(anther)
        }

        // 암술 1개
        let pistilLength: Float = 0.1
        let pistilDirection = normalize(SIMD3<Float>(0, 1, 0.12))
        let pistil = ModelEntity(mesh: .generateCylinder(height: pistilLength, radius: 0.0013), materials: [Materials.filament()])
        pistil.orientation = simd_quatf(from: [0, 1, 0], to: pistilDirection)
        pistil.position = pistilDirection * (pistilLength / 2)
        flower.addChild(pistil)

        let stigma = ModelEntity(mesh: .generateSphere(radius: 0.003), materials: [Materials.stem()])
        stigma.position = pistilDirection * pistilLength
        flower.addChild(stigma)

        return flower
    }
}

// MARK: - 꽃잎 모양 (코드로 만든 곡면)

@MainActor
struct PetalShape {
    var length: Float      // 꽃잎 길이
    var halfWidth: Float   // 가장 넓은 곳 폭의 절반
    var startAngle: Float  // 밑동에서 올라가는 각도 (라디안)
    var endAngle: Float    // 끝에서 젖혀지는 각도 (마이너스 = 바깥으로 말림)
    var cup: Float         // 가운데가 오목한 정도
    var ruffle: Float      // 가장자리 물결

    private func elevation(_ u: Float) -> Float {
        startAngle + (endAngle - startAngle) * pow(u, 1.6)
    }

    /// 꽃잎 중심선 위의 점, 진행 방향, 안쪽 방향
    func spine(_ u: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>) {
        let steps = 48
        let du = u / Float(steps)
        var p = SIMD3<Float>(0, 0, 0)
        for i in 0..<steps {
            let a = elevation((Float(i) + 0.5) * du)
            p += SIMD3<Float>(0, sin(a), cos(a)) * (length * du)
        }
        let a = elevation(u)
        return (p, SIMD3<Float>(0, cos(a), -sin(a)))
    }

    func width(_ u: Float) -> Float {
        halfWidth * pow(max(0, sin(.pi * pow(u, 0.75))), 0.85)
    }

    /// u: 밑동(0) → 끝(1), v: 왼쪽 가장자리(-1) → 오른쪽 가장자리(1)
    func point(u: Float, v: Float) -> SIMD3<Float> {
        let (p, n) = spine(u)
        let w = width(u)
        let cupOffset = cup * v * v * w
        let wave = ruffle * sin(u * 34) * pow(abs(v), 3) * w
        return p + SIMD3<Float>(1, 0, 0) * (v * w) + n * (cupOffset + wave)
    }

    /// 꽃 안쪽(위쪽)을 향하는 면 방향
    func normal(u: Float, v: Float) -> SIMD3<Float> {
        let e: Float = 0.002
        let uu = min(max(u, 0.01), 0.99)
        let dU = point(u: uu + e, v: v) - point(u: uu - e, v: v)
        let dV = point(u: uu, v: v + e) - point(u: uu, v: v - e)
        let n = cross(dU, dV)
        let len = simd_length(n)
        return len > 1e-9 ? n / len : spine(uu).normal
    }

    func makeMesh() throws -> MeshResource {
        let nu = 40, nv = 17
        let thickness: Float = 0.0006
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        // 앞면 + 뒷면 (두 겹으로 만들어서 양쪽 다 빛을 제대로 받게)
        for side in 0..<2 {
            for i in 0..<nu {
                let u = Float(i) / Float(nu - 1)
                for j in 0..<nv {
                    let v = Float(j) / Float(nv - 1) * 2 - 1
                    let n = normal(u: u, v: v)
                    let p = point(u: u, v: v)
                    positions.append(side == 0 ? p : p - n * thickness)
                    normals.append(side == 0 ? n : -n)
                    let tv = StudioLilySettings.flipPetalTexture ? 1 - u : u
                    uvs.append([v * 0.5 + 0.5, tv])
                }
            }
        }
        let backOffset = UInt32(nu * nv)
        for i in 0..<(nu - 1) {
            for j in 0..<(nv - 1) {
                let a = UInt32(i * nv + j), b = a + 1
                let c = UInt32((i + 1) * nv + j), d = c + 1
                indices += [a, c, b, b, c, d]
                indices += [a + backOffset, b + backOffset, c + backOffset,
                            b + backOffset, d + backOffset, c + backOffset]
            }
        }

        var descriptor = MeshDescriptor(name: "petal")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}

// MARK: - 보석 (라인스톤, 하트, 별, 진주, 금구슬)

@MainActor
final class GemKit {
    enum Kind { case rhinestone, heart, star, pearl, goldBead }

    let rhinestoneMesh: MeshResource?
    let heartMesh: MeshResource?
    let starMesh: MeshResource?
    let pearlMesh: MeshResource

    static let gemColors: [UIColor] = [
        UIColor(red: 1.00, green: 0.55, blue: 0.72, alpha: 1), // 핑크
        UIColor(red: 0.45, green: 0.88, blue: 0.95, alpha: 1), // 아쿠아
        UIColor(red: 0.72, green: 0.62, blue: 1.00, alpha: 1), // 라벤더
        UIColor(red: 1.00, green: 0.86, blue: 0.62, alpha: 1), // 샴페인
        UIColor(red: 0.97, green: 0.97, blue: 1.00, alpha: 1)  // 투명 크리스탈
    ]
    let gemMaterials: [PhysicallyBasedMaterial]
    let pearlMaterial: PhysicallyBasedMaterial
    let goldMaterial: PhysicallyBasedMaterial

    init() {
        pearlMesh = MeshResource.generateSphere(radius: 1)
        gemMaterials = GemKit.gemColors.map { Materials.gem($0) }
        pearlMaterial = Materials.pearl()
        goldMaterial = Materials.gold()

        // 둥근 라인스톤 (12각)
        let round = (0..<12).map { i -> SIMD2<Float> in
            let a = Float(i) / 12 * 2 * .pi
            return [cos(a), sin(a)]
        }
        rhinestoneMesh = try? GemKit.facetedMesh(outline: round, crown: 0.45, pavilion: 0.8)

        // 하트
        var heart: [SIMD2<Float>] = []
        for i in 0..<32 {
            let t = Float(i) / 32 * 2 * .pi
            let x = 16 * pow(sin(t), 3)
            let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
            heart.append([x / 17, (y + 2) / 17])
        }
        heartMesh = try? GemKit.facetedMesh(outline: heart, crown: 0.35, pavilion: 0.35)

        // 별 (5각)
        let star = (0..<10).map { i -> SIMD2<Float> in
            let a = Float(i) / 10 * 2 * .pi + .pi / 2
            let r: Float = i % 2 == 0 ? 1 : 0.45
            return [cos(a) * r, sin(a) * r]
        }
        starMesh = try? GemKit.facetedMesh(outline: star, crown: 0.3, pavilion: 0.3)
    }

    func decorate(petal: Entity, shape: PetalShape, count: Int, random: inout SeededRandom) {
        var placed: [(SIMD3<Float>, Float)] = []
        var attempts = 0
        while placed.count < count && attempts < 60 {
            attempts += 1
            let u = 0.18 + random.next() * 0.62
            let v = (random.next() * 2 - 1) * 0.7
            let roll = random.next()
            let kind: Kind
            switch roll {
            case ..<0.40: kind = .rhinestone
            case ..<0.60: kind = .pearl
            case ..<0.74: kind = .heart
            case ..<0.88: kind = .star
            default:      kind = .goldBead
            }
            let size: Float
            switch kind {
            case .rhinestone: size = 0.0032 + random.next() * 0.0022
            case .heart, .star: size = 0.0045 + random.next() * 0.0020
            case .pearl: size = 0.0024 + random.next() * 0.0018
            case .goldBead: size = 0.0016
            }

            let p = shape.point(u: u, v: v)
            if placed.contains(where: { simd_distance($0.0, p) < ($0.1 + size) * 1.15 }) { continue }
            placed.append((p, size))

            let n = shape.normal(u: u, v: v)
            let gem: ModelEntity
            switch kind {
            case .pearl:
                gem = ModelEntity(mesh: pearlMesh, materials: [pearlMaterial])
                gem.position = p + n * size * 0.55
            case .goldBead:
                gem = ModelEntity(mesh: pearlMesh, materials: [goldMaterial])
                gem.position = p + n * size * 0.55
            default:
                let mesh = (kind == .heart ? heartMesh : kind == .star ? starMesh : rhinestoneMesh) ?? pearlMesh
                let material = gemMaterials[Int(random.next() * Float(gemMaterials.count)) % gemMaterials.count]
                gem = ModelEntity(mesh: mesh, materials: [material])
                gem.position = p + n * size * 0.15
                gem.orientation = simd_quatf(from: [0, 0, 1], to: n)
                    * simd_quatf(angle: random.next() * 2 * .pi, axis: [0, 0, 1])
            }
            gem.scale = SIMD3(repeating: size)
            petal.addChild(gem)
        }
    }

    /// 윤곽선을 받아서 위아래로 깎은 면이 있는 보석 메시를 만들어요 (각 면이 따로 빛을 반사)
    static func facetedMesh(outline: [SIMD2<Float>], crown: Float, pavilion: Float) throws -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        func addTriangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, facingUp: Bool) {
            var n = cross(b - a, c - a)
            let len = simd_length(n)
            guard len > 1e-9 else { return }
            n /= len
            var p2 = b, p3 = c
            if (n.z < 0) == facingUp { n = -n; swap(&p2, &p3) }
            let base = UInt32(positions.count)
            positions += [a, p2, p3]
            normals += [n, n, n]
            indices += [base, base + 1, base + 2]
        }

        let count = outline.count
        let girdle = outline.map { SIMD3<Float>($0.x, $0.y, 0) }
        let tableRing = outline.map { SIMD3<Float>($0.x * 0.55, $0.y * 0.55, crown * 0.75) }
        let top = SIMD3<Float>(0, 0, crown)
        let bottom = SIMD3<Float>(0, 0, -pavilion)

        for i in 0..<count {
            let j = (i + 1) % count
            // 윗부분: 거들 → 테이블 링
            addTriangle(girdle[i], girdle[j], tableRing[i], facingUp: true)
            addTriangle(girdle[j], tableRing[j], tableRing[i], facingUp: true)
            // 맨 위 꼭짓점
            addTriangle(tableRing[i], tableRing[j], top, facingUp: true)
            // 아랫부분 (꽃잎 속에 살짝 묻힘)
            addTriangle(girdle[i], girdle[j], bottom, facingUp: false)
        }

        var descriptor = MeshDescriptor(name: "gem")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}

// MARK: - 재질

@MainActor
enum Materials {
    static func petal() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1))
        m.roughness = .init(scale: 0.30)
        m.metallic = .init(scale: 0)
        m.clearcoat = .init(scale: 0.8)          // 유광 코팅 느낌
        m.clearcoatRoughness = .init(scale: 0.08)
        m.sheen = PhysicallyBasedMaterial.SheenColor(tint: UIColor(red: 1.0, green: 0.94, blue: 0.95, alpha: 1)) // 새틴 같은 결
        m.faceCulling = .none
        let opacity = StudioLilySettings.petalOpacity
        if opacity < 1 {
            m.blending = .transparent(opacity: .init(scale: opacity))
        }
        return m
    }

    static func gem(_ color: UIColor) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.roughness = .init(scale: 0.02)
        m.metallic = .init(scale: 0)
        m.clearcoat = .init(scale: 1.0)
        m.clearcoatRoughness = .init(scale: 0.0)
        m.blending = .transparent(opacity: .init(scale: 0.78))
        m.faceCulling = .none
        return m
    }

    static func pearl() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.97, green: 0.94, blue: 0.89, alpha: 1))
        m.roughness = .init(scale: 0.18)
        m.metallic = .init(scale: 0.1)
        m.clearcoat = .init(scale: 1.0)
        m.clearcoatRoughness = .init(scale: 0.1)
        m.sheen = PhysicallyBasedMaterial.SheenColor(tint: UIColor(red: 1.0, green: 0.85, blue: 0.92, alpha: 1))
        return m
    }

    static func gold() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 1.0, green: 0.78, blue: 0.38, alpha: 1))
        m.roughness = .init(scale: 0.18)
        m.metallic = .init(scale: 1.0)
        return m
    }

    static func stem() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.55, green: 0.66, blue: 0.42, alpha: 1))
        m.roughness = .init(scale: 0.5)
        m.metallic = .init(scale: 0)
        return m
    }

    /// 유리 꽃의 줄기: 연두빛 유리
    static func glassStem() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.42, green: 0.62, blue: 0.38, alpha: 1))
        m.roughness = .init(scale: 0.05)
        m.metallic = .init(scale: 0)
        m.clearcoat = .init(scale: 1.0)
        m.clearcoatRoughness = .init(scale: 0.02)
        m.blending = .transparent(opacity: .init(scale: 0.75))
        return m
    }

    static func filament() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.90, green: 0.93, blue: 0.82, alpha: 1))
        m.roughness = .init(scale: 0.45)
        m.metallic = .init(scale: 0)
        return m
    }

    static func anther() -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.86, green: 0.64, blue: 0.30, alpha: 1))
        m.roughness = .init(scale: 0.35)
        m.metallic = .init(scale: 0.3)
        return m
    }
}

// MARK: - 코드로 그리는 이미지 (배경 그라데이션, 꽃잎 결)

@MainActor
enum Images {
    static func makeImage(width: Int, height: Int, pixel: (Int, Int) -> SIMD3<Float>) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let c = pixel(x, y)
                let i = (y * width + x) * 4
                bytes[i]     = UInt8(max(0, min(255, c.x * 255)))
                bytes[i + 1] = UInt8(max(0, min(255, c.y * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, c.z * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// 낮 하늘: 위는 맑은 하늘색, 수평선은 따뜻한 흰색, 아래는 부드러운 초록 (sun: 반사용 해 추가)
    static func skyGradient(width: Int, height: Int, sun: Bool) -> CGImage? {
        let top = SIMD3<Float>(0.66, 0.80, 0.94)
        let horizon = SIMD3<Float>(0.97, 0.96, 0.92)
        let ground = SIMD3<Float>(0.60, 0.68, 0.50)
        let sunUV = SIMD2<Float>(0.62, 0.25)
        return makeImage(width: width, height: height) { x, y in
            let t = Float(y) / Float(height - 1)          // 0 = 맨 위, 0.5 = 수평선
            var c: SIMD3<Float>
            if t < 0.5 {
                let k = pow(t / 0.5, 1.8)
                c = top + (horizon - top) * k
            } else {
                let k = min(1, (t - 0.5) / 0.12)
                c = horizon + (ground - horizon) * k
            }
            if sun {
                let d = simd_length((SIMD2<Float>(Float(x) / Float(width), t) - sunUV) * SIMD2<Float>(2, 1))
                c += (SIMD3<Float>(repeating: 1) - c) * max(0, 1 - d / 0.05)
            }
            return c
        }
    }

    /// 물줄기 무늬: 흐름 방향으로 밝은 물결과 옅은 틈이 번갈아 (회색 = 불투명도)
    /// 물 표면 잔물결 노멀맵 (가장자리가 이어지는 타일): 여러 방향의 작은 물결을 겹쳐요
    static func rippleNormal(size: Int) -> CGImage? {
        var random = SeededRandom(seed: 31)
        var waves: [(kx: Float, ky: Float, ph: Float)] = []
        while waves.count < 16 {
            let kx = Float(Int(random.next() * 11) - 5), ky = Float(Int(random.next() * 11) - 5)
            if kx == 0 && ky == 0 { continue }
            waves.append((kx, ky, random.next() * 2 * .pi))
        }
        let n = Float(size)
        return makeImage(width: size, height: size) { x, y in
            var gx: Float = 0, gy: Float = 0
            for w in waves {
                let k = (w.kx * w.kx + w.ky * w.ky).squareRoot()
                let c = cos(2 * .pi * (w.kx * Float(x) + w.ky * Float(y)) / n + w.ph) / k
                gx += w.kx * c; gy += w.ky * c
            }
            let nrm = simd_normalize(SIMD3<Float>(-0.07 * gx, -0.07 * gy, 1))
            return nrm * 0.5 + 0.5
        }
    }

    /// 넘쳐 흐르는 물의 무늬: 가로로는 굵고 가는 여러 물줄기와 그 사이 빈틈, 세로로는 길게 이어지다 끊어지는 물
    static func curtainStreaks(width w: Int, height h: Int) -> CGImage? {
        var random = SeededRandom(seed: 57)
        // 가로: 넘치는 물은 고른 막이 아니라 테두리의 낮은 곳마다 여러 줄기로 갈라져 떨어져요 (줄기 2~8텍셀, 사이 빈틈 2~10텍셀)
        var stream = [Int](repeating: -1, count: w), weight = [Float](repeating: 0, count: w)
        var x = 0, id = 0
        while x < w {
            let width = 2 + Int(random.next() * 7), gap = 2 + Int(random.next() * 9)
            let level = 0.55 + 0.45 * random.next()
            for k in 0..<width where x + k < w {
                stream[x + k] = id
                weight[x + k] = level * sin(.pi * (Float(k) + 0.5) / Float(width)) * (0.85 + 0.15 * random.next())
            }
            x += width + gap; id += 1
        }
        // 세로: 줄기마다 길게 이어지다 가끔 끊어지는 물 (위아래로 이어져 반복돼요)
        var pattern = [[Float]](repeating: [Float](repeating: 0.08, count: h), count: id)
        for s in 0..<id {
            var y = Int(random.next() * Float(h)), filled = 0
            while filled < h {
                let len = 30 + Int(random.next() * 120), gap = 3 + Int(random.next() * 18)
                let level = 0.7 + 0.3 * random.next()
                for k in 0..<min(len, h - filled) { pattern[s][(y + k) % h] = level }
                y += len + gap; filled += len + gap
            }
        }
        return makeImage(width: w, height: h) { x, y in
            stream[x] < 0 ? SIMD3(repeating: 0) : SIMD3(repeating: weight[x] * pattern[stream[x]][y])
        }
    }

    /// 수반의 거품 고리: 동그란 거품 덩어리들, 물막이 떨어지는 반지름(center, 0~1)에서 가장 진하고 안팎으로 옅어져요
    static func foamRing(width w: Int, height h: Int, center: Float) -> CGImage? {
        var random = SeededRandom(seed: 83)
        var field = [Float](repeating: 0, count: w * h)
        for _ in 0..<420 {
            let cx = random.next() * Float(w), cy = center * Float(h) + (random.next() - 0.5) * Float(h) * 0.55
            let rad = 2 + random.next() * 6, amp = 0.35 + 0.5 * random.next()
            let ir = Int(rad * 2) + 1
            for dy in -ir...ir {
                let y = Int(cy) + dy
                guard y >= 0 && y < h else { continue }
                for dx in -ir...ir {
                    let x = ((Int(cx) + dx) % w + w) % w
                    let d2 = (Float(dx * dx + dy * dy)) / (rad * rad)
                    field[y * w + x] += amp * exp(-d2)
                }
            }
        }
        return makeImage(width: w, height: h) { x, y in
            let v = (Float(y) + 0.5) / Float(h)
            let fall = exp(-pow((v - center) / 0.2, 2)) * min(1, min(v, 1 - v) / 0.08)
            return SIMD3(repeating: min(1, field[y * w + x]) * fall)
        }
    }

    static func waterStreak(width: Int, height: Int) -> CGImage? {
        var random = SeededRandom(seed: 21)
        var rows = [Float](repeating: 0, count: height)
        var y = 0
        while y < height {
            let len = 6 + Int(random.next() * 40), gap = 2 + Int(random.next() * 10)
            let level = 0.65 + random.next() * 0.35
            for k in 0..<len where y + k < height { rows[y + k] = level }
            for k in 0..<gap where y + len + k < height { rows[y + len + k] = 0.25 }
            y += len + gap
        }
        return makeImage(width: width, height: height) { _, y in SIMD3<Float>(repeating: rows[y]) }
    }

    /// 위아래는 그레이지, 가운데(눈높이)는 크림색인 부드러운 스튜디오 벽
    static func studioGradient(width: Int, height: Int, withSoftboxes: Bool) -> CGImage? {
        let horizon = StudioLilySettings.horizonColor
        let edge = StudioLilySettings.edgeColor
        var random = SeededRandom(seed: 7)
        // 소프트박스 위치 (가로 0~1, 세로 0~1)
        let boxes: [SIMD2<Float>] = [[0.20, 0.36], [0.55, 0.32], [0.85, 0.40]]

        return makeImage(width: width, height: height) { x, y in
            let t = Float(y) / Float(height - 1)
            let d = min(1, abs(t - 0.5) * 2)
            let k = d * d * (3 - 2 * d)
            var c = horizon + (edge - horizon) * k

            if withSoftboxes {
                let uv = SIMD2<Float>(Float(x) / Float(width), t)
                for b in boxes {
                    let q = simd_abs(uv - b) / SIMD2<Float>(0.06, 0.05)
                    let r = max(q.x, q.y)
                    let glow = max(0, 1 - r)
                    c += (SIMD3<Float>(repeating: 1) - c) * min(1, glow * 2.5)
                }
            }
            // 아주 미세한 노이즈: 그라데이션 줄무늬(밴딩) 방지
            c += SIMD3<Float>(repeating: (random.next() - 0.5) * 0.012)
            return c
        }
    }

    /// 꽃잎 결: 밑동은 연두빛, 끝으로 갈수록 흰색, 가운데 잎맥과 가는 결
    static func petalTexture() -> CGImage? {
        let width = 128, height = 256
        let white = SIMD3<Float>(0.99, 0.98, 0.96)
        let throat = SIMD3<Float>(0.84, 0.91, 0.70)
        return makeImage(width: width, height: height) { x, y in
            let u = 1 - Float(y) / Float(height - 1)   // 이미지 아래쪽 = 꽃잎 밑동
            let v = Float(x) / Float(width - 1) * 2 - 1
            let throatAmount = max(0, 1 - u / 0.35)
            var c = white + (throat - white) * (throatAmount * throatAmount)
            let midrib = max(0, 1 - abs(v) / 0.06) * 0.05
            let veins = pow(abs(sin(v * 14)), 12) * 0.025 * (1 - u * 0.5)
            c -= SIMD3<Float>(repeating: midrib + veins)
            return c
        }
    }
}

// MARK: - 항상 같은 배치가 나오는 난수

// MARK: - 블렌더에서 내보낸 포인트 꽃 배치표 (ConservatoryFocal.json)

struct FocalSpec: Decodable {
    struct Flower: Decodable {
        let model: String
        let position: [Float]
        let facing: [Float]
        let up: [Float]
        let scale: Float
        let stemStart: [Float]
        /// "hero" = 화단 앞 주인공 꽃, "hidden" = 화단 안쪽에 숨은 꽃 (살랑살랑 흔들려요)
        let role: String?
        /// 아침 / 한낮 / 오후 / 해질녘 화단 이름 (morning, noon, afternoon, dusk)
        let chapter: String?
    }
    struct Bouquet: Decodable {
        let position: [Float]
        let yaw: Float
        let scale: Float
    }
    let viewer: [Float]
    let flowers: [Flower]
    let bouquet: Bouquet
}

// MARK: - 자유 비행 공용 (정원 안 날 수 있는 공간, 꽃 목록, 내 머리 위치)

@MainActor
enum Flight {
    struct Spot { let flower: Entity; let pivot: Entity }
    static weak var garden: Entity?
    static var spots: [Spot] = []
    /// 분수(원점)에서 이 반지름 안, 이 높이 사이에서만 날아요 (정원 좌표, 미터)
    static let radius: Float = 5.0
    static let minY: Float = 0.7, maxY: Float = 2.3
    /// 내 머리에서 이만큼은 떨어져서 날아요 (미터)
    static let headClear: Float = 0.9

    @discardableResult
    static func add(flower: Entity, pivot: Entity) -> Int {
        spots.append(Spot(flower: flower, pivot: pivot))
        return spots.count - 1
    }

    /// 내 머리 위치 (정원 좌표). 기기 위치(HUDFollow)를 받으면 그걸 쓰고, 못 받으면 몰입 공간 원점 위 1.45m로 어림해요
    static func head() -> SIMD3<Float>? {
        guard let garden else { return nil }
        return garden.convert(position: HUDFollow.head()?.pos ?? [0, 1.45, 0], from: nil)
    }

    /// 머리와 너무 가깝지 않은 공중의 아무 점
    static func randomAirPoint() -> SIMD3<Float> {
        let h = head()
        var p = SIMD3<Float>(0, 1.4, 0)
        for _ in 0..<12 {
            let a = Float.random(in: 0..<(Float.pi * 2)), r = radius * sqrt(Float.random(in: 0.05...1))
            p = SIMD3(cos(a) * r, Float.random(in: (minY + 0.2)...(maxY - 0.2)), sin(a) * r)
            if let h, simd_length(p - h) < headClear * 1.5 { continue }
            break
        }
        return p
    }

    /// 꽃 속에 들어가 크게 보는 동안 날고 있는 것들은 살며시 사라졌다가, 나오면 다시 보여요
    /// (정원이 수십 배로 커져서 날갯짓이 너무 크고 빠르게 보이지 않도록)
    static func fade(_ e: Entity, _ o: inout Float, visible: Bool, dt: Float) {
        let goal: Float = visible ? 1 : 0
        if abs(goal - o) < 1e-3 { return }
        o += (goal - o) * min(1, dt * 4)
        if abs(goal - o) < 0.01 { o = goal }
        if o >= 0.999 { e.components.remove(OpacityComponent.self) }
        else { e.components.set(OpacityComponent(opacity: o)) }
    }

    /// 각도를 가장 가까운 쪽으로 돌려 다가가요
    static func approach(_ a: Float, _ b: Float, _ k: Float) -> Float {
        var d = b - a
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return a + d * min(1, k)
    }
}

// MARK: - 벌새 (꽃에서 꽃으로 날아다니며, 꽃 앞에서는 잠시 정지 비행)

@MainActor
enum Hummingbird {
    final class Bird {
        let root: Entity, body: Entity, left: Entity, right: Entity
        let phase: Float
        var flying = false
        var timer: Float = 0
        var p0 = SIMD3<Float>.zero, p1 = SIMD3<Float>.zero, p2 = SIMD3<Float>.zero
        var t: Float = 0, duration: Float = 1
        var hover = SIMD3<Float>.zero, hoverYaw: Float = 0
        var yaw: Float = 0, pitch: Float = 0.5
        var spot: Int?
        var opacity: Float = 1
        init(root: Entity, body: Entity, left: Entity, right: Entity, phase: Float) {
            self.root = root; self.body = body; self.left = left; self.right = right; self.phase = phase
        }
    }
    static var birds: [Bird] = []
    static var time: Float = 0
    /// 첫 벌새가 처음 머무는 화단 (이 화단의 대표 꽃)
    static let chapter = "noon"
    static var home: Int?
    /// 벌새 수
    static let count = 2
    /// 꽃에서 떨어진 거리 (미터)
    static let distance: Float = 0.16
    /// 날갯짓 속도 (초당 횟수). 실제 벌새는 50번 이상이지만 눈이 편하도록 느리게
    static let wingHz: Float = 11
    static let hoverPitch: Float = 0.5      // 정지 비행: 몸을 비스듬히 세운 각도 (라디안)
    static let flightPitch: Float = 0.12    // 이동할 때: 거의 수평
    /// 이동 속도 (m/s). 너무 빠르면 눈길을 끌어요
    static let speed: Float = 0.9
    /// 한 꽃 앞에 머무는 시간 (초)
    static let stay: ClosedRange<Float> = 3...7

    static func mat(_ r: Float, _ g: Float, _ b: Float, metal: Float, rough: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1))
        m.metallic = .init(scale: metal)
        m.roughness = .init(scale: rough)
        return m
    }

    static func make(phase: Float) -> Bird {
        let root = Entity()
        root.name = "Hummingbird"
        let body = Entity()                     // 머리가 -Z, 위가 +Y
        body.orientation = simd_quatf(angle: hoverPitch, axis: [1, 0, 0])
        root.addChild(body)

        let back = mat(0.36, 0.62, 0.44, metal: 0.15, rough: 0.40)     // 윤기 있는 초록 등 (금속감을 줄여 어둡지 않게)
        let gorget = mat(0.86, 0.32, 0.48, metal: 0.15, rough: 0.35)   // 라즈베리빛 목 (#C24366 계열)
        let belly = mat(0.94, 0.90, 0.84, metal: 0, rough: 0.9)        // 크림색 배
        let dark = mat(0.08, 0.07, 0.07, metal: 0, rough: 0.35)
        let tailM = mat(0.28, 0.46, 0.34, metal: 0.1, rough: 0.5)
        var wingM = mat(0.80, 0.82, 0.80, metal: 0, rough: 0.5)
        wingM.blending = .transparent(opacity: 0.45)   // 빠른 날개는 반투명하게 (흐릿한 잔상처럼)
        wingM.faceCulling = .none

        let sphere = MeshResource.generateSphere(radius: 1)
        func blob(_ m: PhysicallyBasedMaterial, _ s: SIMD3<Float>, _ p: SIMD3<Float>) {
            let e = ModelEntity(mesh: sphere, materials: [m]); e.scale = s; e.position = p; body.addChild(e)
        }
        blob(back,   [0.013, 0.013, 0.030], [0, 0.002, 0])
        blob(belly,  [0.011, 0.010, 0.022], [0, -0.004, 0.001])
        blob(back,   [0.0105, 0.0105, 0.0105], [0, 0.009, -0.026])           // 머리
        blob(gorget, [0.0092, 0.0080, 0.0090], [0, 0.001, -0.022])           // 목
        for sx: Float in [-1, 1] {
            blob(dark, SIMD3(repeating: 0.0022), [sx * 0.0078, 0.012, -0.030])  // 눈
        }
        // 가늘고 긴 부리
        if let beak = StudioLilyScene.tubeMesh([[0, 0.008, -0.035], [0, 0.006, -0.048], [0, 0.003, -0.062]],
                                               r0: 0.0013, r1: 0.0004, sides: 8) {
            body.addChild(ModelEntity(mesh: beak, materials: [dark]))
        }
        // 꼬리 깃 (부채처럼 펼친 5장)
        let feather = MeshResource.generateBox(width: 0.006, height: 0.0012, depth: 0.026, cornerRadius: 0.0006)
        for k in 0..<5 {
            let a = (Float(k) - 2) * 0.22
            let f = ModelEntity(mesh: feather, materials: [tailM])
            f.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
            f.position = SIMD3(sin(a) * 0.013, -0.001, 0.030 + cos(a) * 0.013)
            body.addChild(f)
        }
        // 날개: 어깨를 경첩으로
        let wingMesh = MeshResource.generateBox(width: 0.046, height: 0.0008, depth: 0.011, cornerRadius: 0.0004)
        var hinges: [Entity] = []
        for sx: Float in [-1, 1] {
            let hinge = Entity()
            hinge.position = [sx * 0.010, 0.008, -0.008]
            let w = ModelEntity(mesh: wingMesh, materials: [wingM])
            w.position = [sx * 0.023, 0, 0.002]
            hinge.addChild(w)
            body.addChild(hinge)
            hinges.append(hinge)
        }
        return Bird(root: root, body: body, left: hinges[0], right: hinges[1], phase: phase)
    }

    /// 꽃 앞, 꽃을 바라보는 정지 비행 자리 (정원 좌표)
    static func hoverPose(_ i: Int, in garden: Entity) -> (SIMD3<Float>, Float) {
        let flower = Flight.spots[i].flower
        let b = flower.visualBounds(relativeTo: garden)
        let facing = flower.orientation(relativeTo: garden).act(SIMD3<Float>(0, 1, 0))
        var out = SIMD3<Float>(facing.x, 0, facing.z)
        out = simd_length(out) > 1e-3 ? simd_normalize(out) : SIMD3<Float>(0, 0, 1)
        let reach = max(b.extents.x, b.extents.z) * 0.5
        let p = b.center + out * (reach + distance) + SIMD3<Float>(0, 0.02, 0)
        let d = b.center - p
        return (p, atan2(-d.x, -d.z))
    }

    /// 정원을 다 만든 뒤 벌새들을 풀어요
    static func spawn(in garden: Entity) {
        guard !Flight.spots.isEmpty else { return }
        for k in 0..<count {
            let bird = make(phase: Float(k) * 3.1)
            let i = (k == 0 ? home : nil) ?? (k * 5 + 2) % Flight.spots.count
            let (p, yaw) = hoverPose(i, in: garden)
            bird.spot = i
            bird.hover = p; bird.hoverYaw = yaw; bird.yaw = yaw
            bird.root.position = p
            bird.timer = Float.random(in: stay) + Float(k) * 2
            garden.addChild(bird.root)
            birds.append(bird)
        }
    }

    /// 다음 꽃을 골라 곡선으로 날아가요 (가까운 꽃을 더 자주, 내 머리 쪽은 피해서)
    static func depart(_ b: Bird, garden: Entity) {
        let h = Flight.head()
        let taken = Set(birds.compactMap { $0 === b ? nil : $0.spot })
        var options: [(Int, SIMD3<Float>, Float, Float)] = []
        for i in Flight.spots.indices where i != b.spot && !taken.contains(i) {
            let (p, yaw) = hoverPose(i, in: garden)
            if let h, simd_length(p - h) < Flight.headClear * 0.8 { continue }
            options.append((i, p, yaw, simd_length(p - b.root.position)))
        }
        guard !options.isEmpty else { b.timer = 2; return }
        options.sort { $0.3 < $1.3 }
        let pick = Float.random(in: 0...1) < 0.7 ? options[Int.random(in: 0..<min(4, options.count))]
                                                  : options.randomElement()!
        b.spot = pick.0
        b.hover = pick.1; b.hoverYaw = pick.2
        b.p0 = b.root.position; b.p2 = pick.1
        let dist = simd_length(b.p2 - b.p0)
        var mid = (b.p0 + b.p2) * 0.5 + SIMD3<Float>(0, 0.25 + 0.12 * dist, 0)
        var side = simd_cross(SIMD3<Float>(0, 1, 0), b.p2 - b.p0)
        if simd_length(side) > 1e-4 { side = simd_normalize(side) }
        mid += side * Float.random(in: -0.35...0.35)
        // 길 한가운데가 내 머리 가까이면 옆으로 비켜 가요
        if let h {
            var away = SIMD3<Float>(mid.x - h.x, 0, mid.z - h.z)
            let d = simd_length(away)
            if d < Flight.headClear * 1.6 {
                away = d > 1e-3 ? away / d : side
                mid += away * (Flight.headClear * 1.6 - d) * 2
            }
        }
        mid.y = min(mid.y, Flight.maxY + 0.3)
        b.p1 = mid
        b.t = 0
        b.duration = min(max(dist / speed + 0.6, 1.4), 8)
        b.flying = true
    }

    static func update(dt raw: Float) {
        guard let garden = Flight.garden else { return }
        let dt = min(raw, 0.05)
        time += dt
        for b in birds {
            let tt = time + b.phase
            if b.flying {
                b.t = min(1, b.t + dt / b.duration)
                let s = b.t * b.t * (3 - 2 * b.t)
                let u = 1 - s
                let w0: Float = u * u, w1: Float = 2 * u * s, w2: Float = s * s
                let pos: SIMD3<Float> = w0 * b.p0 + w1 * b.p1 + w2 * b.p2
                let tan: SIMD3<Float> = (2 * u) * (b.p1 - b.p0) + (2 * s) * (b.p2 - b.p1)
                b.root.position = pos
                var want = b.yaw
                if simd_length(SIMD2<Float>(tan.x, tan.z)) > 1e-3 { want = atan2(-tan.x, -tan.z) }
                if b.t > 0.82 { want = b.hoverYaw }          // 도착할 즈음 꽃 쪽으로 몸을 돌려요
                b.yaw = Flight.approach(b.yaw, want, dt * 5)
                let goal = b.t > 0.82 ? hoverPitch : flightPitch
                b.pitch += (goal - b.pitch) * min(1, dt * 4)
                if b.t >= 1 {
                    b.flying = false
                    b.timer = Float.random(in: stay)
                }
            } else {
                // 공중에서 아주 조금 떠오르고 가라앉으며, 가끔 고개를 살짝 돌려요
                b.root.position = b.hover + SIMD3<Float>(0.004 * sin(tt * 0.7), 0.006 * sin(tt * 1.9), 0.003 * sin(tt * 0.5))
                b.yaw = Flight.approach(b.yaw, b.hoverYaw + 0.12 * sin(tt * 0.35), dt * 4)
                b.pitch += (hoverPitch - b.pitch) * min(1, dt * 3)
                b.timer -= dt
                if b.timer <= 0 { depart(b, garden: garden) }
            }
            Flight.fade(b.root, &b.opacity, visible: true, dt: dt)
            b.root.orientation = simd_quatf(angle: b.yaw, axis: [0, 1, 0])
            b.body.orientation = simd_quatf(angle: b.pitch, axis: [1, 0, 0])
            // 날갯짓: 앞뒤로 크게 젓고(8자 궤적), 살짝 위아래
            let ph = tt * wingHz * 2 * .pi
            let sweep = 0.9 * sin(ph)
            let lift = 0.25 * sin(2 * ph)
            b.right.orientation = simd_quatf(angle: sweep, axis: [0, 1, 0]) * simd_quatf(angle: 0.2 + lift, axis: [0, 0, 1])
            b.left.orientation = simd_quatf(angle: -sweep, axis: [0, 1, 0]) * simd_quatf(angle: -0.2 - lift, axis: [0, 0, 1])
        }
    }
}

// MARK: - 관 메시 (오너먼트 고리·종 추·지팡이 사탕·리스 등에 쓰는 둥근 관)

enum MeshKit {
    /// 관 겉면 무늬(uv) 한 장의 크기 (미터)
    static let speckleTile: Float = 0.2

    static func tube(_ pts: [SIMD3<Float>], radius r: Float, sides: Int = 14, cap: Bool = false) -> MeshResource {
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        var prevN: SIMD3<Float>?
        var along: Float = 0
        for (i, p) in pts.enumerated() {
            if i > 0 { along += simd_length(p - pts[i - 1]) }
            let t = simd_normalize(pts[min(i + 1, pts.count - 1)] - pts[max(i - 1, 0)])
            var n: SIMD3<Float>
            if let pn = prevN { n = pn - simd_dot(pn, t) * t }
            else { n = abs(t.y) < 0.9 ? simd_cross(t, SIMD3<Float>(0, 1, 0)) : simd_cross(t, SIMD3<Float>(1, 0, 0)) }
            n = simd_normalize(n); prevN = n
            let bn = simd_cross(t, n)
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi
                let d = n * cos(a) + bn * sin(a)
                pos.append(p + d * r); nor.append(d)
                uv.append([Float(j) / Float(sides) * 2 * .pi * r / speckleTile, along / speckleTile])
            }
        }
        let w = UInt32(sides + 1)
        for i in 0..<UInt32(pts.count - 1) {
            for j in 0..<UInt32(sides) {
                let a = i * w + j, b = a + 1, c = a + w, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        if cap, let last = pts.last, pts.count >= 2 {           // 주둥이 끝 마개
            let t = simd_normalize(last - pts[pts.count - 2])
            let center = UInt32(pos.count)
            pos.append(last); nor.append(t); uv.append([0, 0])
            let ring0 = UInt32(pts.count - 1) * w
            for j in 0..<UInt32(sides) { idx += [center, ring0 + j, ring0 + j + 1] }
        }
        var desc = MeshDescriptor(name: "Tube")
        desc.positions = MeshBuffers.Positions(pos)
        desc.normals = MeshBuffers.Normals(nor)
        desc.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        desc.primitives = .triangles(idx)
        return try! MeshResource.generate(from: [desc])
    }
}

// MARK: - 숨은 꽃 흔들림 (빛 대신 움직임으로만 "여기 있어요" 힌트)

@MainActor
enum Sway {
    struct Item { let pivot: Entity; weak var flower: Entity?; let phase: Float; let axis: SIMD3<Float> }
    static var items: [Item] = []
    static var time: Float = 0
    /// 흔들리는 폭 (라디안, 0.05 ≈ 3도). 너무 눈에 띄면 줄이세요
    static let amount: Float = 0.05

    static func add(pivot: Entity, flower: Entity) {
        let phase = Float(items.count) * 1.7
        let axis = simd_normalize(SIMD3<Float>(cos(phase), 0, sin(phase)))
        items.append(Item(pivot: pivot, flower: flower, phase: phase, axis: axis))
    }

    static func update(dt: Float) {
        time += dt
        for item in items {
            let t = time + item.phase
            let angle = amount * (0.7 * sin(t * 1.1) + 0.3 * sin(t * 2.3 + 0.5))
            item.pivot.orientation = simd_quatf(angle: angle, axis: item.axis)
        }
    }
}

// MARK: - 나비 (정원을 팔랑팔랑 날아다니다 빈 꽃에 내려앉아 잠시 쉬어요)

@MainActor
enum Moths {
    static var time: Float = 0
    /// 나방 크기 배율 (1 = 날개 편 폭 약 10cm)
    static let scale: Float = 1.2
    static var wingMaterial: PhysicallyBasedMaterial?

    // 날개 윤곽 (오른쪽 날개, x = 몸에서 바깥, z = 머리(-) ~ 꼬리(+), 미터)
    static let foreRoot = SIMD2<Float>(0.0015, 0)
    static let foreOutline: [SIMD2<Float>] = [
        [0.002, -0.004], [0.010, -0.014], [0.022, -0.024], [0.036, -0.032], [0.046, -0.035],
        [0.050, -0.030], [0.050, -0.020], [0.047, -0.008], [0.042, 0.002], [0.032, 0.006],
        [0.018, 0.006], [0.006, 0.004], [0.002, 0.002],
    ]
    static let hindRoot = SIMD2<Float>(0.0015, 0.0015)
    static let hindOutline: [SIMD2<Float>] = [
        [0.012, 0.0015], [0.025, 0.004], [0.036, 0.010], [0.041, 0.020], [0.038, 0.031],
        [0.030, 0.040], [0.020, 0.046], [0.011, 0.045], [0.005, 0.036], [0.002, 0.022],
    ]
    // 텍스처가 덮는 범위
    static let texX: Float = 0.05
    static let texZ0: Float = -0.037, texZ1: Float = 0.048

    /// 열린 Catmull-Rom 곡선으로 윤곽을 부드럽게
    static func smooth(_ p: [SIMD2<Float>], steps: Int = 8) -> [SIMD2<Float>] {
        var out: [SIMD2<Float>] = []
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            for s in 0..<steps {
                let t = Float(s) / Float(steps), t2 = t * t, t3 = t2 * t
                let a = 2 * p1
                let b = (p2 - p0) * t
                let c = (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
                let d = (3 * p1 - p0 - 3 * p2 + p3) * t3
                out.append(0.5 * (a + b + c + d))
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// 뿌리에서 본 각도별 윤곽까지의 거리 표 (무늬를 윤곽에 맞춰 그리려고)
    struct Profile {
        let root: SIMD2<Float>; let a0: Float; let a1: Float; var r: [Float]
        init(root: SIMD2<Float>, outline: [SIMD2<Float>]) {
            self.root = root
            let pts = Moths.smooth(outline, steps: 16)
            let angs = pts.map { atan2($0.y - root.y, $0.x - root.x) }
            a0 = angs.min()!; a1 = angs.max()!
            let n = 256
            r = [Float](repeating: 0, count: n)
            for k in 0..<n {
                let a = a0 + (a1 - a0) * Float(k) / Float(n - 1)
                // 가장 가까운 각도의 윤곽점 두 개 사이를 보간
                var best: Float = 0
                for i in 0..<(pts.count - 1) {
                    let lo = min(angs[i], angs[i + 1]), hi = max(angs[i], angs[i + 1])
                    if a >= lo && a <= hi {
                        let t = hi - lo < 1e-6 ? 0 : (a - angs[i]) / (angs[i + 1] - angs[i])
                        let p = pts[i] + (pts[i + 1] - pts[i]) * t
                        best = max(best, simd_length(p - root))
                    }
                }
                r[k] = best
            }
        }
        /// (ρ = 윤곽 대비 거리 0..1, s = 각도 위치 0..1). 날개 밖이면 nil
        func polar(_ p: SIMD2<Float>) -> (Float, Float)? {
            let d = p - root
            let a = atan2(d.y, d.x)
            guard a >= a0 && a <= a1 else { return nil }
            let s = (a - a0) / (a1 - a0)
            let R = r[min(r.count - 1, Int(s * Float(r.count - 1)))]
            guard R > 1e-5 else { return nil }
            let rho = simd_length(d) / R
            return rho <= 1.02 ? (rho, s) : nil
        }
    }

    static func hash(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float(h & 0xFFFF) / 65535
    }

    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 255), Float((hex >> 8) & 255), Float(hex & 255)) / 255
    }

    /// 부드러운 값 노이즈 (수채화 얼룩)
    static func vnoise(_ x: Float, _ y: Float) -> Float {
        let xi = Int(floor(x)), yi = Int(floor(y))
        var fx = x - floor(x), fy = y - floor(y)
        fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy)
        let a = hash(xi, yi), b = hash(xi + 1, yi), c = hash(xi, yi + 1), d = hash(xi + 1, yi + 1)
        return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
    }

    /// 날개 무늬 (수채화 나비): 앞날개 = 분홍 → 주황 띠 → 끝은 초록, 아래쪽은 크림 / 뒷날개 = 몸 쪽 분홍 → 크림 → 주황, 검은 점, 날개맥
    static func wingImage(width: Int = 256, height: Int = 436) -> CGImage? {
        let fore = Profile(root: foreRoot, outline: foreOutline)
        let hind = Profile(root: hindRoot, outline: hindOutline)
        let pink = rgb(0xEE5F80), pinkL = rgb(0xF7B3C2), blot = rgb(0xC8325A)
        let orange = rgb(0xF29A3A), amber = rgb(0xD9741E), green = rgb(0x78935F)
        let cream = rgb(0xF4EEDC), plum = rgb(0x5A3040), dot = rgb(0x3A1A1A), veinD = rgb(0x7A4A2A)

        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * max(0, min(1, t)) }
        func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
            let t = max(0, min(1, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t)
        }
        func spot(_ c: SIMD3<Float>, _ p: SIMD2<Float>, _ ctr: SIMD2<Float>, _ r: Float, _ col: SIMD3<Float>, _ soft: Float) -> SIMD3<Float> {
            mix(c, col, 1 - smoothstep(1 - soft, 1, simd_length(p - ctr) / r))
        }
        // 뒷날개 검은 점 4개 (윤곽의 80% 지점)
        let hindDots: [SIMD2<Float>] = ([0.18, 0.36, 0.54, 0.72] as [Float]).map { s in
            let a = hind.a0 + (hind.a1 - hind.a0) * s
            let R = hind.r[Int(s * Float(hind.r.count - 1))] * 0.8
            return hindRoot + R * SIMD2(cos(a), sin(a))
        }

        func paint(rho: Float, s: Float, hindWing: Bool, p: SIMD2<Float>) -> SIMD3<Float> {
            let n = vnoise(p.x * 400, p.y * 400) * 0.6 + vnoise(p.x * 700 + 17, p.y * 700) * 0.4
            let rj = rho + (n - 0.5) * 0.08          // 번진 듯 울퉁불퉁한 경계
            var c: SIMD3<Float>
            let veins: Float
            if !hindWing {
                c = mix(pinkL, pink, smoothstep(0, 0.35, rj))
                c = spot(c, p, [0.024, -0.010], 0.0045, blot, 0.8)
                let outer = mix(green, cream, smoothstep(0.28, 0.42, s + (n - 0.5) * 0.1))
                c = mix(c, orange, smoothstep(0.58, 0.66, rj))
                c = mix(c, outer, smoothstep(0.74, 0.82, rj))
                c = mix(c, orange, smoothstep(0.93, 0.99, rj) * smoothstep(0.5, 0.65, s))
                c = spot(c, p, [0.034, -0.019], 0.0024, dot, 0.5)
                c = spot(c, p, [0.038, -0.011], 0.0016, dot, 0.5)
                c = spot(c, p, [0.027, -0.022], 0.0012, dot, 0.5)
                veins = 11
            } else {
                let pk = smoothstep(0.22, 0.40, rj - 0.25 * smoothstep(0.6, 1.0, s))  // 몸 쪽으로 분홍이 더 길게
                c = mix(mix(pink, pinkL, 0.25), cream, pk)
                c = mix(c, orange, smoothstep(0.55, 0.68, rj))
                c = mix(c, amber, smoothstep(0.85, 1.0, rj))
                c = mix(c, plum, smoothstep(0.80, 0.95, rj) * (1 - smoothstep(0.05, 0.22, s)) * 0.85)
                for (i, d) in hindDots.enumerated() { c = spot(c, p, d, i % 2 == 0 ? 0.0010 : 0.0013, dot, 0.5) }
                veins = 9
            }
            // 날개맥: 분홍 위에선 하얗게, 주황 위에선 갈색으로
            let fv = abs((s * veins).truncatingRemainder(dividingBy: 1) - 0.5)
            let w = 0.05 * (1.2 - rho * 0.6)
            let vein = (1 - smoothstep(0, w, 0.5 - fv)) * smoothstep(0.08, 0.2, rho)
            let vc = mix(SIMD3<Float>(1, 1, 1), veinD, smoothstep(0.45, 0.7, rj))
            c = mix(c, vc, vein * 0.55)
            c = mix(c, veinD, smoothstep(0.965, 1.0, rho) * 0.6)   // 가는 테두리
            return simd_min(c * (0.94 + 0.10 * n), SIMD3<Float>(repeating: 1))
        }

        return Images.makeImage(width: width, height: height) { px, py in
            let x = Float(px) / Float(width - 1) * texX
            let z = texZ0 + Float(py) / Float(height - 1) * (texZ1 - texZ0)
            let p = SIMD2<Float>(x, z)
            if let f = fore.polar(p) { return paint(rho: f.0, s: f.1, hindWing: false, p: p) }
            if let h = hind.polar(p) { return paint(rho: h.0, s: h.1, hindWing: true, p: p) }
            return cream
        }
    }

    /// 날개 한 장 (뿌리에서 부채꼴로 삼각형), mirror = 왼쪽 날개
    static func wingMesh(root: SIMD2<Float>, outline: [SIMD2<Float>], mirror: Bool, lift: Float, scallops: Int = 0) -> MeshResource? {
        var edge = smooth(outline, steps: 12)
        if scallops > 0 {
            // 가장자리를 물결(부채꼴)로: 바깥 둘레를 살짝씩 안으로
            for i in edge.indices {
                let t = Float(i) / Float(edge.count - 1)
                let dip = 0.05 * (1 - pow(abs(sin(t * .pi * Float(scallops))), 0.5)) * sin(t * .pi)
                edge[i] = root + (edge[i] - root) * (1 - dip)
            }
        }
        let pts = [root] + edge
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = []
        for p in pts {
            // 바깥쪽으로 갈수록 살짝 아래로 휘어 (종이처럼 평평하지 않게)
            let r = simd_length(p - root)
            let y = lift - 0.06 * r * r / 0.05
            positions.append(SIMD3(mirror ? -p.x : p.x, y, p.y))
            normals.append([0, 1, 0])
            uvs.append([p.x / texX, 1 - (p.y - texZ0) / (texZ1 - texZ0)])
        }
        var indices: [UInt32] = []
        for i in 1..<(pts.count - 1) {
            if mirror { indices += [0, UInt32(i + 1), UInt32(i)] } else { indices += [0, UInt32(i), UInt32(i + 1)] }
        }
        var d = MeshDescriptor(name: "MothWing")
        d.positions = MeshBuffers.Positions(positions)
        d.normals = MeshBuffers.Normals(normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        d.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [d])
    }

    static func make() async -> Entity? {
        if wingMaterial == nil {
            guard let image = wingImage(),
                  let tex = try? await TextureResource(image: image, options: .init(semantic: .color)) else { return nil }
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: .init(tex))
            m.roughness = .init(scale: 0.8)   // 비늘가루처럼 무광
            // 얇은 날개는 뒷면이 빛을 못 받아 까매져요. 무늬 그대로 살짝 스스로 빛나게 해요
            m.emissiveColor = .init(color: .white, texture: .init(tex))
            m.emissiveIntensity = 0.45
            m.metallic = .init(scale: 0)
            m.faceCulling = .none
            wingMaterial = m
        }
        guard let wingMat = wingMaterial else { return nil }

        let moth = Entity()
        moth.name = "Moth"
        moth.scale = SIMD3(repeating: scale)

        // 몸통: 호박색(앰버) 금빛, 은은한 윤기
        var bodyMat = PhysicallyBasedMaterial()
        bodyMat.baseColor = .init(tint: UIColor(red: 0.80, green: 0.48, blue: 0.20, alpha: 1))
        bodyMat.roughness = .init(scale: 0.45)
        bodyMat.metallic = .init(scale: 0)
        var thoraxMat = bodyMat
        thoraxMat.baseColor = .init(tint: UIColor(red: 0.72, green: 0.50, blue: 0.22, alpha: 1))

        let sphere = MeshResource.generateSphere(radius: 1)
        let abdomen = ModelEntity(mesh: sphere, materials: [bodyMat])
        abdomen.scale = [0.0042, 0.0040, 0.0120]
        abdomen.position = [0, 0.0040, 0.0080]
        let thorax = ModelEntity(mesh: sphere, materials: [thoraxMat])
        thorax.scale = [0.0048, 0.0046, 0.0060]
        thorax.position = [0, 0.0048, -0.0025]
        let head = ModelEntity(mesh: sphere, materials: [bodyMat])
        head.scale = SIMD3(repeating: 0.0034)
        head.position = [0, 0.0046, -0.0098]
        moth.addChild(abdomen); moth.addChild(thorax); moth.addChild(head)

        // 더듬이 (살짝 휘어 앞으로)
        for sx: Float in [-1, 1] {
            let pts: [SIMD3<Float>] = (0...6).map { k in
                let t = Float(k) / 6
                return SIMD3(sx * (0.0015 + 0.010 * t), 0.0065 + 0.006 * t - 0.003 * t * t, -0.011 - 0.016 * t)
            }
            if let mesh = StudioLilyScene.tubeMesh(pts, r0: 0.00045, r1: 0.0003, sides: 6) {
                moth.addChild(ModelEntity(mesh: mesh, materials: [thoraxMat]))
            }
            // 나비 더듬이 끝의 작은 곤봉
            let club = ModelEntity(mesh: sphere, materials: [bodyMat])
            club.scale = [0.0008, 0.0008, 0.0014]
            club.position = pts[pts.count - 1]
            moth.addChild(club)
        }

        // 날개: 경첩(몸 옆)을 축으로 회전
        func wingPair(mirror: Bool) -> Entity {
            let hinge = Entity()
            hinge.name = mirror ? "WingL" : "WingR"
            hinge.position = [mirror ? -0.0028 : 0.0028, 0.0058, -0.0020]
            if let m = wingMesh(root: hindRoot, outline: hindOutline, mirror: mirror, lift: 0, scallops: 9) {
                hinge.addChild(ModelEntity(mesh: m, materials: [wingMat]))
            }
            // 앞날개가 뒷날개 위에 겹쳐요
            if let m = wingMesh(root: foreRoot, outline: foreOutline, mirror: mirror, lift: 0.0004) {
                hinge.addChild(ModelEntity(mesh: m, materials: [wingMat]))
            }
            moth.addChild(hinge)
            return hinge
        }
        let right = wingPair(mirror: false)
        let left = wingPair(mirror: true)
        return moth
    }

    // MARK: 자유 비행

    final class Fly {
        enum State { case flying, landing, resting }
        let entity: Entity, left: Entity, right: Entity
        let phase: Float, speed: Float, flapHz: Float
        var state: State = .flying
        var pos = SIMD3<Float>.zero, vel = SIMD3<Float>.zero
        var target = SIMD3<Float>.zero
        var spot: Int?                       // 앉으러 가는(또는 앉아 있는) 꽃
        var perchPos = SIMD3<Float>.zero     // 그 꽃 pivot 기준 앉을 자리
        var perchRot = simd_quatf(angle: 0, axis: [0, 1, 0])
        var landFrom = SIMD3<Float>.zero, landFromRot = simd_quatf(angle: 0, axis: [0, 1, 0]), landT: Float = 0
        var timer: Float = 0, airTime: Float = 0
        var flap: Float = 0, wing: Float = 0.16
        var opacity: Float = 1
        init(entity: Entity, left: Entity, right: Entity, phase: Float) {
            self.entity = entity; self.left = left; self.right = right; self.phase = phase
            speed = Float.random(in: 0.32...0.48)
            flapHz = Float.random(in: 2.8...3.6)
        }
    }
    static var flies: [Fly] = []
    /// 나비 수
    static let count = 6
    /// 처음에 앉아 있을 꽃 (아침·오후·해질녘 화단의 첫 숨은 꽃)
    static var startSpots: [Int] = []
    /// 꽃에 앉아 쉬는 시간 (초)
    static let rest: ClosedRange<Float> = 6...16

    /// 꽃의 얼굴(꽃이 바라보는 쪽)에 앉을 자리와 방향 (pivot 기준)
    static func perchPose(_ i: Int) -> (SIMD3<Float>, simd_quatf) {
        let flower = Flight.spots[i].flower, pivot = Flight.spots[i].pivot
        let b = flower.visualBounds(relativeTo: pivot)
        var up = flower.orientation.act(SIMD3<Float>(0, 1, 0))   // 모델 +Y = 꽃이 바라보는 방향
        if up.y < -0.3 { up = [0, 1, 0] }                         // 아래를 보는 꽃이면 위에 앉기
        up = simd_normalize(up)
        let half = b.extents * 0.5
        let depth = simd_dot(simd_abs(up), half)
        let p = b.center + up * depth * 0.55
        // 머리는 대체로 하늘 쪽, 조금씩 비틀어서
        var fwd = SIMD3<Float>(0, 1, 0) - simd_dot(SIMD3<Float>(0, 1, 0), up) * up
        if simd_length(fwd) < 1e-3 { fwd = SIMD3<Float>(0, 0, -1) - simd_dot(SIMD3<Float>(0, 0, -1), up) * up }
        fwd = simd_quatf(angle: Float.random(in: -1.2...1.2), axis: up).act(simd_normalize(fwd))
        let z = -fwd                                    // 나비 머리는 -Z
        let x = simd_normalize(simd_cross(up, z))
        return (p, simd_quatf(simd_float3x3(columns: (x, up, simd_cross(x, up)))))
    }

    static func occupied(_ i: Int, except f: Fly) -> Bool {
        flies.contains { $0 !== f && $0.spot == i }
    }

    /// 정원을 다 만든 뒤 나비들을 풀어요. 몇 마리는 꽃에 앉은 채로 시작해요
    static func spawn(in garden: Entity) async {
        for k in 0..<count {
            guard let moth = await make(),
                  let left = moth.findEntity(named: "WingL"), let right = moth.findEntity(named: "WingR") else { continue }
            let f = Fly(entity: moth, left: left, right: right, phase: Float(k) * 2.9)
            flies.append(f)
            if k < startSpots.count {
                let i = startSpots[k]
                (f.perchPos, f.perchRot) = perchPose(i)
                f.spot = i
                f.state = .resting
                f.timer = Float.random(in: rest) + Float(k) * 3
                moth.position = f.perchPos
                moth.orientation = f.perchRot
                Flight.spots[i].pivot.addChild(moth)
            } else {
                f.pos = Flight.randomAirPoint()
                f.target = Flight.randomAirPoint()
                f.timer = Float.random(in: 6...12)
                moth.position = f.pos
                garden.addChild(moth)
            }
        }
    }

    /// 다음 목적지: 한동안 날았으면 빈 꽃에 앉으러, 아니면 공중의 다른 곳으로
    static func pickTarget(_ f: Fly) {
        if f.airTime > 7, Float.random(in: 0...1) < 0.55 {
            let free = Flight.spots.indices.filter { !occupied($0, except: f) }
            if let i = free.randomElement() {
                f.spot = i
                (f.perchPos, f.perchRot) = perchPose(i)
                f.timer = 20       // 그 사이 못 닿으면 포기
                return
            }
        }
        wander(f)
    }

    static func wander(_ f: Fly) {
        f.spot = nil
        f.target = Flight.randomAirPoint()
        f.timer = Float.random(in: 6...12)
    }

    static func takeOff(_ f: Fly, garden: Entity) {
        f.entity.setParent(garden, preservingWorldTransform: true)
        f.pos = f.entity.position
        let a = Float.random(in: 0..<(Float.pi * 2))
        f.vel = SIMD3(cos(a) * 0.15, 0.3, sin(a) * 0.15)
        f.spot = nil
        f.airTime = 0
        f.state = .flying
        wander(f)
    }

    static func update(dt raw: Float) {
        guard let garden = Flight.garden else { return }
        let dt = min(raw, 0.05)
        time += dt
        let head = Flight.head()
        for f in flies {
            let t = time + f.phase
            f.timer -= dt
            let wingGoal: Float
            switch f.state {
            case .resting:
                // 평소엔 거의 펴고 숨쉬듯, 12초쯤마다 한 번 천천히 들어올렸다 내려요
                let lift = pow(max(0, sin(t * 0.5)), 6)
                wingGoal = 0.16 + 0.04 * sin(t * 0.8) + 0.85 * lift
                if f.timer <= 0 { takeOff(f, garden: garden) }

            case .landing:
                guard let i = f.spot else { f.state = .flying; continue }
                let pivot = Flight.spots[i].pivot
                f.landT = min(1, f.landT + dt / 1.3)
                let s = f.landT * f.landT * (3 - 2 * f.landT)
                let goal = garden.convert(position: f.perchPos, from: pivot)
                let goalRot = pivot.orientation(relativeTo: garden) * f.perchRot
                f.pos = f.landFrom + (goal - f.landFrom) * s
                f.entity.position = f.pos
                f.entity.orientation = simd_slerp(f.landFromRot, goalRot, s)
                f.flap += dt * f.flapHz * (1 - s) * 2 * Float.pi
                wingGoal = 0.5 + 0.8 * sin(f.flap) * (1 - s) + (0.16 - 0.5) * s
                if f.landT >= 1 {
                    pivot.addChild(f.entity)
                    f.entity.position = f.perchPos
                    f.entity.orientation = f.perchRot
                    f.state = .resting
                    f.timer = Float.random(in: rest)
                }

            case .flying:
                f.airTime += dt
                if let i = f.spot {
                    if f.timer <= 0 { wander(f) }
                    else { f.target = garden.convert(position: f.perchPos, from: Flight.spots[i].pivot) + SIMD3<Float>(0, 0.04, 0) }
                } else if f.timer <= 0 || simd_length(f.target - f.pos) < 0.4 {
                    pickTarget(f)
                }
                let to = f.target - f.pos
                let dist = simd_length(to)
                // 꽃에 다가가면 천천히
                let sp = f.spot != nil ? f.speed * min(1, 0.35 + dist) : f.speed
                var desired: SIMD3<Float> = dist > 1e-3 ? to / dist * sp : SIMD3<Float>.zero
                // 나비다운 팔랑임: 천천히 흔들리는 옆·위아래 흐름
                let wob = f.spot != nil ? min(1, dist) : 1
                desired += SIMD3<Float>(sin(t * 1.3), 0.6 * sin(t * 2.1 + 1.7), cos(t * 1.1 + 0.6)) * 0.22 * wob
                // 내 머리 가까이는 피해요
                if let h = head {
                    let d = f.pos - h, l = simd_length(d)
                    if l < Flight.headClear, l > 1e-3 { desired += d / l * (Flight.headClear - l) * 2 }
                }
                // 날 수 있는 공간 안으로
                let rxz = simd_length(SIMD2<Float>(f.pos.x, f.pos.z))
                if rxz > Flight.radius { desired -= SIMD3<Float>(f.pos.x, 0, f.pos.z) / rxz * (rxz - Flight.radius) * 1.5 }
                if f.spot == nil {
                    if f.pos.y < Flight.minY { desired.y += (Flight.minY - f.pos.y) * 2 }
                    if f.pos.y > Flight.maxY { desired.y -= (f.pos.y - Flight.maxY) * 2 }
                }
                f.vel += (desired - f.vel) * min(1, dt * 1.4)
                f.pos += f.vel * dt
                // 몸은 날아가는 쪽으로, 오르내림에 따라 살짝 들고 숙여요
                let hv = SIMD2<Float>(f.vel.x, f.vel.z)
                if simd_length(hv) > 0.03 {
                    let yaw = atan2(-f.vel.x, -f.vel.z)
                    let pitch = 0.5 * atan2(f.vel.y, simd_length(hv))
                    let goal = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0])
                    f.entity.orientation = simd_slerp(f.entity.orientation, goal, min(1, dt * 3))
                }
                // 날갯짓 (가끔 날개를 편 채 미끄러지듯)
                f.flap += dt * f.flapHz * 2 * Float.pi
                let g = max(0, min(1, (sin(t * 0.4 + f.phase * 3) - 0.5) * 3))
                wingGoal = (0.5 + 0.8 * sin(f.flap)) * (1 - g) + 0.45 * g
                // 날개를 내릴 때 몸이 살짝 떠올라요
                f.entity.position = f.pos + SIMD3<Float>(0, 0.008 * sin(f.flap - 0.6) * (1 - g), 0)
                // 앉을 꽃 바로 위에 오면 내려앉아요
                if f.spot != nil, dist < 0.15 {
                    f.state = .landing
                    f.landT = 0
                    f.landFrom = f.pos
                    f.landFromRot = f.entity.orientation
                }
            }
            Flight.fade(f.entity, &f.opacity, visible: true, dt: dt)
            f.wing += (wingGoal - f.wing) * min(1, dt * (f.state == .resting ? 8 : 40))
            f.right.orientation = simd_quatf(angle: f.wing, axis: [0, 0, 1])
            f.left.orientation = simd_quatf(angle: -f.wing, axis: [0, 0, 1])
        }
    }
}

// MARK: - 분수 물줄기 (선 모양 메시 + 흐르는 무늬)

@MainActor
enum FountainFlow {
    static var time: Float = 0
    static var subscription: EventSubscription?
    /// 노즐 아래에서 물줄기를 비추는 따뜻한 빛의 세기
    static let lightIntensity: Float = 6000

    // 원래 흰 분수(build_conservatory.py) 치수: 꼭지 끝 2.55m, 윗접시 테두리 반지름 0.78m·높이 1.62m, 수반 물 0.53m
    static let tipY: Float = 2.555
    static let bowlRim: Float = 0.785
    static let bowlWaterY: Float = 1.612
    static let curtainSegments = 32

    /// 받침 밑동에서 물줄기를 위로 비추는 따뜻한 빛 (물줄기 아래쪽이 노랗게 빛나요)
    static func makeLight() -> Entity {
        let y = StudioLilySettings.fountainPoolY
        let root = Entity()
        root.name = "FountainLightRig"
        let light = Entity()
        light.name = "FountainLight"
        light.position = [0, y + 0.03, 0]
        light.components.set(PointLightComponent(color: UIColor(red: 1.0, green: 0.86, blue: 0.64, alpha: 1),
                                                  intensity: lightIntensity, attenuationRadius: 3.5))
        root.addChild(light)
        return root
    }

    /// 물방울 한 알: 중력으로 떨어지고, 움직이는 방향으로 늘어나 가는 물줄기처럼 보여요
    static func drops(rate: Float, life: Double, size: Float, alpha: CGFloat) -> ParticleEmitterComponent {
        var p = ParticleEmitterComponent()
        p.birthLocation = .volume
        p.speedVariation = 0
        var m = p.mainEmitter
        m.birthRate = rate
        m.lifeSpan = life
        m.lifeSpanVariation = life * 0.04
        m.size = size
        m.sizeVariation = size * 0.35
        m.acceleration = [0, -9.8, 0]
        m.dampingFactor = 0
        m.stretchFactor = 0.35
        m.color = .constant(.single(UIColor(red: 0.94, green: 0.97, blue: 1.0, alpha: alpha)))
        m.blendMode = .alpha
        m.opacityCurve = .constant
        m.isLightingEnabled = false
        m.noiseStrength = 0
        m.billboardMode = .billboard
        p.mainEmitter = m
        return p
    }

    /// 분수의 물 (파티클): 꼭지에서 솟아 윗접시로 떨어지는 물 → 윗접시 둘레로 넘쳐 수반으로 떨어지는 물 커튼 → 떨어지는 자리의 물보라
    static func makeWater() -> Entity {
        let root = Entity()
        root.name = "FountainParticles"
        let poolY = StudioLilySettings.fountainPoolY
        func add(_ name: String, at pos: SIMD3<Float>, yaw: Float = 0, _ p: ParticleEmitterComponent) {
            let e = Entity()
            e.name = name
            e.position = pos
            e.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
            e.components.set(p)
            root.addChild(e)
        }
        // 1) 꼭지: 가운데로 낮게 솟는 물기둥 (약 0.3m) + 우산처럼 퍼져 윗접시 안쪽(반지름 0.3~0.6m)에 떨어지는 물
        var column = drops(rate: 700, life: 0.74, size: 0.008, alpha: 0.55)
        column.emitterShape = .point; column.birthDirection = .world
        column.emissionDirection = [0, 1, 0]; column.speed = 2.45; column.speedVariation = 0.08
        column.mainEmitter.spreadingAngle = 0.05
        column.mainEmitter.stretchFactor = 1.2
        add("FountainColumn", at: [0, tipY, 0], column)
        var umbrella = drops(rate: 1500, life: 0.64, size: 0.007, alpha: 0.45)
        umbrella.emitterShape = .point; umbrella.birthDirection = .world
        umbrella.emissionDirection = [0, 1, 0]; umbrella.speed = 1.85; umbrella.speedVariation = 0.12
        umbrella.mainEmitter.spreadingAngle = 0.44
        umbrella.mainEmitter.stretchFactor = 1.0
        add("FountainUmbrella", at: [0, tipY, 0], umbrella)
        // 윗접시에 떨어지는 자리의 잔 물보라
        var bowlSplash = drops(rate: 800, life: 0.18, size: 0.006, alpha: 0.4)
        bowlSplash.emitterShape = .box; bowlSplash.emitterShapeSize = [1.0, 0.002, 1.0]
        bowlSplash.birthDirection = .world; bowlSplash.emissionDirection = [0, 1, 0]
        bowlSplash.speed = 0.45; bowlSplash.speedVariation = 0.2
        bowlSplash.mainEmitter.spreadingAngle = 0.9
        bowlSplash.mainEmitter.stretchFactor = 0.1
        add("FountainBowlSplash", at: [0, bowlWaterY + 0.004, 0], bowlSplash)

        // 2) 윗접시 둘레에서 넘쳐 흐르는 물막(makeSheets) 위로 떨어지는 굵은 물방울: 물막이 반짝이며 부서지는 느낌
        //    (테두리 1.615m → 수반 0.53m 까지 약 0.47초, 바깥으로 약 15cm 퍼져 반지름 0.95m 에 떨어져요)
        // 가벼운 설정(구형 기기): 물방울 조각을 4분의 1로 줄이고 조각마다 그만큼 더 뿜어요
        let n = Perf.lite ? max(4, curtainSegments / 4) : curtainSegments
        let boost: Float = Float(curtainSegments) / Float(n)
        let chord = 2 * bowlRim * sin(.pi / Float(n))
        let fall = (2 * (bowlWaterY - poolY) / 9.8).squareRoot()
        for i in 0..<n {
            let a = (Float(i) + 0.5) / Float(n) * 2 * .pi
            let out = SIMD3<Float>(cos(a), 0, sin(a))
            let yaw = .pi / 2 - a                 // 조각의 +z 가 바깥을 향하게
            var sheet = drops(rate: 45 * boost, life: Double(fall) - 0.01, size: 0.005, alpha: 0.4)
            sheet.emitterShape = .box; sheet.emitterShapeSize = [chord, 0.003, 0.004]
            sheet.birthDirection = .local; sheet.emissionDirection = simd_normalize(SIMD3<Float>(0, -0.25, 1))
            sheet.speed = 0.31; sheet.speedVariation = 0.06
            sheet.mainEmitter.spreadingAngle = 0.08
            sheet.mainEmitter.stretchFactor = 1.0
            add("FountainCurtain\(i)", at: out * bowlRim + [0, bowlWaterY + 0.003, 0], yaw: yaw, sheet)
            // 수반에 떨어지는 자리: 작은 물방울이 튀어 올라요
            let land = bowlRim + 0.012 + sheetOut * fall
            var splash = drops(rate: 220 * boost, life: 0.24, size: 0.0065, alpha: 0.42)
            splash.emitterShape = .box; splash.emitterShapeSize = [chord * land / bowlRim, 0.002, 0.05]
            splash.birthDirection = .world; splash.emissionDirection = [0, 1, 0]
            splash.speed = 0.55; splash.speedVariation = 0.25
            splash.mainEmitter.spreadingAngle = 0.75
            splash.mainEmitter.stretchFactor = 0.3
            add("FountainSplash\(i)", at: out * land + [0, poolY + 0.004, 0], yaw: yaw, splash)
        }
        return root
    }

    /// 넘쳐 흐르는 물막이 테두리에서 바깥으로 밀려 나오는 속도 (m/s)
    static let sheetOut: Float = 0.32
    static var curtain: (entity: ModelEntity, material: PhysicallyBasedMaterial)?
    static var foam: (entity: ModelEntity, material: PhysicallyBasedMaterial)?

    /// 윗접시 둘레에서 넘쳐 흘러 수반으로 떨어지는 얇은 물막 + 떨어지는 자리의 하얀 거품 고리
    ///  물막은 실제 낙하 궤적(테두리에서 바깥으로 밀려 나오며 중력으로 떨어짐)을 따라 돌린 회전면이고,
    ///  가는 물줄기 무늬가 물이 떨어지는 속도 그대로 아래로 흘러요 (아래로 갈수록 빨라져 길게 늘어나요)
    static func makeSheets() async -> Entity {
        let root = Entity()
        root.name = "FountainSheets"
        let poolY = StudioLilySettings.fountainPoolY
        let fall = (2 * (bowlWaterY - poolY) / 9.8).squareRoot()
        let around = 160, rows = 28, repeatsU: Float = 9

        // 물막: 첫 줄은 접시 안쪽 물 위(테두리를 넘는 물), 그다음부터 낙하 궤적
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        var profile: [(r: Float, y: Float, v: Float)] = [(bowlRim - 0.02, bowlWaterY + 0.004, 0)]
        for j in 0...rows {
            let t = fall * Float(j) / Float(rows)
            profile.append((bowlRim + 0.012 + sheetOut * t, bowlWaterY + 0.01 - 4.9 * t * t, 0.04 + Float(j) / Float(rows)))
        }
        for i in 0...around {
            let a = Float(i) / Float(around) * 2 * .pi
            let dir = SIMD3<Float>(cos(a), 0, sin(a))
            for (k, p) in profile.enumerated() {
                pos.append(dir * p.r + [0, p.y, 0])
                // 단면 접선에 수직인 바깥 방향 법선
                let q = profile[min(k + 1, profile.count - 1)], o = profile[max(k - 1, 0)]
                let tan = simd_normalize(SIMD2<Float>(q.r - o.r, q.y - o.y))
                nrm.append(simd_normalize(dir * -tan.y + [0, tan.x, 0]))
                uv.append([Float(i) / Float(around) * repeatsU, p.v])
            }
        }
        let m = UInt32(profile.count)
        for i in 0..<UInt32(around) {
            for k in 0..<(m - 1) {
                let a = i * m + k, b = (i + 1) * m + k
                idx += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
        var d = MeshDescriptor(name: "FountainCurtainSheet")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        if let mesh = try? MeshResource.generate(from: [d]),
           let image = Images.curtainStreaks(width: 256, height: 256),
           let tex = try? await TextureResource(image: image, options: .init(semantic: .raw)) {
            var mat = PhysicallyBasedMaterial()
            mat.baseColor = .init(tint: UIColor(red: 0.86, green: 0.93, blue: 0.96, alpha: 1))
            mat.roughness = .init(scale: 0.1)
            mat.metallic = .init(scale: 0)
            mat.specular = .init(scale: 0.9)
            mat.emissiveColor = .init(color: UIColor(red: 1.0, green: 0.95, blue: 0.86, alpha: 1), texture: .init(tex))
            mat.emissiveIntensity = 0.35
            mat.blending = .transparent(opacity: .init(scale: 0.62, texture: .init(tex)))
            mat.faceCulling = .none
            mat.writesDepth = false
            let e = ModelEntity(mesh: mesh, materials: [mat])
            e.name = "FountainCurtainSheet"
            root.addChild(e)
            curtain = (e, mat)
        }

        // 거품 고리: 물막이 떨어지는 반지름(약 0.95m)을 중심으로 하얗게 일어나는 거품
        let r0: Float = 0.8, r1: Float = 1.2, radial = 10
        pos = []; nrm = []; uv = []; idx = []
        for i in 0...around {
            let a = Float(i) / Float(around) * 2 * .pi
            for k in 0...radial {
                let v = Float(k) / Float(radial)
                pos.append([cos(a) * (r0 + (r1 - r0) * v), 0, sin(a) * (r0 + (r1 - r0) * v)])
                nrm.append([0, 1, 0])
                uv.append([Float(i) / Float(around) * 7, v])
            }
        }
        let rr = UInt32(radial + 1)
        for i in 0..<UInt32(around) {
            for k in 0..<UInt32(radial) {
                let a = i * rr + k, b = (i + 1) * rr + k
                idx += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        var fd = MeshDescriptor(name: "FountainFoam")
        fd.positions = MeshBuffers.Positions(pos)
        fd.normals = MeshBuffers.Normals(nrm)
        fd.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        fd.primitives = .triangles(idx)
        let land = (bowlRim + 0.012 + sheetOut * fall - r0) / (r1 - r0)
        if let mesh = try? MeshResource.generate(from: [fd]),
           let image = Images.foamRing(width: 256, height: 64, center: land),
           let tex = try? await TextureResource(image: image, options: .init(semantic: .raw)) {
            var mat = PhysicallyBasedMaterial()
            mat.baseColor = .init(tint: UIColor(red: 0.95, green: 0.97, blue: 0.97, alpha: 1))
            mat.roughness = .init(scale: 0.55)
            mat.specular = .init(scale: 0.5)
            mat.emissiveColor = .init(color: UIColor(red: 1.0, green: 0.95, blue: 0.86, alpha: 1), texture: .init(tex))
            mat.emissiveIntensity = 0.2
            mat.blending = .transparent(opacity: .init(scale: 0.75, texture: .init(tex)))
            mat.faceCulling = .none
            mat.writesDepth = false
            let e = ModelEntity(mesh: mesh, materials: [mat])
            e.name = "FountainFoam"
            e.position = [0, poolY + 0.003, 0]
            root.addChild(e)
            foam = (e, mat)
        }
        return root
    }

    static var lastFlowUpdate: Float = -1
    static var lastFoamUpdate: Float = -1
    /// 매 프레임: 물 표면의 잔물결을 천천히 흘려 불빛 반사가 일렁이게, 물막 무늬는 떨어지는 속도로, 거품은 살랑이게
    static func update(dt: Float) {
        time += dt
        PoolWater.update(time: time)
        // 매 프레임 재질 교체는 렌더러를 멈칫하게 해요: 물막은 초당 30번, 거품은 초당 15번만 바꿔요
        if let c = curtain, time - lastFlowUpdate >= 1.0 / 30 {
            lastFlowUpdate = time
            let fall = (2 * (bowlWaterY - StudioLilySettings.fountainPoolY) / 9.8).squareRoot()
            var m = c.material
            m.textureCoordinateTransform.offset = [0, -(time / fall).truncatingRemainder(dividingBy: 1)]
            c.entity.model?.materials = [m]
        }
        if let f = foam, time - lastFoamUpdate >= 1.0 / 15 {
            lastFoamUpdate = time
            var m = f.material
            m.textureCoordinateTransform.offset = [(time * 0.035).truncatingRemainder(dividingBy: 1), 0.012 * sin(time * 5.3)]
            f.entity.model?.materials = [m]
        }
    }
}

struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 }
    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float(state >> 40) / 16_777_216
    }
}
