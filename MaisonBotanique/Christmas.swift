//
//  Christmas.swift
//  크리스마스 모드: 눈 내리는 포근한 밤의 온실.
//  - 밤 장면: 밤 반사 환경, 달빛, 전구 줄·트리·촛불·가로등 조명, 바깥 눈 풍경
//  - 조명 컨트롤: 묶음별 밝기 (전구 줄 / 트리 전구 / 촛불 / 길 조명 / 가로등 / 달빛) + 모든 조명, 온실 밝기
//  - 눈 컨트롤: 살살·소복소복·함박눈·눈보라 + 눈송이 수, 바람, 눈송이 크기
//  - 장식 배치: 앱을 열면 트리는 장식 없는 맨 트리. 오너먼트 18종·선물·랜턴·리스를 꺼내 손으로 집어 원하는 곳에 놓기 (돌리기, 지우기)
//  - HUD: 피그마 "Maison Botanique HUD"의 고친 안 (상태 막대 + 옆으로 넘기는 쪽). 내가 걷거나 돌아서면 따라와요 (HUDFollow)
//  - 시간: time.apple.com(NTP)으로 맞춘 시각, 크리스마스 디데이
//  - 날씨(Google Weather 현재 날씨 반영)는 이번 버전에서 빼 두었어요 (ChristmasSettings.liveWeather)
//
//  블렌더: Blender/render_christmas_concept.py (MODE=export) 가 ChristmasSet.usdz / .json / ChristmasNightEnv.exr 를 만들어요.
//

import SwiftUI
import RealityKit
import Network
#if LIVE_WEATHER_LOCATION
import CoreLocation   // 날씨를 다시 켤 때만 써요 (빌드 설정에 LIVE_WEATHER_LOCATION 과 위치 사용 안내 문구를 함께 넣어야 해요)
#endif
import ARKit
import QuartzCore

// MARK: - 설정

enum ChristmasSettings {
    /// true: 온실을 크리스마스 밤으로 꾸며요
    static let enabled = true
    /// 밤 반사 환경 기본 밝기 (2의 거듭제곱). 백화점처럼 환하게가 기본이고, 패널의 "주변 밝기"로 낮출 수 있어요
    static let nightEnvironmentExposure: Float = 3.6
    /// 블렌더 점광원 1W를 RealityKit 몇 루멘으로 옮길지
    static let lumensPerWatt: Float = 4200
    /// 실제 날씨 반영: 이번 버전에는 넣지 않아요 (날씨 탭·날씨 표시·날씨 요청이 모두 꺼져요).
    /// 다시 켜려면 true 로 바꾸고 Info.plist 에 GoogleWeatherAPIKey 와 NSLocationWhenInUseUsageDescription 을 넣어요
    static let liveWeather = false
    /// 날씨를 못 받을 때 쓰는 위치 (서울 시청)
    static let fallbackLatitude = 37.5663
    static let fallbackLongitude = 126.9779
    /// 디데이 기준 시간대
    static let timeZone = TimeZone(identifier: "Asia/Seoul")!
    /// 바닥: true = 크림 석회암 판석, false = Tripo 벽돌 타일
    static let creamMarbleFloor = true
    /// 바닥 무늬: true = 붉은 벽돌 (컨셉 렌더), false = 크림 석회암 판석
    static let redBrickFloor = true
    /// 돔 위쪽에 쌓인 눈 (컨셉 렌더의 흰 천장). false 면 유리 너머로 밤하늘이 보여요
    static let snowOnDome = true
    /// false: 앱을 열 때마다 트리와 정원에 장식이 하나도 없는 상태로 시작해요 (지난번에 놓은 장식을 되살리지 않아요)
    static let restoreDecorOnLaunch = false
}

// MARK: - 화면과 엔진이 함께 쓰는 상태

enum LightGroup: String, CaseIterable, Identifiable {
    case strings, tree, candles, path, outdoor, moon
    var id: String { rawValue }
    var label: String {
        switch self {
        case .strings: return String(localized: "전구 줄")
        case .tree: return String(localized: "트리 전구")
        case .candles: return String(localized: "촛불")
        case .path: return String(localized: "길 조명")
        case .outdoor: return String(localized: "가로등")
        case .moon: return String(localized: "달빛")
        }
    }
    var symbol: String {
        switch self {
        case .strings: return "lightbulb"
        case .tree: return "tree"
        case .candles: return "flame"
        case .path: return "figure.walk"
        case .outdoor: return "lamp.table"
        case .moon: return "moon"
        }
    }
}

enum SnowStyle: String, CaseIterable, Identifiable {
    case off, gentle, steady, heavy, blizzard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return String(localized: "그침")
        case .gentle: return String(localized: "살살")
        case .steady: return String(localized: "소복소복")
        case .heavy: return String(localized: "함박눈")
        case .blizzard: return String(localized: "눈보라")
        }
    }
    /// (초당 개수, 떨어지는 속도, 눈송이 크기, 흔들림, 회오리, 기본 바람)
    var params: (rate: Float, speed: Float, size: Float, noise: Float, vortex: Float, wind: Float) {
        switch self {
        case .off: return (0, 0, 0, 0, 0, 0)
        case .gentle: return (260, 0.35, 0.012, 0.15, 0, 0.1)
        case .steady: return (900, 0.6, 0.014, 0.3, 0, 0.3)
        case .heavy: return (1600, 0.8, 0.028, 0.35, 0, 0.4)
        case .blizzard: return (4200, 2.2, 0.012, 1.6, 1.2, 4.0)
        }
    }
}

@MainActor
@Observable
final class ChristmasModel {
    static let shared = ChristmasModel()

    // 조명 (0...1)
    var master: Float = 1 { didSet { ChristmasLights.apply() } }
    var levels: [LightGroup: Float] = [.strings: 1, .tree: 1, .candles: 1, .path: 1, .outdoor: 1, .moon: 1] {
        didSet { ChristmasLights.apply() }
    }
    var ambient: Float = 0.8 { didSet { ChristmasLights.apply() } }
    /// 조명 타일을 눌러 끌 때 기억해 둔 밝기 (다시 켜면 이 밝기로)
    var savedLevels: [LightGroup: Float] = [:]

    // 눈
    var snowStyle: SnowStyle = .steady { didSet { Snowfall.apply() } }
    var snowAmount: Float = 1 { didSet { Snowfall.apply() } }
    var windStrength: Float = 1 { didSet { Snowfall.apply() } }
    var windAngle: Float = 0.6 { didSet { Snowfall.apply() } }
    var flakeSize: Float = 1 { didSet { Snowfall.apply() } }

    // 시간·날씨
    var now = Date()
    var timeSource = "기기 시계"
    /// 눈 모양 줄의 "실제 날씨" 칸: 켜면 눈 모양·바람 세기·바람 방향을 날씨가 정해요
    var useLiveWeather = false {
        didSet { if useLiveWeather && !oldValue && ChristmasSettings.liveWeather { Task { await WeatherService.refresh() } } }
    }
    var showWeatherCard = true
    var weatherLine = ""
    var weatherTemp = ""
    var weatherWind = ""
    /// 위치 권한이 없어 서울 날씨를 대신 쓰는 중
    var weatherIsFallback = false
    var weatherStatus = ""

    // 장식
    var decorCount = 0
    /// 지금 집었거나 고른 장식 (장식 위에 뜨는 이름·지우기 막대에 보여요)
    var heldDecor: DecorKind?

    // 소리
    var carolsOn = true { didSet { Soundscape.apply() } }
    var carolVolume: Float = 0.8 { didSet { Soundscape.apply() } }
    var fountainVolume: Float = 1.0 { didSet { Soundscape.apply() } }

    var dDayText: String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ChristmasSettings.timeZone
        let today = cal.startOfDay(for: now)
        let year = cal.component(.year, from: today)
        var target = cal.date(from: DateComponents(year: year, month: 12, day: 25))!
        if target < today { target = cal.date(from: DateComponents(year: year + 1, month: 12, day: 25))! }
        let days = cal.dateComponents([.day], from: today, to: target).day ?? 0
        return days == 0 ? String(localized: "D-Day · 메리 크리스마스") : String(localized: "크리스마스까지 D-\(days)")
    }

    /// 상태 막대의 짧은 시각 (7:44)
    var shortClockText: String {
        let f = DateFormatter()
        f.timeZone = ChristmasSettings.timeZone
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "h:mm"
        return f.string(from: now)
    }

    /// 상태 막대의 AM/PM
    var ampmText: String {
        let f = DateFormatter()
        f.timeZone = ChristmasSettings.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "a"
        return f.string(from: now)
    }

    /// 상태 막대의 오늘 날짜 (12월 11일 (금))
    var todayText: String {
        let f = DateFormatter()
        f.timeZone = ChristmasSettings.timeZone
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ko")   // 요일을 앱 언어로 (금 / Fri)
        f.dateFormat = "M/d (E)"
        return f.string(from: now)
    }

    var clockText: String {
        let f = DateFormatter()
        f.timeZone = ChristmasSettings.timeZone
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일 (E) a h:mm"
        return f.string(from: now)
    }
}

// MARK: - 장면 꾸미기

@MainActor
enum Christmas {
    struct SetSpec: Decodable {
        struct Light: Decodable { let name: String; let position: [Float]; let watts: Float; let color: [Float] }
        let hide: [String]
        let lights: [Light]
        let tree: [Float]
        let treeHeight: Float
    }

    static weak var garden: Entity?

    /// 온실이 다 만들어진 뒤에 불러요 (root: 하늘빛을 가진 루트, garden: 정원)
    static func apply(root: Entity, garden: Entity) async {
        guard ChristmasSettings.enabled else { return }
        self.garden = garden

        // 1) 밤하늘과 달빛, 밤 반사 환경
        nightSky(in: garden)
        if let sun = root.findEntity(named: "Sun") {
            ChristmasLights.moon = sun
        }
        // 오늘 실제 모양의 달 (달빛이 오는 쪽 하늘에)
        Moon.build(in: garden, lightFrom: ChristmasLights.moon, date: Date().addingTimeInterval(TimeService.offset))
        if let image = StudioLilyScene.loadHDR("ChristmasNightEnv", ext: "exr"),
           let env = try? await EnvironmentResource(equirectangular: image) {
            root.components.set(ImageBasedLightComponent(source: .single(env),
                                                         intensityExponent: ChristmasSettings.nightEnvironmentExposure))
            ChristmasLights.iblRoot = root
            // 유리 전용 반사 환경: 같은 밤 환경을 아주 어둡게. 밝은 환경을 그대로 비추면
            // 따뜻한 온실 안을 찍은 360° 사진이 유리마다 갈색 막(측백나무 실루엣 포함)으로 비쳐요
            let glassLight = Entity()
            glassLight.name = "GlassReflection"
            glassLight.components.set(ImageBasedLightComponent(source: .single(env), intensityExponent: -1.0))
            root.addChild(glassLight)
            StructureMaterials.glassLight = glassLight
        }

        // 2) 블렌더에서 만든 트리·장식·전구·눈 쌓임
        var spec: SetSpec?
        if let url = Bundle.main.url(forResource: "ChristmasSet", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            spec = try? JSONDecoder().decode(SetSpec.self, from: data)
        }
        if let spec {
            for name in spec.hide {
                while let e = garden.findEntity(named: name) { e.removeFromParent() }
            }
        }
        if let set = try? await Entity(named: "ChristmasSet", in: .main) {
            set.name = "ChristmasSet"
            garden.addChild(set)
            // 블렌더 화단 잎·수관에 달았던 전구는 화초를 Tripo로 바꾼 뒤 허공에 떠 있어요(화단 위 주황 점) → 빼고 토피어리에 새로 감아요
            func drop(_ e: Entity) {
                for c in Array(e.children) { if c.name.hasPrefix("X_FoliageBulb") { c.removeFromParent() } else { drop(c) } }
            }
            drop(set)
        }
        // 맵의 오브젝트를 Tripo로 만든 사실적인 에셋으로 바꿔요 (트리, 분수, 벤치, 나무, 화초, 선물, 랜턴, 리스)
        await AssetSwap.apply(garden: garden)
        StructureMaterials.apply(garden: garden)
        MarbleFloor.apply(garden: garden)
        // 화단 테두리 띠돌, 돔·벽·통로 유리창(살 + 성에), 입구 통로 끝 출입문
        BedEdging.build(in: garden)
        GlassPanes.build(in: garden)
        EntranceDoor.build(in: garden)
        // Tripo 트리는 원래 원뿔보다 커서 블렌더 전구가 가지 속에 묻혀요 → 트리 표면에 전구를 새로 달아요
        // 트리는 크고 웅장하게: 옆으로 넓히고 같은 트리를 겹쳐 잎을 빽빽하게 (TreeFullness)
        let bigTree = AssetSwap.root?.children.first(where: { $0.name.hasPrefix("Tripo_ChristmasTree") })
        if let bigTree { TreeFullness.apply(to: bigTree) }
        if let tree = bigTree, let bulbs = TreeLights.build(on: tree, in: garden) {
            garden.findEntity(named: "X_TreeBulbs")?.removeFromParent()
            TreeDecor.build(on: tree, in: garden)
            ChristmasLights.emitters.append(.init(entity: bulbs, group: .tree, color: DomeLights.color))
        }
        // 토피어리 수관에 감은 전구 (컨셉 렌더처럼 나무마다 잔잔히 반짝여요)
        let topiaries = AssetSwap.root?.children.filter { $0.name.hasPrefix("Tripo_Topiary") } ?? []
        if let bulbs = TreeLights.buildTopiaries(topiaries, in: garden) {
            ChristmasLights.emitters.append(.init(entity: bulbs, group: .strings, color: DomeLights.color))
        }
        // 돔 철골 전구 줄: 갈빗대와 링을 따라 촘촘히 (예전 블렌더 전구는 듬성듬성하고 철골과 어긋나 있어서 바꿔요)
        if let dome = DomeLights.build(in: garden) {
            while let old = garden.findEntity(named: "X_DomeBulbs") { old.removeFromParent() }
            ChristmasLights.emitters.append(.init(entity: dome, group: .strings, color: DomeLights.color))
        }
        if let set = garden.findEntity(named: "ChristmasSet") {
            ChristmasLights.collectEmitters(in: set)
        }
        // 군데군데 켜진 조명: 길 볼라드 머리와 랜턴이 켜진 모습으로
        PathLights.build(in: garden)
        if let spec {
            for l in spec.lights {
                ChristmasLights.addPoint(name: l.name, at: SIMD3(l.position[0], l.position[1], l.position[2]),
                                         watts: l.watts, color: SIMD3(l.color[0], l.color[1], l.color[2]), in: garden)
            }
        }

        // 3) 바깥: 눈 덮인 땅, 은은한 가로등, 내리는 눈
        snowGround(in: garden)
        OutdoorLamps.build(in: garden)
        Snowfall.build(in: garden)

        // 4) 장식: 처음엔 아무것도 없이 시작해요 (restoreDecorOnLaunch 를 켜면 지난번에 놓은 장식을 되살려요)
        await Decor.loadTemplates()
        if ChristmasSettings.restoreDecorOnLaunch {
            Decor.restore(in: garden)
        } else {
            UserDefaults.standard.removeObject(forKey: Decor.storeKey)
            ChristmasModel.shared.decorCount = 0
        }

        // 백화점처럼 위에서 고르게 비추는 실내 조명 (주변 밝기 슬라이더로 조절)
        let ceiling = Entity()
        ceiling.name = "CeilingFill"
        var fill = DirectionalLightComponent()
        fill.color = UIColor(red: 1.0, green: 0.93, blue: 0.84, alpha: 1)   // 따뜻한 흰빛 (흰 구조물이 주황으로 물들지 않게)
        ceiling.components.set(fill)
        ceiling.look(at: [0.3, 0, 0.2], from: [0, 10, 0], relativeTo: nil)
        root.addChild(ceiling)
        ChristmasLights.ceiling = ceiling
        ChristmasLights.apply()
        Snowfall.apply()
        StudioLilyScene.lit(garden)
        StructureMaterials.useGlassReflection(in: garden)
        TimeService.start()
        // 소리: 온실 스피커에서 흐르는 오르골 캐롤 (분수 물소리는 분수에서 나요)
        await Soundscape.startCarols(in: root)
    }

    static func update(dt: Float) {
        guard ChristmasSettings.enabled else { return }
        ChristmasLights.update(dt: dt)
        Twinkle.update(dt: dt)
        Decor.update(dt: dt)
    }

    // MARK: 밤하늘 (짙은 남색 + 별)

    static func nightSky(in garden: Entity) {
        guard let sky = garden.findEntity(named: "Sky") as? ModelEntity else { return }
        var seed = SeededRandom(seed: 99)
        var stars = Set<Int>()
        // 1024×512로 그려요 (2048×1024의 1/4 메모리). 별은 한 점씩이라 그대로 또렷해요
        for _ in 0..<900 { stars.insert(Int(seed.next() * 1024 * 512 * 0.45)) }   // 위쪽 절반에만
        guard let image = Images.makeImage(width: 1024, height: 512, pixel: { x, y in
            let t = Float(y) / 511                                     // 0 = 천정, 0.5 = 수평선
            let top = SIMD3<Float>(0.010, 0.016, 0.040), horizon = SIMD3<Float>(0.050, 0.060, 0.095)
            var c = t < 0.5 ? top + (horizon - top) * pow(t / 0.5, 1.6) : horizon * 0.6
            if stars.contains(y * 1024 + x) { c += SIMD3(repeating: 0.55) }
            return c
        }), let tex = try? TextureResource(image: image, options: .init(semantic: .color)) else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(tex))
        sky.model?.materials = [m]
    }

    // MARK: 눈 덮인 바깥 땅

    static func snowGround(in garden: Entity) {
        var snow = PhysicallyBasedMaterial()
        snow.baseColor = .init(tint: UIColor(red: 0.90, green: 0.92, blue: 0.96, alpha: 1))
        snow.roughness = .init(scale: 0.62)
        snow.metallic = .init(scale: 0)
        snow.clearcoat = .init(scale: 0.15)          // 얼어붙은 표면의 은은한 반짝임
        snow.clearcoatRoughness = .init(scale: 0.4)
        for e in StudioLilyScene.modelEntities(in: garden) where e.name.hasPrefix("OutsideGround") {
            if var model = e.components[ModelComponent.self] {
                model.materials = model.materials.map { _ in snow }
                e.components.set(model)
            }
        }
    }
}

// MARK: - 조명 컨트롤

@MainActor
enum ChristmasLights {
    struct Emitter { let entity: ModelEntity; let group: LightGroup; let color: SIMD3<Float> }
    struct Point { let entity: Entity; let group: LightGroup; let lumens: Float; var phase: Float }
    /// 전구 주위로 번지는 빛 무리 (밝기에 맞춰 옅어져요)
    struct Glow { let entity: ModelEntity; let group: LightGroup; let opacity: Float }

    static var emitters: [Emitter] = []
    static var glows: [Glow] = []
    static var points: [Point] = []
    static weak var moon: Entity?
    static weak var iblRoot: Entity?
    static weak var ceiling: Entity?
    static var time: Float = 0

    static let warm = SIMD3<Float>(1.0, 0.62, 0.30)
    static let flame = SIMD3<Float>(1.0, 0.55, 0.20)

    static func group(forName n: String) -> LightGroup? {
        if n.contains("TreeBulbs") || n.contains("Star") || n.contains("TreeGlow") { return .tree }
        if n.contains("Flame") || n.contains("Lantern") { return .candles }
        if n.contains("Bollard") { return .path }
        if n.contains("OutdoorLamp") { return .outdoor }
        if n.contains("Bulbs") || n.contains("Fill") { return .strings }
        return nil
    }

    /// 블렌더에서 빛나던 메시(전구, 불꽃, 별, 볼라드 등)를 스스로 빛나는 재질로 바꿔 묶음에 넣어요
    static func collectEmitters(in root: Entity) {
        for e in StudioLilyScene.modelEntities(in: root) {
            guard let me = e as? ModelEntity else { continue }
            var name = e.name
            if let p = e.parent { name = p.name + "/" + name }
            // 스스로 빛나는 것만 (전구, 불꽃, 별, 볼라드 등). 철제 랜턴 틀이나 초는 그대로 둬요
            let glows = ["Bulbs", "Flame", "Star", "BollardLamp"].contains { name.contains($0) }
            guard glows, let g = group(forName: name) else { continue }
            // 볼라드 머리는 켜진 등처럼 따뜻한 흰빛 (호박색이면 꺼진 갈색 상자처럼 보여요)
            let color = name.contains("Flame") ? flame : name.contains("Star") ? SIMD3(1, 0.8, 0.45)
                : name.contains("Bollard") ? SIMD3(1.0, 0.92, 0.76) : warm
            emitters.append(Emitter(entity: me, group: g, color: color))
        }
    }

    static func addPoint(name: String, at p: SIMD3<Float>, watts: Float, color: SIMD3<Float>, in parent: Entity) {
        guard let g = group(forName: name) else { return }
        // 가벼운 설정(구형 기기): 점 조명 수를 줄여요. 야외 가로등은 빛 번짐(스프라이트)만 남기고,
        // 실내 채움 조명은 다섯 중 하나만 남겨 그만큼 밝게 하고, 벤치 옆 랜턴은 불꽃(스스로 빛나는 재질)만 남겨요
        var watts = watts
        if Perf.lite {
            if name.contains("OutdoorLamp") || name.contains("LanternBench") { return }
            if name.contains("Fill") {
                let index = Int(name.reversed().prefix { $0.isNumber }.reversed().map(String.init).joined()) ?? 0
                guard index % 5 == 0 else { return }
                watts *= 3.0
            }
        }
        let e = Entity()
        e.name = "XL_" + name
        e.position = p
        // 볼라드는 발밑 벽돌에 따뜻한 빛 웅덩이가 보이도록 더 밝게, 대신 멀리 번지지 않게
        let bollard = name.contains("Bollard")
        let lumens = watts * ChristmasSettings.lumensPerWatt * (bollard ? 3 : 1)
        e.components.set(PointLightComponent(color: UIColor(red: CGFloat(color.x), green: CGFloat(color.y),
                                                            blue: CGFloat(color.z), alpha: 1),
                                             intensity: lumens, attenuationRadius: g == .candles ? 2.5 : bollard ? 2.2 : 6))
        parent.addChild(e)
        points.append(Point(entity: e, group: g, lumens: lumens, phase: Float.random(in: 0...10)))
    }

    static func level(_ g: LightGroup) -> Float {
        let m = ChristmasModel.shared
        let base = (m.levels[g] ?? 1) * m.master
        guard let t = flashes[g] else { return base }
        // 깜빡임: 두 번 밝아졌다 돌아와요. 꺼져 있던 조명도 보이도록 절반 밝기를 바탕으로
        return max(base, 0.5) * (1 + 0.8 * sin(2 * .pi * t / (flashDuration / 2)))
    }

    /// 조명 타일을 길게 누르면 공간 속 그 조명 묶음이 깜빡여서 어느 조명인지 눈으로 찾을 수 있어요
    static var flashes: [LightGroup: Float] = [:]
    static let flashDuration: Float = 1.2
    static func flash(_ g: LightGroup) {
        flashes[g] = 0
        apply()
    }

    static func apply() {
        for em in emitters {
            let k = level(em.group)
            var mat = UnlitMaterial()
            // 꺼지면 유리알 색만 남게 (완전 검정 대신 아주 어두운 호박색)
            let c = em.color * (0.06 + 0.94 * k)
            mat.color = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
            if var model = em.entity.model {
                model.materials = model.materials.map { _ in mat }
                em.entity.model = model
            }
        }
        for g in glows {
            let k = level(g.group)
            g.entity.isEnabled = k > 0.02
            g.entity.model?.materials = [DomeLights.glowMaterial(opacity: g.opacity * k)]
        }
        for p in points { setPoint(p, flicker: 1) }
        PathLights.apply(level: level(.candles))
        if let moon, var dl = moon.components[DirectionalLightComponent.self] {
            dl.color = UIColor(red: 0.62, green: 0.72, blue: 1.0, alpha: 1)
            // 달이 찬 만큼 밝아요 (보름 100%, 반달 약 60%, 그믐 약 20%)
            let phase = Float(MoonPhase.illumination(at: Date()))
            dl.intensity = 6000 * level(.moon) * (0.2 + 0.8 * phase)
            moon.components.set(dl)
        }
        if let ceiling, var d = ceiling.components[DirectionalLightComponent.self] {
            d.intensity = 9000 * ChristmasModel.shared.ambient * ChristmasModel.shared.master
            ceiling.components.set(d)
        }
        if let iblRoot, var ibl = iblRoot.components[ImageBasedLightComponent.self] {
            let m = ChristmasModel.shared
            ibl.intensityExponent = ChristmasSettings.nightEnvironmentExposure + (m.ambient - 0.5) * 3 + log2(max(0.05, m.master))
            iblRoot.components.set(ibl)
        }
    }

    static func setPoint(_ p: Point, flicker: Float) {
        guard var c = p.entity.components[PointLightComponent.self] else { return }
        c.intensity = p.lumens * level(p.group) * flicker
        p.entity.components.set(c)
    }

    /// 촛불은 실제처럼 불규칙하게 살짝 흔들려요
    static func update(dt: Float) {
        time += dt
        if !flashes.isEmpty {
            for g in Array(flashes.keys) {
                flashes[g]! += dt
                if flashes[g]! >= flashDuration { flashes[g] = nil }
            }
            apply()
        }
        for i in points.indices where points[i].group == .candles {
            let ph = points[i].phase
            let f = 0.88 + 0.07 * sin(time * 7.3 + ph) + 0.05 * sin(time * 13.1 + ph * 2.1)
            setPoint(points[i], flicker: f)
        }
    }
}

// MARK: - 바깥 가로등 (온실을 둘러싼 은은한 빛)

@MainActor
enum OutdoorLamps {
    static func build(in garden: Entity) {
        var iron = PhysicallyBasedMaterial()
        iron.baseColor = .init(tint: UIColor(white: 0.04, alpha: 1))
        iron.metallic = .init(scale: 0.8)
        iron.roughness = .init(scale: 0.45)
        let post = MeshResource.generateCylinder(height: 2.6, radius: 0.045)
        let lampMesh = MeshResource.generateBox(size: [0.22, 0.3, 0.22], cornerRadius: 0.02)
        let root = Entity()
        root.name = "OutdoorLamps"
        garden.addChild(root)
        let count = 10
        for k in 0..<count {
            let a = Float(k) / Float(count) * 2 * .pi + 0.3
            // 입구 쪽 길 양옆은 비워요 (입구는 -Z 방향)
            let p = SIMD3<Float>(sin(a) * 9.5, 0, cos(a) * 9.5)
            let lamp = Entity()
            lamp.name = "OutdoorLamp\(k)"
            lamp.position = p
            // Tripo 가로등이 있으면 기둥은 그쪽을 쓰고, 여기서는 불빛 나는 등만 달아요
            if !AssetSwap.has("Tripo_LampPost") {
                let pole = ModelEntity(mesh: post, materials: [iron])
                pole.position.y = 1.3
                lamp.addChild(pole)
            }
            let head = ModelEntity(mesh: AssetSwap.has("Tripo_LampPost") ? .generateSphere(radius: 0.07) : lampMesh,
                                   materials: [iron])
            head.name = "OutdoorLampGlow\(k)"
            head.position.y = AssetSwap.has("Tripo_LampPost") ? 2.72 : 2.75
            lamp.addChild(head)
            root.addChild(lamp)
            ChristmasLights.emitters.append(.init(entity: head, group: .outdoor, color: SIMD3(1.0, 0.70, 0.40)))
            ChristmasLights.addPoint(name: "OutdoorLamp\(k)", at: p + [0, 2.7, 0], watts: 30,
                                     color: SIMD3(1.0, 0.70, 0.40), in: garden)
        }
    }
}

// MARK: - 내리는 눈 (온실 바깥)

@MainActor
enum Snowfall {
    static var emitters: [Entity] = []

    /// 눈은 온실 밖에서만 내려요: 돔(반지름 6.5m)에서 1.4m 넘게, 입구 통로(z 6.45~9.65, 폭 ±0.95)에서 1m 넘게 떨어진 곳에만
    /// 눈 상자를 두고, 바람은 돔 쪽으로 미는 성분을 빼서 (돔 둘레를 따라 흘러가게) 유리 안으로 눈이 날아들지 않아요
    static func build(in garden: Entity) {
        let root = Entity()
        root.name = "Snowfall"
        garden.addChild(root)
        // (반지름, 개수, 상자 한 변): 상자는 축에 맞춰 놓아서 가장 가까운 모서리 = 반지름 - 한 변 × 0.707
        // 가벼운 설정(구형 기기): 눈 상자를 56개에서 18개로 줄여요 (가까운 두 고리만, 절반씩)
        let rings: [(r: Float, n: Int, size: Float)] = Perf.lite
            ? [(10.2, 9, 3.2), (15, 9, 5.4)]
            : [(10.2, 18, 3.2), (15, 18, 5.4), (22, 20, 7.6)]
        for ring in rings {
            for k in 0..<ring.n {
                let a = Float(k) / Float(ring.n) * 2 * .pi
                var c = SIMD2<Float>(sin(a) * ring.r, cos(a) * ring.r)
                // 입구 통로 앞: 통로 끝(z 9.65)에서 1m 넘게 떨어지도록 바깥으로
                if c.y > 0, abs(c.x) - ring.size / 2 < 1.95 { c.y = max(c.y, 10.65 + ring.size / 2) }
                let e = Entity()
                e.name = "SnowEmitter"
                e.position = [c.x, 11, c.y]
                var p = ParticleEmitterComponent.Presets.snow
                p.emitterShape = .box
                p.emitterShapeSize = [ring.size, 0.4, ring.size]
                p.birthLocation = .volume
                e.components.set(p)
                root.addChild(e)
                emitters.append(e)
            }
        }
    }

    static func apply() {
        let m = ChristmasModel.shared
        let s = m.snowStyle.params
        let wind = s.wind * m.windStrength
        let dir = SIMD3<Float>(sin(m.windAngle), 0, cos(m.windAngle))
        for e in emitters {
            guard var p = e.components[ParticleEmitterComponent.self] else { continue }
            let area = p.emitterShapeSize.x * p.emitterShapeSize.z / 30
            p.isEmitting = m.snowStyle != .off
            p.emissionDirection = [0, -1, 0]
            p.speed = s.speed
            p.speedVariation = s.speed * 0.3
            p.mainEmitter.birthRate = s.rate * m.snowAmount * area / 26
            p.mainEmitter.lifeSpan = Double(13 / max(0.4, s.speed))
            p.mainEmitter.size = max(0.004, s.size * m.flakeSize)
            p.mainEmitter.sizeVariation = p.mainEmitter.size * 0.4
            p.mainEmitter.color = .constant(.single(UIColor(white: 1, alpha: 0.95)))
            // 돔 쪽(안쪽)으로 미는 바람은 빼요: 이 상자의 눈은 돔 둘레를 따라 비껴가거나 바깥으로 날려요
            let out = simd_normalize(SIMD3<Float>(e.position.x, 0, e.position.z))
            let push = dir * wind
            let inward = min(0, simd_dot(push, out))
            p.mainEmitter.acceleration = push - out * inward + [0, -0.05, 0]
            p.mainEmitter.noiseStrength = s.noise
            p.mainEmitter.noiseScale = 1.2
            p.mainEmitter.noiseAnimationSpeed = 0.4
            p.mainEmitter.vortexStrength = s.vortex
            p.mainEmitter.vortexDirection = [0, 1, 0]
            p.mainEmitter.dampingFactor = 0.2
            e.components.set(p)
        }
    }

    /// 실제 날씨(Google Weather)의 상태로 눈 모양을 골라요
    static func style(forWeather type: String) -> SnowStyle {
        switch type {
        case "LIGHT_SNOW", "LIGHT_SNOW_SHOWERS", "SNOW_SHOWERS", "CHANCE_OF_SNOW_SHOWERS",
             "SCATTERED_SNOW_SHOWERS": return .gentle
        case "SNOW", "MODERATELY_HEAVY_SNOW": return .steady
        case "HEAVY_SNOW", "HEAVY_SNOW_SHOWERS", "HEAVY_SNOW_STORM": return .heavy
        case "BLOWING_SNOW", "SNOWSTORM", "SNOW_STORM", "BLIZZARD": return .blizzard
        default: return .off
        }
    }
}

// MARK: - 장식 놓기

enum DecorKind: String, CaseIterable, Identifiable, Codable {
    // 트리 오너먼트: 트리 가까이에서 놓으면 가장 가까운 가지에 걸려요
    case ornamentRed, ornamentGold
    case ballSilver, ballChampagne, ballPearl, ballEmerald, ballNavy, ballBurgundy, ballRoseGold, ballMatteGold
    // 대형 트리용 큰 방울 (지름 약 30cm): 멀리서도 트리 장식이 보이게
    case ballGrandRed, ballGrandGold
    case dropGold, finialRed, bellGold, starGold, icicleGlass, snowflakeSilver, candyCane, miniGift
    // 선물·소품: 선물과 랜턴은 바닥에 내려앉고, 리스는 놓은 자리에 걸려요
    case giftRed, giftGold, giftWhite, giftGreen, lantern, wreath

    var id: String { rawValue }
    static var ornaments: [DecorKind] { allCases.filter(\.hangsOnTree) }
    static var props: [DecorKind] { allCases.filter { !$0.hangsOnTree } }

    var label: String {
        switch self {
        case .ornamentRed: return String(localized: "빨간 방울")
        case .ornamentGold: return String(localized: "금색 방울")
        case .ballSilver: return String(localized: "은색 방울")
        case .ballChampagne: return String(localized: "샴페인 골드")
        case .ballPearl: return String(localized: "진주 방울")
        case .ballEmerald: return String(localized: "에메랄드 방울")
        case .ballNavy: return String(localized: "네이비 방울")
        case .ballBurgundy: return String(localized: "버건디 벨벳")
        case .ballRoseGold: return String(localized: "로즈골드 방울")
        case .ballMatteGold: return String(localized: "무광 골드")
        case .ballGrandRed: return String(localized: "큰 빨간 방울")
        case .ballGrandGold: return String(localized: "큰 금색 방울")
        case .dropGold: return String(localized: "금색 물방울")
        case .finialRed: return String(localized: "레드 피니얼")
        case .bellGold: return String(localized: "금색 종")
        case .starGold: return String(localized: "금색 별")
        case .icicleGlass: return String(localized: "유리 고드름")
        case .snowflakeSilver: return String(localized: "은색 눈꽃")
        case .candyCane: return String(localized: "지팡이 사탕")
        case .miniGift: return String(localized: "미니 선물")
        case .giftRed: return String(localized: "빨간 선물")
        case .giftGold: return String(localized: "금색 선물")
        case .giftWhite: return String(localized: "흰 선물")
        case .giftGreen: return String(localized: "초록 선물")
        case .lantern: return String(localized: "랜턴")
        case .wreath: return String(localized: "리스")
        }
    }
    /// Tripo 에셋 (번들에 있으면 그걸 쓰고, 없으면 코드로 만든 모양)
    var asset: String? {
        switch self {
        case .ornamentRed: return "Tripo_OrnamentRed"
        case .ornamentGold: return "Tripo_OrnamentGold"
        case .giftRed: return "Tripo_GiftRed"
        case .giftGold: return "Tripo_GiftGold"
        case .lantern: return "Tripo_Lantern"
        case .wreath: return "Tripo_Wreath"
        default: return nil
        }
    }
    /// 실제 크기 (높이, 미터): 6m 대형 트리에 거는 큰 오너먼트 기준 (트리의 기존 장식 구슬과 비슷한 크기)
    var height: Float {
        switch self {
        case .ornamentRed, .ornamentGold, .ballSilver, .ballChampagne, .ballPearl, .ballEmerald, .ballNavy,
             .ballBurgundy, .ballRoseGold, .ballMatteGold: return 0.15
        case .ballGrandRed, .ballGrandGold: return 0.3
        case .dropGold: return 0.19
        case .finialRed: return 0.26
        case .bellGold: return 0.15
        case .starGold: return 0.17
        case .icicleGlass: return 0.25
        case .snowflakeSilver: return 0.18
        case .candyCane: return 0.2
        case .miniGift: return 0.12
        case .giftRed: return 0.3
        case .giftGold: return 0.24
        case .giftWhite: return 0.26
        case .giftGreen: return 0.2
        case .lantern: return 0.45
        case .wreath: return 0.6
        }
    }
    /// 놓으면 바닥으로 내려앉는지
    var restsOnGround: Bool { [.giftRed, .giftGold, .giftWhite, .giftGreen, .lantern].contains(self) }
    /// 트리 가까이에서 놓으면 가장 가까운 가지 끝에 걸리는지 (리스는 놓은 자리에 걸려요)
    var hangsOnTree: Bool { !restsOnGround && self != .wreath }

    /// 겉 재질: 색(0~1), 금속성, 거칠기
    var finish: (color: SIMD3<Float>, metal: Float, rough: Float) {
        switch self {
        case .ornamentRed, .giftRed: return ([0.72, 0.03, 0.05], 0.2, 0.12)
        case .ornamentGold, .giftGold: return ([0.93, 0.72, 0.36], 1, 0.22)
        case .ballSilver: return ([0.92, 0.93, 0.95], 1, 0.05)
        case .ballChampagne: return ([0.93, 0.83, 0.64], 1, 0.3)
        case .ballPearl: return ([0.95, 0.93, 0.88], 0, 0.28)
        case .ballEmerald: return ([0.02, 0.36, 0.18], 0.25, 0.08)
        case .ballNavy: return ([0.05, 0.1, 0.34], 0.3, 0.1)
        case .ballBurgundy: return ([0.4, 0.03, 0.07], 0, 0.7)
        case .ballRoseGold: return ([0.9, 0.6, 0.5], 1, 0.2)
        case .ballMatteGold: return ([0.85, 0.65, 0.3], 1, 0.55)
        case .ballGrandRed: return ([0.78, 0.04, 0.06], 0.2, 0.1)
        case .ballGrandGold: return ([0.95, 0.76, 0.4], 1, 0.18)
        case .dropGold, .bellGold: return ([0.95, 0.75, 0.38], 1, 0.16)
        case .starGold: return ([0.95, 0.76, 0.4], 1, 0.35)
        case .finialRed: return ([0.75, 0.04, 0.07], 0.35, 0.1)
        case .icicleGlass: return ([0.86, 0.93, 1.0], 0, 0.02)
        case .snowflakeSilver: return ([0.93, 0.94, 0.97], 1, 0.22)
        case .candyCane: return ([0.85, 0.05, 0.08], 0, 0.15)
        case .miniGift, .giftWhite: return ([0.94, 0.92, 0.87], 0, 0.45)
        case .giftGreen: return ([0.05, 0.3, 0.15], 0, 0.45)
        case .lantern: return ([0.08, 0.08, 0.08], 0.8, 0.4)
        case .wreath: return ([0.08, 0.32, 0.13], 0, 0.8)
        }
    }

    /// 돌림 모양 오너먼트의 옆모습 (3D 모양과 패널 그림이 같은 윤곽을 써요): 높이(m), t(0 아래 ~ 1 위) → 반지름(m)
    var profile: (h: Float, r: (Float) -> Float)? {
        func g(_ t: Float, _ c: Float, _ w: Float) -> Float { exp(-pow((t - c) / w, 2)) }
        switch self {
        case .ornamentRed, .ornamentGold, .ballSilver, .ballChampagne, .ballPearl, .ballEmerald, .ballNavy,
             .ballBurgundy, .ballRoseGold, .ballMatteGold, .ballGrandRed, .ballGrandGold:
            return (0.12, { 0.12 * sqrt(max(0, $0 * (1 - $0))) })
        case .dropGold:
            return (0.155, { 0.046 * pow(max(0, sin(.pi * pow($0, 1.6))), 0.85) })
        case .finialRed:
            return (0.22, { t in 0.042 * (0.95 * g(t, 0.52, 0.16) + 0.45 * g(t, 0.84, 0.055) + 0.06) * min(1, t / 0.12) })
        case .bellGold:
            return (0.11, { t in
                let base = 0.052 - 0.027 * pow(t, 0.55) + 0.004 * g(t, 0, 0.05)
                return base * (t < 0.7 ? 1 : sqrt(max(0, 1 - pow((t - 0.7) / 0.3, 2))))
            })
        case .icicleGlass:
            return (0.22, { 0.017 * pow($0, 0.8) })
        default: return nil
        }
    }
    /// 돌림 모양에 새긴 골: 개수, 깊이(반지름 비율), 비틀림(아래에서 위까지 몇 바퀴)
    var ridges: (count: Int, depth: Float, twist: Float) {
        switch self {
        case .ballChampagne: return (14, 0.035, 0)
        case .ballRoseGold: return (8, 0.08, 0)
        case .dropGold: return (8, 0.07, 0.5)
        case .icicleGlass: return (6, 0.28, 1.2)
        default: return (0, 0, 0)
        }
    }
}

// MARK: - 오너먼트·선물 모양 (Tripo 에셋이 없는 것은 실제 장식처럼 코드로 만들어요)

@MainActor
enum Ornaments {
    /// glow: 온실 전구 수천 개가 비추는 은은한 밝기 (밤 반사 환경이 어두워 옆면·금속이 까맣게 가라앉지 않게, 흰 구조물과 같은 방식)
    static func pbr(_ c: SIMD3<Float>, metal: Float, rough: Float, coat: Float = 0, glow: Float = 0.3) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        let color = UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        m.baseColor = .init(tint: color)
        m.emissiveColor = .init(color: color); m.emissiveIntensity = glow
        m.metallic = .init(scale: metal); m.roughness = .init(scale: rough)
        if coat > 0 { m.clearcoat = .init(scale: coat); m.clearcoatRoughness = .init(scale: 0.05) }
        m.faceCulling = .none
        return m
    }
    static var capGold: PhysicallyBasedMaterial { pbr([0.85, 0.68, 0.38], metal: 1, rough: 0.25) }
    static var capSilver: PhysicallyBasedMaterial { pbr([0.86, 0.87, 0.89], metal: 1, rough: 0.2) }

    /// 겉 재질: 유광 유리 공은 투명 코팅, 고드름은 맑은 유리
    static func material(_ kind: DecorKind) -> PhysicallyBasedMaterial {
        let f = kind.finish
        var m = pbr(f.color, metal: f.metal, rough: f.rough, coat: f.metal < 0.5 && f.rough < 0.3 ? 1 : 0)
        switch kind {
        case .ballPearl:
            m.clearcoat = .init(scale: 0.8); m.clearcoatRoughness = .init(scale: 0.25)
        case .icicleGlass:
            m.blending = .transparent(opacity: .init(scale: 0.42))
            m.specular = .init(scale: 1)
            m.emissiveIntensity = 0.12
        default: break
        }
        return m
    }

    /// 지팡이 사탕의 빨강·흰 사선 줄무늬 (둘레를 한 바퀴 돌면 이어지는 무늬)
    static let caneStripes: TextureResource? = {
        let n = 64
        guard let img = Images.makeImage(width: n, height: n, pixel: { x, y in
            let s = (Float(x) + Float(y)) / Float(n) * 2
            return s - floor(s) < 0.5 ? SIMD3<Float>(0.8, 0.03, 0.06) : SIMD3<Float>(0.97, 0.95, 0.92)
        }) else { return nil }
        return try? TextureResource(image: img, withName: "CaneStripes", options: .init(semantic: .color))
    }()

    /// 윤곽을 Y축으로 돌린 메시. 골(ridges)이 있으면 둘레를 따라 오목볼록하게, 비틀림이 있으면 나선으로
    /// rows: 위아래 마디 수 (트리에 수백 개 달 때는 낮춰요)
    static func revolve(_ kind: DecorKind, rows: Int = 64) -> MeshResource? {
        guard let p = kind.profile else { return nil }
        let rg = kind.ridges
        let sides = rg.count > 0 ? max(rows * 3 / 4, rg.count * 6) : rows * 3 / 4
        func pt(_ t: Float, _ a: Float) -> SIMD3<Float> {
            var r = p.r(t)
            if rg.count > 0 { r *= 1 + rg.depth * cos(Float(rg.count) * (a + rg.twist * 2 * .pi * t)) }
            return [r * cos(a), t * p.h, r * sin(a)]
        }
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], idx: [UInt32] = []
        for i in 0...rows {
            let t = Float(i) / Float(rows)
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi
                pos.append(pt(t, a))
                let tc = min(0.995, max(0.005, t)), e: Float = 0.002
                let n = simd_cross(pt(tc + e, a) - pt(tc - e, a), pt(tc, a + e) - pt(tc, a - e))
                nor.append(simd_length(n) > 1e-12 ? simd_normalize(n) : SIMD3<Float>(0, t < 0.5 ? -1 : 1, 0))
            }
        }
        let w = UInt32(sides + 1)
        for i in 0..<UInt32(rows) {
            for j in 0..<UInt32(sides) {
                let a = i * w + j, b = a + 1, c = a + w, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        var desc = MeshDescriptor(name: "Ornament_" + kind.rawValue)
        desc.positions = MeshBuffers.Positions(pos)
        desc.normals = MeshBuffers.Normals(nor)
        desc.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [desc])
    }

    /// 오너먼트 맨 위의 금속 꼭지와 철사 고리
    static func addHook(_ root: Entity, top y: Float, capR: Float, silver: Bool = false) {
        let mat = silver ? capSilver : capGold
        if capR > 0 {
            let cap = ModelEntity(mesh: .generateCylinder(height: 0.014, radius: capR), materials: [mat])
            cap.position.y = y + 0.006
            root.addChild(cap)
        }
        let base = y + (capR > 0 ? 0.013 : 0)
        let loop = (0...24).map { i -> SIMD3<Float> in
            let a = Float(i) / 24 * 2 * .pi
            return [0.0065 * sin(a), base + 0.0065 * (1 - cos(a)), 0]
        }
        root.addChild(ModelEntity(mesh: MeshKit.tube(loop, radius: 0.0011, sides: 8), materials: [mat]))
    }

    /// 선물 상자 리본 위의 나비 매듭
    static func addBow(_ root: Entity, at top: SIMD3<Float>, size s: Float, mat: PhysicallyBasedMaterial) {
        for side: Float in [-1, 1] {
            let c = top + [side * 0.5 * s, 0.18 * s, 0]
            let loop = (0...28).map { i -> SIMD3<Float> in
                let a = Float(i) / 28 * 2 * .pi
                return c + [-side * 0.5 * s * cos(a), 0.28 * s * sin(a), 0.1 * s * sin(a)]
            }
            root.addChild(ModelEntity(mesh: MeshKit.tube(loop, radius: 0.09 * s, sides: 10), materials: [mat]))
        }
        let knot = ModelEntity(mesh: .generateSphere(radius: 0.14 * s), materials: [mat])
        knot.position = top + [0, 0.18 * s, 0]
        root.addChild(knot)
    }

    /// 상자 + 리본 십자 + 나비 매듭
    static func gift(_ root: Entity, size: SIMD3<Float>, box: PhysicallyBasedMaterial, ribbon: PhysicallyBasedMaterial, bow: Float) {
        let b = ModelEntity(mesh: .generateBox(size: size, cornerRadius: min(size.x, size.y) * 0.02), materials: [box])
        b.position.y = size.y / 2
        let w = max(0.008, size.x * 0.13)
        let r1 = ModelEntity(mesh: .generateBox(size: [size.x + 0.004, size.y + 0.004, w]), materials: [ribbon])
        let r2 = ModelEntity(mesh: .generateBox(size: [w, size.y + 0.004, size.z + 0.004]), materials: [ribbon])
        r1.position.y = size.y / 2; r2.position.y = size.y / 2
        root.addChild(b); root.addChild(r1); root.addChild(r2)
        addBow(root, at: [0, size.y, 0], size: bow, mat: ribbon)
    }

    /// 같은 재질끼리 모은 꼭짓점 묶음 (밑바닥 가운데가 원점)
    struct BakedPart {
        var pos: [SIMD3<Float>], nor: [SIMD3<Float>], uv: [SIMD2<Float>], idx: [UInt32]
        let material: RealityKit.Material
    }

    /// 트리에 수백 개를 달 때: 한 오너먼트의 부품들을 재질별로 모아 꼭짓점 묶음으로 바꿔요 (종류마다 한 메시로 구워 가볍게 그리려고)
    static func bake(_ kind: DecorKind, rows: Int = 24) -> (parts: [BakedPart], height: Float) {
        let root = make(kind, rows: rows)
        var parts: [BakedPart] = [], keys: [String] = []
        func key(_ m: RealityKit.Material) -> String {
            guard let p = m as? PhysicallyBasedMaterial else { return UUID().uuidString }
            return "\(p.baseColor.tint)|\(p.roughness.scale)|\(p.metallic.scale)|\(p.emissiveIntensity)|\(p.baseColor.texture == nil)|\(p.blending)"
        }
        func walk(_ e: Entity) {
            if let model = e.components[ModelComponent.self] {
                let m = e.transformMatrix(relativeTo: root)
                let n3 = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                       SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                       SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
                for inst in model.mesh.contents.models {
                    for part in inst.parts {
                        guard let idx = part.triangleIndices?.elements, !model.materials.isEmpty else { continue }
                        let p = part.positions.elements
                        let n = part.normals?.elements ?? Array(repeating: SIMD3<Float>(0, 1, 0), count: p.count)
                        let uv = part.textureCoordinates?.elements ?? Array(repeating: SIMD2<Float>(0, 0), count: p.count)
                        let mat = model.materials[min(part.materialIndex, model.materials.count - 1)]
                        let wp = p.map { v -> SIMD3<Float> in let w = m * SIMD4(v, 1); return SIMD3(w.x, w.y, w.z) }
                        let wn = n.map { v -> SIMD3<Float> in let w = n3 * v; return simd_length(w) > 0 ? simd_normalize(w) : SIMD3<Float>(0, 1, 0) }
                        let k = key(mat)
                        if let i = keys.firstIndex(of: k) {
                            let base = UInt32(parts[i].pos.count)
                            parts[i].pos += wp; parts[i].nor += wn; parts[i].uv += uv; parts[i].idx += idx.map { $0 + base }
                        } else {
                            keys.append(k)
                            parts.append(BakedPart(pos: wp, nor: wn, uv: uv, idx: idx, material: mat))
                        }
                    }
                }
            }
            e.children.forEach(walk)
        }
        walk(root)
        let all = parts.flatMap(\.pos)
        guard !all.isEmpty else { return ([], 0) }
        let lo = all.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
        let hi = all.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        let shift = SIMD3<Float>((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2)
        for i in parts.indices { parts[i].pos = parts[i].pos.map { $0 - shift } }
        return (parts, hi.y - lo.y)
    }

    static func make(_ kind: DecorKind, rows: Int = 64) -> Entity {
        let root = Entity()
        let mat = material(kind)
        let satinRed = pbr([0.72, 0.03, 0.06], metal: 0, rough: 0.3)
        let satinGold = pbr([0.9, 0.7, 0.35], metal: 0.8, rough: 0.3)
        // 돌림 모양 오너먼트 (공, 물방울, 피니얼, 종, 고드름)
        if let p = kind.profile, let mesh = revolve(kind, rows: rows) {
            root.addChild(ModelEntity(mesh: mesh, materials: [mat]))
            let topR = p.r(1)
            switch kind {
            case .bellGold:
                let clapper = ModelEntity(mesh: .generateSphere(radius: 0.011), materials: [mat])
                clapper.position.y = 0.01
                root.addChild(clapper)
                addHook(root, top: p.h, capR: 0.009)
            case .icicleGlass:
                addHook(root, top: p.h, capR: topR + 0.002, silver: true)
            case .dropGold, .finialRed:
                addHook(root, top: p.h, capR: max(0.007, topR + 0.002))
            default:
                addHook(root, top: p.h, capR: 0.011, silver: kind == .ballSilver || kind == .ballPearl)
            }
            return root
        }
        switch kind {
        case .starGold:
            // 도톰한 입체 별 (앞뒤로 볼록), 위쪽 꼭짓점에 고리
            let c = SIMD3<Float>(0, 0.057, 0)
            let front = c + [0, 0, 0.016], back = c + [0, 0, -0.016]
            let rim = (0..<10).map { i -> SIMD3<Float> in
                let a = Float.pi / 2 + Float(i) * .pi / 5, rr: Float = i % 2 == 0 ? 0.07 : 0.03
                return c + [cos(a) * rr, sin(a) * rr, 0]
            }
            var tris: [SIMD3<Float>] = []
            for i in 0..<10 { let a = rim[i], b = rim[(i + 1) % 10]; tris += [front, a, b, back, b, a] }
            if let mesh = DomeLights.flatMesh(tris, name: "OrnamentStar") { root.addChild(ModelEntity(mesh: mesh, materials: [mat])) }
            addHook(root, top: c.y + 0.069, capR: 0)
        case .snowflakeSilver:
            // 여섯 갈래 눈꽃: 갈래마다 잔가지 두 쌍, 가운데 육각 판
            let c = SIMD3<Float>(0, 0.085, 0)
            for k in 0..<6 {
                let a = Float.pi / 2 + Float(k) * .pi / 3
                let dir = SIMD3<Float>(cos(a), sin(a), 0)
                root.addChild(ModelEntity(mesh: MeshKit.tube([c, c + dir * 0.075], radius: 0.0032, sides: 8, cap: true), materials: [mat]))
                for (at, len) in [(Float(0.035), Float(0.022)), (0.055, 0.015)] {
                    let base = c + dir * at
                    for s: Float in [-1, 1] {
                        let b = a + s * 0.95
                        let bd = SIMD3<Float>(cos(b), sin(b), 0)
                        root.addChild(ModelEntity(mesh: MeshKit.tube([base, base + bd * len], radius: 0.0025, sides: 8, cap: true), materials: [mat]))
                    }
                }
            }
            let hub = ModelEntity(mesh: .generateCylinder(height: 0.006, radius: 0.013), materials: [mat])
            hub.position = c; hub.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            root.addChild(hub)
            addHook(root, top: c.y + 0.075, capR: 0, silver: true)
        case .candyCane:
            // 가지에 갈고리로 거는 지팡이 사탕 (빨강·흰 사선 줄무늬)
            let r: Float = 0.0065
            var path: [SIMD3<Float>] = stride(from: Float(0), through: 0.15, by: 0.01).map { [0, $0, 0] }
            for i in 1...24 {
                let th = Float(i) / 24 * .pi
                path.append([-0.03 + 0.03 * cos(th), 0.15 + 0.03 * sin(th), 0])
            }
            path.append([-0.06, 0.135, 0])
            var cane = PhysicallyBasedMaterial()
            if let tex = caneStripes {
                cane.baseColor = .init(tint: .white, texture: .init(tex))
                cane.emissiveColor = .init(color: .white, texture: .init(tex)); cane.emissiveIntensity = 0.3
                let k = 1 / (2 * .pi * r / MeshKit.speckleTile)          // 한 바퀴에 무늬 한 장
                cane.textureCoordinateTransform = .init(offset: .zero, scale: [k, k])
            } else {
                cane.baseColor = .init(tint: UIColor(red: 0.85, green: 0.05, blue: 0.08, alpha: 1))
            }
            cane.roughness = .init(scale: 0.15); cane.clearcoat = .init(scale: 1); cane.clearcoatRoughness = .init(scale: 0.05)
            root.addChild(ModelEntity(mesh: MeshKit.tube(path, radius: r, sides: 16, cap: true), materials: [cane]))
            let end = ModelEntity(mesh: .generateSphere(radius: r), materials: [cane])
            root.addChild(end)
        case .miniGift:
            gift(root, size: [0.075, 0.075, 0.075], box: mat, ribbon: satinRed, bow: 0.03)
            addHook(root, top: 0.075 + 0.03, capR: 0)
        case .giftRed, .giftGold, .giftWhite, .giftGreen:
            let size: SIMD3<Float> = kind == .giftRed ? [0.3, 0.27, 0.3] : kind == .giftGold ? [0.34, 0.2, 0.26]
                : kind == .giftWhite ? [0.26, 0.21, 0.26] : [0.36, 0.16, 0.24]
            let ribbon = kind == .giftGold ? pbr([0.03, 0.2, 0.09], metal: 0, rough: 0.3) : kind == .giftWhite ? satinRed : satinGold
            gift(root, size: size, box: mat, ribbon: ribbon, bow: 0.1)
        case .lantern:
            let frame = ModelEntity(mesh: .generateBox(size: [0.2, 0.42, 0.2], cornerRadius: 0.01), materials: [mat])
            frame.position.y = 0.21
            frame.components.set(OpacityComponent(opacity: 0.85))
            root.addChild(frame)
        default:   // 리스
            let ring = (0...48).map { i -> SIMD3<Float> in
                let a = Float(i) / 48 * 2 * .pi
                return [0.24 * cos(a), 0.3 + 0.24 * sin(a), 0]
            }
            root.addChild(ModelEntity(mesh: MeshKit.tube(ring, radius: 0.06, sides: 12), materials: [mat]))
            addBow(root, at: [0, 0.04, 0.05], size: 0.12, mat: satinRed)
        }
        return root
    }
}

// MARK: - 장식 탭의 작은 그림 (패널 단추)

struct DecorSwatch: View {
    let kind: DecorKind

    var body: some View {
        let c = kind.finish.color
        let light = Color(red: Double(c.x * 0.5 + 0.5), green: Double(c.y * 0.5 + 0.5), blue: Double(c.z * 0.5 + 0.5))
        let base = Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
        let dark = Color(red: Double(c.x * 0.45), green: Double(c.y * 0.45), blue: Double(c.z * 0.45))
        let fill = LinearGradient(colors: [light, base, dark], startPoint: .topLeading, endPoint: .bottomTrailing)
        let rim = Color.white.opacity(0.45)
        let capColor = Color(red: 0.86, green: 0.7, blue: 0.4)
        Group {
            if let p = kind.profile {
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 1).fill(capColor).frame(width: 6, height: 3)
                    ProfileShape(h: p.h, r: p.r, ridges: kind.ridges.count > 0 && kind.ridges.twist == 0 ? kind.ridges.count : 0)
                        .fill(fill)
                        .overlay(ProfileShape(h: p.h, r: p.r, ridges: 0).stroke(rim, lineWidth: 0.7))
                }
            } else {
                switch kind {
                case .starGold: Image(systemName: "star.fill").resizable().scaledToFit().foregroundStyle(fill)
                case .snowflakeSilver: Image(systemName: "snowflake").resizable().scaledToFit().foregroundStyle(fill)
                case .candyCane:
                    ZStack {
                        CaneShape().stroke(Color(red: 0.85, green: 0.08, blue: 0.1), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        CaneShape().stroke(Color.white, style: StrokeStyle(lineWidth: 5, dash: [2.5, 3.5]))
                    }
                case .lantern:
                    Image(systemName: "flame.fill").resizable().scaledToFit()
                        .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.5), Color(red: 1, green: 0.5, blue: 0.15)],
                                                        startPoint: .top, endPoint: .bottom))
                case .wreath:
                    ZStack(alignment: .bottom) {
                        Circle().strokeBorder(fill, lineWidth: 7).overlay(Circle().stroke(rim, lineWidth: 0.7))
                        Circle().fill(Color(red: 0.8, green: 0.08, blue: 0.1)).frame(width: 9, height: 9)
                    }
                default:   // 선물
                    Image(systemName: "gift.fill").resizable().scaledToFit().foregroundStyle(fill)
                }
            }
        }
        .padding(2)
    }
}

/// 돌림 모양 오너먼트의 옆모습 (3D 모양과 같은 윤곽)
struct ProfileShape: Shape {
    let h: Float
    let r: (Float) -> Float
    var ridges = 0

    func path(in rect: CGRect) -> Path {
        let n = 48
        let samples = (0...n).map { i -> (Float, Float) in let t = Float(i) / Float(n); return (t, r(t)) }
        let maxR = max(0.001, samples.map(\.1).max() ?? 0.001)
        let k = min(Float(rect.height) / h, Float(rect.width) / (2 * maxR))
        let cx = Float(rect.midX), bottom = Float(rect.midY) + h * k / 2
        var path = Path()
        for (i, s) in samples.enumerated() {
            let p = CGPoint(x: CGFloat(cx + s.1 * k), y: CGFloat(bottom - s.0 * h * k))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        for s in samples.reversed() { path.addLine(to: CGPoint(x: CGFloat(cx - s.1 * k), y: CGFloat(bottom - s.0 * h * k))) }
        path.closeSubpath()
        // 세로 골: 앞에서 보이는 골 몇 줄
        if ridges > 0 {
            for j in 1..<(ridges / 2) {
                let f = cos(Float(j) / Float(ridges / 2) * .pi)
                var line = Path()
                for (i, s) in samples.enumerated() {
                    let p = CGPoint(x: CGFloat(cx + f * s.1 * k), y: CGFloat(bottom - s.0 * h * k))
                    if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
                path.addPath(line.strokedPath(.init(lineWidth: 0.6)))
            }
        }
        return path
    }
}

/// 지팡이 사탕 옆모습
struct CaneShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let cx = rect.minX + w * 0.42, cy = rect.minY + h * 0.32, r = w * 0.2
        var p = Path()
        p.move(to: CGPoint(x: cx + r, y: rect.maxY - 3))
        p.addLine(to: CGPoint(x: cx + r, y: cy))
        for i in 1...16 {
            let th = CGFloat(i) / 16 * .pi
            p.addLine(to: CGPoint(x: cx + r * cos(th), y: cy - r * sin(th)))
        }
        p.addLine(to: CGPoint(x: cx - r, y: cy + h * 0.1))
        return p
    }
}

@MainActor
enum Decor {
    struct Placed: Codable { let kind: DecorKind; var position: [Float]; var yaw: Float }
    struct Falling { let e: Entity; var v: Float; let floor: Float }
    /// 가지에 걸린 직후 고리를 축으로 살랑 흔들리다 멈춰요
    struct Swing { let e: Entity; let pivot: SIMD3<Float>; let axis: SIMD3<Float>; let rest: simd_quatf; let length: Float; let amp: Float; var t: Float }

    static var templates: [DecorKind: Entity] = [:]
    static var placed: [ObjectIdentifier: (Entity, DecorKind)] = [:]
    static weak var selected: Entity?
    static var grab: (entity: Entity, offset: SIMD3<Float>)?
    static var rotateStart: Float?
    static var falling: [Falling] = []
    static var swings: [Swing] = []
    /// 트리 잎 표면에서 이 거리(m) 안에서 놓으면 가지에 걸려요
    static let hangReach: Float = 1.0
    /// 집은 장식이 이만큼(초) 움직이지 않으면 손을 놓은 것으로 봐요 (제스처 끝 신호가 안 올 때 대비)
    static let releaseAfter: Float = 0.5
    static var stillFor: Float = 0
    static let storeKey = "ChristmasDecor.v1"
    /// 장식 바로 위에 뜨는 이름·지우기 막대 (DecorBar). 집는 순간 보이고, 놓으면 barLinger 초 뒤 사라져요
    static weak var bar: Entity?
    static var barHideIn: Float = 0
    static let barLinger: Float = 3

    static func loadTemplates() async {
        for kind in DecorKind.allCases {
            let e: Entity
            if let asset = kind.asset, let model = try? await Entity(named: asset, in: .main) { e = model } else { e = Ornaments.make(kind) }
            normalize(e, height: kind.height)
            templates[kind] = e
        }
    }

    /// 에셋마다 단위가 달라서 실제 크기로 맞추고, 바닥 중심을 원점에 둬요
    static func normalize(_ e: Entity, height: Float) {
        let b = e.visualBounds(relativeTo: e)
        guard b.extents.y > 0 else { return }
        let s = height / b.extents.y
        let holder = Entity()
        let inner = e.clone(recursive: true)
        inner.scale = SIMD3(repeating: s)
        inner.position = -SIMD3(b.center.x, b.min.y, b.center.z) * s
        e.children.removeAll()
        e.components.remove(ModelComponent.self)
        holder.addChild(inner)
        e.addChild(holder)
    }

    static func makeInteractive(_ e: Entity) {
        let b = e.visualBounds(relativeTo: e)
        let size = max(b.extents, SIMD3(repeating: 0.06))
        e.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: size).offsetBy(translation: b.center)]))
        e.components.set(InputTargetComponent())
        e.components.set(HoverEffectComponent())
        e.components.set(GroundingShadowComponent(castsShadow: true))
    }

    /// 장식 하나를 정원에 놓아요 (정원 좌표)
    @discardableResult
    static func add(_ kind: DecorKind, at p: SIMD3<Float>) -> Entity? {
        guard let garden = Christmas.garden, let t = templates[kind] else { return nil }
        let e = t.clone(recursive: true)
        e.name = "Decor_" + kind.rawValue
        garden.addChild(e)
        makeInteractive(e)
        StudioLilyScene.lit(e)
        // 애니메이션이 재생되지 않아도 실제 크기로 보이도록 바로 놓아요
        e.position = p
        e.scale = .one
        placed[ObjectIdentifier(e)] = (e, kind)
        return e
    }

    /// 패널에서 고르면 지금 내가 바라보는 쪽, 가슴 높이에 나타나요 (걸어서 옮겨 가도 내 앞에)
    static func spawn(_ kind: DecorKind) {
        guard let garden = Christmas.garden else { return }
        let at = HUDFollow.inFront(distance: 0.6, below: 0.25, right: 0.1) ?? [0.1, 1.35, -0.6]
        guard let e = add(kind, at: garden.convert(position: at, from: nil)) else { return }
        select(e)
        save()
    }

    static func root(of entity: Entity) -> Entity? {
        var cur: Entity? = entity
        while let c = cur {
            if placed[ObjectIdentifier(c)] != nil { return c }
            cur = c.parent
        }
        return nil
    }
    static func owns(_ entity: Entity) -> Bool { root(of: entity) != nil }

    /// 장식을 고르면 그 위에 이름과 지우기 막대가 떠요
    static func select(_ e: Entity?) {
        selected = e
        if let e { showBar(e) } else { hideBar() }
    }

    static func showBar(_ e: Entity) {
        guard let kind = placed[ObjectIdentifier(e)]?.1 else { return }
        ChristmasModel.shared.heldDecor = kind
        barHideIn = barLinger
        bar?.isEnabled = true
        placeBar()
    }

    static func hideBar() {
        bar?.isEnabled = false
        ChristmasModel.shared.heldDecor = nil
    }

    /// 막대는 장식 꼭대기 바로 위에 (늘 나를 보도록 BillboardComponent)
    static func placeBar() {
        guard let bar, let e = selected else { return }
        let b = e.visualBounds(relativeTo: nil)
        bar.setPosition([b.center.x, b.max.y + 0.07, b.center.z], relativeTo: nil)
    }

    /// 집고 움직이기 (장면 좌표)
    static func drag(_ entity: Entity, start: SIMD3<Float>, current: SIMD3<Float>) {
        guard let e = root(of: entity) else { return }
        if grab == nil || grab?.entity !== e {
            grab = (e, e.position(relativeTo: nil) - current)
            falling.removeAll { $0.e === e }
            swings.removeAll { $0.e === e }
            select(e)
        }
        e.setPosition(current + (grab?.offset ?? .zero), relativeTo: nil)
        stillFor = 0
    }

    static func endDrag() {
        guard let g = grab else { return }
        grab = nil
        barHideIn = barLinger
        if let kind = placed[ObjectIdentifier(g.entity)]?.1 {
            if kind.hangsOnTree {
                _ = hang(g.entity, length: kind.height)
            } else if kind.restsOnGround {
                settleNearTree(g.entity)
                falling.append(Falling(e: g.entity, v: 0, floor: groundHeight(at: g.entity.position)))
            }
        }
        save()
    }

    /// 트리 가까이에서 놓은 오너먼트를 가장 가까운 가지 끝에 걸어요: 고리가 가지 끝에 걸리고 공은 그 아래로 늘어져요.
    /// 트리 속으로 밀어 넣었으면 같은 방향의 잎 표면으로 꺼내서 걸어요. 트리에서 멀면 그 자리에 그대로 둬요 (false)
    @discardableResult
    static func hang(_ e: Entity, length: Float, amp: Float = 0.22) -> Bool {
        guard let s = TreeDecor.surface, !s.tips.isEmpty else { return false }
        var q = e.position + [0, length, 0]                       // 오너먼트 고리 위치 (원점은 공 밑바닥)
        q.y = min(max(q.y, s.minY + (s.maxY - s.minY) * 0.06), s.minY + (s.maxY - s.minY) * 0.88)
        let flat = SIMD2(q.x - s.center.x, q.z - s.center.z)
        let r = simd_length(flat), R = s.radius(at: q.y)
        // 트리 근처(잎 표면에서 2.5m 안)에서 놓으면, 트리 중심 쪽으로 같은 방향·같은 높이의 잎 표면에 붙여요
        // (트리가 커서 손이 잎까지 닿지 않아도 바라보고 놓은 자리에 걸리게)
        if r < R + 2.5 {
            let d = r > 0.001 ? flat / r : SIMD2<Float>(0, 1)
            q.x = s.center.x + d.x * R; q.z = s.center.z + d.y * R
        }
        var best = s.tips[0], bestD = Float.greatestFiniteMagnitude
        for p in s.tips {
            let d = simd_distance_squared(p, q)
            if d < bestD { bestD = d; best = p }
        }
        guard bestD < hangReach * hangReach else { return false }
        // 고리를 가지 끝에서 살짝 바깥에 걸어 공이 아래 가지 잎에 묻히지 않게
        let o = SIMD2(best.x - s.center.x, best.z - s.center.z)
        let out = simd_length(o) > 0.001 ? SIMD3(o.x, 0, o.y) / simd_length(o) : SIMD3<Float>(0, 0, 1)
        let pivot = best + out * (0.03 + 0.25 * length)
        let rest = simd_quatf(angle: atan2(out.x, out.z), axis: [0, 1, 0])   // 앞면이 트리 바깥을 보게 (별·눈꽃·지팡이 사탕)
        e.position = pivot - [0, length, 0]
        e.orientation = rest
        falling.removeAll { $0.e === e }
        swings.removeAll { $0.e === e }
        swings.append(Swing(e: e, pivot: pivot, axis: out, rest: rest, length: length, amp: amp, t: 0))
        return true
    }

    /// 선물·랜턴을 트리 근처에서 놓으면 트리 밑동 둘레 바닥에 놓여요 (가지 속에 파묻히지도, 발밑에 떨어지지도 않게)
    static func settleNearTree(_ e: Entity) {
        guard let s = TreeDecor.surface else { return }
        let flat = SIMD2(e.position.x - s.center.x, e.position.z - s.center.z)
        let r = simd_length(flat)
        // 아래 가지가 가장 넓게 퍼진 곳(아래쪽 1/4)의 반지름 바로 안쪽: 기존 선물들이 놓인 트리 스커트 가장자리
        let h = s.maxY - s.minY
        let lowest = stride(from: Float(0.02), through: 0.25, by: 0.02).map { s.radius(at: s.minY + h * $0) }.max() ?? 1
        let ring = lowest * 0.85
        // 트리 근처(그 둘레에서 3m 안)에서 놓으면 트리 밑동 둘레 바닥으로 옮겨 놓아요 (너무 안쪽이면 밖으로, 조금 떨어졌으면 트리 쪽으로)
        guard r < ring + 3 else { return }
        let d = r > 0.001 ? flat / r : SIMD2<Float>(0, 1)
        e.position.x = s.center.x + d.x * ring
        e.position.z = s.center.z + d.y * ring
    }

    /// 손목을 돌리면 장식이 제자리에서 돌아요
    static func rotate(_ entity: Entity, angle: Float) {
        guard let e = root(of: entity) else { return }
        swings.removeAll { $0.e === e }
        if rotateStart == nil { rotateStart = yaw(of: e); select(e) }
        e.orientation = simd_quatf(angle: (rotateStart ?? 0) + angle, axis: [0, 1, 0])
    }
    static func endRotate() { rotateStart = nil; barHideIn = barLinger; save() }

    static func yaw(of e: Entity) -> Float {
        let f = e.orientation.act([0, 0, 1])
        return atan2(f.x, f.z)
    }

    /// 정원 바닥 높이: 화단 흙 위는 0.3m, 길과 광장은 0
    static func groundHeight(at p: SIMD3<Float>) -> Float {
        let r = simd_length(SIMD2(p.x, p.z))
        if r > 1.9 && r < 5.95 && abs(p.x) > 1.0 && abs(p.z) > 1.0 { return 0.3 }
        if r < 1.5 { return 0.58 }                    // 분수 수반 가장자리
        return 0
    }

    static func update(dt: Float) {
        // 집은 채 손을 놓았는데 제스처 끝 신호가 안 오면, 잠깐 멈춘 뒤 놓은 것으로 처리해요
        if grab != nil, rotateStart == nil {
            stillFor += dt
            if stillFor > releaseAfter { endDrag() }
        }
        var landed = false
        for i in falling.indices.reversed() {
            var f = falling[i]
            f.v += 9.8 * dt
            var p = f.e.position
            p.y -= f.v * dt
            if p.y <= f.floor { p.y = f.floor; falling.remove(at: i); landed = true } else { falling[i] = f }
            f.e.position = p
        }
        // 떨어져 바닥에 닿은 자리를 저장해요 (놓은 순간 공중 위치로 저장돼 다음에 떠 있지 않게)
        if landed { save() }
        // 가지에 걸린 오너먼트: 고리를 축으로 옆으로 살짝 흔들리다 잦아들어요 (가지가 휘청이는 느낌)
        for i in swings.indices.reversed() {
            swings[i].t += dt
            let w = swings[i]
            let angle = w.amp * exp(-w.t * 1.7) * sin(w.t * 2 * .pi * 1.6)
            let q = simd_quatf(angle: w.t > 3 ? 0 : angle, axis: w.axis)
            w.e.position = w.pivot + q.act([0, -w.length, 0])
            w.e.orientation = q * w.rest
            if w.t > 3 { swings.remove(at: i) }
        }
        // 이름·지우기 막대: 잡고 있는 동안은 계속, 놓으면 몇 초 뒤 사라져요
        if let bar, bar.isEnabled {
            if selected == nil { hideBar(); return }
            if grab == nil && rotateStart == nil { barHideIn -= dt }
            if barHideIn <= 0 { hideBar() } else { placeBar() }
        }
    }

    static func deleteSelected() {
        guard let e = selected else { return }
        swings.removeAll { $0.e === e }; falling.removeAll { $0.e === e }
        placed[ObjectIdentifier(e)] = nil
        e.removeFromParent()
        select(nil)
        save()
    }

    static func deleteAll() {
        for (_, v) in placed { v.0.removeFromParent() }
        placed.removeAll(); swings.removeAll(); falling.removeAll()
        select(nil)
        save()
    }

    static func save() {
        let list = placed.values.map { e, kind in
            Placed(kind: kind, position: [e.position.x, e.position.y, e.position.z], yaw: yaw(of: e))
        }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: storeKey) }
        ChristmasModel.shared.decorCount = placed.count
    }

    static func restore(in garden: Entity) {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let list = try? JSONDecoder().decode([Placed].self, from: data) else { return }
        for item in list {
            guard let t = templates[item.kind] else { continue }
            let e = t.clone(recursive: true)
            e.name = "Decor_" + item.kind.rawValue
            e.position = SIMD3(item.position[0], item.position[1], item.position[2])
            e.orientation = simd_quatf(angle: item.yaw, axis: [0, 1, 0])
            garden.addChild(e)
            makeInteractive(e)
            placed[ObjectIdentifier(e)] = (e, item.kind)
        }
        ChristmasModel.shared.decorCount = placed.count
    }
}

// MARK: - 소리 (분수 물소리, 캐롤)

@MainActor
enum Soundscape {
    static var fountain: AudioPlaybackController?
    static var carols: AudioPlaybackController?

    /// 캐롤: 온실 스피커에서 은은하게 흐르는 오르골 연주 (저작권이 끝난 옛 캐롤 4곡을 Blender/make_sounds.py 가 연주해 만든 파일)
    /// 4분 45초짜리라 통째로 풀면 메모리를 100MB 가까이 써요 → 재생하면서 조금씩 읽어요(.stream)
    static func startCarols(in root: Entity) async {
        guard let resource = try? await AudioFileResource(named: "Carols.m4a", configuration: .init(loadingStrategy: .stream, shouldLoop: true)) else {
            print("Soundscape: Carols.m4a 를 불러오지 못했어요"); return
        }
        let speaker = Entity()
        speaker.name = "Carols"
        speaker.components.set(ChannelAudioComponent(gain: 0))   // 어디서나 같은 크기로 들리는 배경 음악
        root.addChild(speaker)
        pending.append((speaker, resource, true))
    }

    /// 장면이 화면(RealityView)에 붙기 전에 playAudio를 부르면 소리가 나지 않아요 → 모아 뒀다가 붙은 뒤에 재생해요
    static var pending: [(entity: Entity, resource: AudioFileResource, isCarol: Bool)] = []

    static func startPending() {
        for p in pending {
            let c = p.entity.playAudio(p.resource)
            if p.isCarol { carols = c } else { fountain = c }
        }
        pending.removeAll()
        apply()
    }

    /// 0...1 → 데시벨 (1이면 0dB)
    static func decibels(_ v: Float) -> Double { Double(20 * log10(max(0.001, v))) }

    static func apply() {
        let m = ChristmasModel.shared
        fountain?.gain = decibels(m.fountainVolume)
        if let carols {
            carols.gain = decibels(m.carolVolume) - 3          // 시연 공간에서도 들리는 배경 음악 크기 (예전 -9는 묻혔어요)
            if m.carolsOn { if !carols.isPlaying { carols.play() } } else if carols.isPlaying { carols.pause() }
        }
    }
}

// MARK: - 시간 (time.apple.com, NTP)

@MainActor
enum TimeService {
    /// 기기 시계에 더하면 정확한 시각이 되는 값 (초)
    static var offset: TimeInterval = 0
    static var started = false

    static func start() {
        guard !started else { return }
        started = true
        Task {
            if let o = await NTP.offset(host: "time.apple.com") {
                offset = o
                ChristmasModel.shared.timeSource = "time.apple.com"
            } else {
                ChristmasModel.shared.timeSource = "기기 시계 (time.apple.com 연결 실패)"
            }
            while true {
                ChristmasModel.shared.now = Date().addingTimeInterval(offset)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

/// 아주 작은 SNTP 클라이언트 (RFC 4330). 서버 시각과 기기 시각의 차이를 돌려줘요
enum NTP {
    static func offset(host: String, timeout: TimeInterval = 4) async -> TimeInterval? {
        await withCheckedContinuation { (cont: CheckedContinuation<TimeInterval?, Never>) in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: 123, using: .udp)
            let queue = DispatchQueue(label: "ntp")
            var finished = false
            func finish(_ v: TimeInterval?) {
                queue.async {
                    guard !finished else { return }
                    finished = true
                    conn.cancel()
                    cont.resume(returning: v)
                }
            }
            conn.stateUpdateHandler = { state in
                if case .failed = state { finish(nil) }
            }
            conn.start(queue: queue)
            var packet = [UInt8](repeating: 0, count: 48)
            packet[0] = 0x1B                                  // LI 0, 버전 3, 클라이언트 모드
            let t1 = Date()
            conn.send(content: Data(packet), completion: .contentProcessed { err in
                if err != nil { finish(nil) }
            })
            conn.receiveMessage { data, _, _, _ in
                let t4 = Date()
                guard let d = data, d.count >= 48 else { finish(nil); return }
                func ts(_ i: Int) -> TimeInterval {
                    let b = [UInt8](d)
                    let sec = UInt32(b[i]) << 24 | UInt32(b[i+1]) << 16 | UInt32(b[i+2]) << 8 | UInt32(b[i+3])
                    let frac = UInt32(b[i+4]) << 24 | UInt32(b[i+5]) << 16 | UInt32(b[i+6]) << 8 | UInt32(b[i+7])
                    return TimeInterval(sec) - 2_208_988_800 + TimeInterval(frac) / 4_294_967_296
                }
                let t2 = ts(32), t3 = ts(40)
                let o = ((t2 - t1.timeIntervalSince1970) + (t3 - t4.timeIntervalSince1970)) / 2
                finish(o)
            }
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}

// MARK: - 날씨 (Google Weather API)

@MainActor
enum WeatherService {
    struct Response: Decodable {
        struct Condition: Decodable {
            struct Text: Decodable { let text: String? }
            let type: String?
            let description: Text?
        }
        struct Temp: Decodable { let degrees: Double? }
        struct Wind: Decodable {
            struct Speed: Decodable { let value: Double? }
            struct Direction: Decodable { let degrees: Double? }
            let speed: Speed?
            let direction: Direction?
        }
        let weatherCondition: Condition?
        let temperature: Temp?
        let wind: Wind?
    }

    static let locator = Locator()

    /// Info.plist 의 GoogleWeatherAPIKey (Google Cloud 콘솔에서 Weather API 를 켜고 만든 키)
    static var apiKey: String? {
        let k = Bundle.main.object(forInfoDictionaryKey: "GoogleWeatherAPIKey") as? String
        return (k?.isEmpty ?? true) || k!.hasPrefix("$(") ? nil : k
    }

    static func refresh() async {
        guard ChristmasSettings.liveWeather else { return }
        let m = ChristmasModel.shared
        guard let key = apiKey else {
            m.weatherStatus = "Google Weather API 키가 없어요 (Info.plist의 GoogleWeatherAPIKey)"
            return
        }
        m.weatherStatus = "날씨 불러오는 중…"
        let loc = await locator.current()
        var c = URLComponents(string: "https://weather.googleapis.com/v1/currentConditions:lookup")!
        c.queryItems = [
            .init(name: "key", value: key),
            .init(name: "location.latitude", value: String(loc.latitude)),
            .init(name: "location.longitude", value: String(loc.longitude)),
            .init(name: "languageCode", value: "ko"),
        ]
        do {
            let (data, resp) = try await URLSession.shared.data(from: c.url!)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                m.weatherStatus = "날씨를 받지 못했어요 (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0))"
                return
            }
            let r = try JSONDecoder().decode(Response.self, from: data)
            let type = r.weatherCondition?.type ?? ""
            let text = r.weatherCondition?.description?.text ?? type
            let temp = r.temperature?.degrees.map { String(format: "%.0f°", $0) } ?? ""
            m.weatherLine = "\(text) \(temp)"
            m.weatherTemp = temp
            m.weatherIsFallback = loc.isFallback
            m.weatherWind = r.wind?.speed?.value.map { String(format: "바람 %.0fm/s", $0 / 3.6) } ?? ""
            m.weatherStatus = ""
            if m.useLiveWeather {
                m.snowStyle = Snowfall.style(forWeather: type)
                if let deg = r.wind?.direction?.degrees { m.windAngle = Float(deg * .pi / 180) }
                if let kmh = r.wind?.speed?.value { m.windStrength = Float(min(2.5, max(0.3, kmh / 12))) }
            }
        } catch {
            m.weatherStatus = "날씨를 받지 못했어요"
        }
    }
}

#if !LIVE_WEATHER_LOCATION
/// 이번 버전은 날씨를 빼 두어서 위치를 묻지 않아요. 항상 기본 위치를 돌려줘요.
@MainActor
final class Locator {
    struct Spot { let latitude: Double; let longitude: Double; let isFallback: Bool }
    func current() async -> Spot {
        Spot(latitude: ChristmasSettings.fallbackLatitude,
             longitude: ChristmasSettings.fallbackLongitude, isFallback: true)
    }
}
#else
/// 현재 위치 (허락하지 않으면 서울 시청으로)
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    struct Spot { let latitude: Double; let longitude: Double; let isFallback: Bool }
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<Spot, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func current() async -> Spot {
        let fallback = Spot(latitude: ChristmasSettings.fallbackLatitude,
                            longitude: ChristmasSettings.fallbackLongitude, isFallback: true)
        switch manager.authorizationStatus {
        case .denied, .restricted: return fallback
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        return await withCheckedContinuation { cont in
            waiting.append(cont)
            manager.requestLocation()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                self?.resolve(fallback)
            }
        }
    }

    private func resolve(_ s: Spot) {
        let w = waiting
        waiting.removeAll()
        w.forEach { $0.resume(returning: s) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        let s = Spot(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude, isFallback: false)
        Task { @MainActor in self.resolve(s) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse {
            manager.requestLocation()
        }
    }
}
#endif

// MARK: - HUD 따라오기

/// 크리스마스 HUD가 나를 따라와요: 내 머리 위치·방향(ARKit 기기 위치)을 보고,
/// 걸어서 30cm 넘게 움직이거나 50도 넘게 돌아서 잠깐 있으면 HUD가 다시 내 오른쪽 앞 같은 자리로 부드럽게 와요.
/// 조금 몸을 기울이거나 HUD 쪽으로 고개를 돌리는 정도로는 움직이지 않아서 손으로 누르기 편해요.
@MainActor
enum HUDFollow {
    static weak var panel: Entity?
    /// 머리 기준 HUD 자리: 오른쪽 0.6m (오른손으로 누르기 편하게), 눈보다 0.22m 아래, 앞 0.85m. 나를 향해 0.55rad 돌아 있어요
    /// 손잡이로 옮기면 바뀌어요 (앱을 다시 켜면 기본 자리로)
    static var offset = SIMD3<Float>(shot("shotHUDX", 0.6), shot("shotHUDY", -0.22), -0.85)
    static var faceTurn: Float = shot("shotHUDTurn", -0.55)
    /// 패널 아래 손잡이: 집어서 옮기면 그 자리가 내 기준 새 자리가 돼요
    static weak var handle: Entity?
    static var dragging: SIMD3<Float>?   // 집은 순간의 패널 위치
    static let fallbackPosition = SIMD3<Float>(shot("shotHUDX", 0.6), 1.52 + shot("shotHUDY", -0.22), -0.85)
    static let fallbackOrientation = simd_quatf(angle: shot("shotHUDTurn", -0.55), axis: [0, 1, 0])
    /// 스크린샷용: 시뮬레이터에서만 실행 인자로 패널 자리를 바꿀 수 있어요 (시야가 좁아서 패널이 잘리기 때문).
    /// 예) xcrun simctl launch <기기> <번들 ID> -shotHUDX 0.3 -shotHUDY -0.12 -shotHUDTurn -0.3
    /// 실제 기기 빌드에서는 항상 기본값을 써요.
    static func shot(_ key: String, _ value: Float) -> Float {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.object(forKey: key) != nil { return UserDefaults.standard.float(forKey: key) }
        #endif
        return value
    }
    /// 이만큼 걸어가면 따라와요 (m)
    static let moveReach: Float = 0.3
    /// 이만큼 돌아선 채로 turnHold 초가 지나면 따라 돌아와요 (rad)
    static let turnReach: Float = 0.9
    static let turnHold: Float = 0.4

    static let session = ARKitSession()
    static let world = WorldTrackingProvider()
    static var running = false
    /// 지금 HUD가 기대고 있는 내 자리(머리 위치, 바라보는 방향)와 그쪽으로 가는 목표
    static var cur: (pos: SIMD3<Float>, yaw: Float)?
    static var goal: (pos: SIMD3<Float>, yaw: Float)?
    static var moving = false, turning = false
    static var turnedFor: Float = 0

    static func start() async {
        guard !running, WorldTrackingProvider.isSupported else { return }
        do {
            try await session.run([world])
            running = true
        } catch {
            print("HUDFollow: 기기 위치를 받을 수 없어요 (\(error)). HUD는 처음 자리에 머물러요")
        }
    }

    /// 지금 내 머리 위치와 바라보는 방향 (몰입 공간 좌표). 못 받으면 nil
    static func head() -> (pos: SIMD3<Float>, yaw: Float)? {
        guard running, world.state == .running,
              let a = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), a.isTracked else { return nil }
        let m = a.originFromAnchorTransform
        let f = -SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let yaw = abs(f.x) + abs(f.z) > 0.001 ? atan2(-f.x, -f.z) : (cur?.yaw ?? 0)
        return (SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z), yaw)
    }

    /// 내 앞 distance m, 눈보다 below m 아래, 오른쪽으로 right m 인 곳 (몰입 공간 좌표). 기기 위치를 못 받으면 nil
    static func inFront(distance: Float, below: Float, right: Float = 0) -> SIMD3<Float>? {
        guard let h = head() else { return nil }
        let q = simd_quatf(angle: h.yaw, axis: [0, 1, 0])
        return h.pos + q.act([right, -below, -distance])
    }

    static func angle(_ a: Float) -> Float { atan2(sin(a), cos(a)) }

    static func update(dt raw: Float) {
        guard let panel else { return }
        placeHandle()
        guard dragging == nil, let h = head() else { return }
        let dt = min(raw, 0.05)
        guard var g = goal, var c = cur else {
            goal = h; cur = h; place(panel, at: h); return
        }
        // 걸어가면: 머리가 목표에서 moveReach 넘게 벗어나는 순간부터 멈출 때까지 계속 따라가요
        let flat = SIMD2(h.pos.x - g.pos.x, h.pos.z - g.pos.z)
        if simd_length(flat) > moveReach || abs(h.pos.y - g.pos.y) > 0.25 { moving = true }
        if moving { g.pos = h.pos }
        // 돌아서면: turnReach 넘게 돌아선 채 turnHold 초가 지나면 그쪽으로 돌아와요
        if abs(angle(h.yaw - g.yaw)) > turnReach { turnedFor += dt } else { turnedFor = 0 }
        if turnedFor > turnHold { turning = true }
        if turning { g.yaw = h.yaw }
        // 부드럽게 다가가요
        let k = 1 - exp(-dt * 4)
        c.pos += (g.pos - c.pos) * k
        c.yaw += angle(g.yaw - c.yaw) * k
        if moving, simd_distance(c.pos, h.pos) < 0.03 { moving = false }
        if turning, abs(angle(c.yaw - h.yaw)) < 0.04 { turning = false; turnedFor = 0 }
        goal = g; cur = c
        place(panel, at: c)
    }

    /// 손잡이는 늘 패널 아래 가장자리 바로 밑에 (패널을 접으면 같이 올라가요)
    static func placeHandle() {
        guard let panel, let handle else { return }
        let b = panel.visualBounds(relativeTo: panel)
        let bottom = (panel as? ViewAttachmentEntity)?.attachment.bounds.min.y ?? b.min.y
        handle.position = [0, bottom - 0.03, 0.005]
    }

    /// 손잡이를 집어 옮기는 중: 패널이 손을 따라와요.
    /// 손 위치는 손잡이(=패널과 함께 움직임) 기준으로 들어오므로, 그동안 패널이 움직인 만큼 빼서 실제 손 위치를 구해요.
    /// 그래서 옮기는 동안에는 패널을 돌리지 않고, 놓을 때 나를 바라보게 돌려요
    static func drag(to hand: SIMD3<Float>, start: SIMD3<Float>) {
        guard let panel else { return }
        let now = panel.position(relativeTo: nil)
        if dragging == nil { dragging = now }
        let panelStart = dragging ?? now
        let realHand = hand - (now - panelStart)
        panel.setPosition(panelStart + (realHand - start), relativeTo: nil)
    }

    /// 놓으면 지금 자리를 내 머리 기준 자리로 기억해요. 걸어가거나 돌아서도 이 자리로 따라와요
    static func endDrag() {
        guard let panel, dragging != nil else { return }
        dragging = nil
        let h = head() ?? cur ?? (pos: SIMD3<Float>(0, 1.5, 0), yaw: 0)
        let q = simd_quatf(angle: h.yaw, axis: [0, 1, 0])
        let p = panel.position(relativeTo: nil)
        offset = q.inverse.act(p - h.pos)
        let d = h.pos - p
        faceTurn = angle(atan2(d.x, d.z) - h.yaw)
        panel.setOrientation(simd_quatf(angle: h.yaw + faceTurn, axis: [0, 1, 0]), relativeTo: nil)
        cur = h; goal = h; moving = false; turning = false; turnedFor = 0
    }

    static func place(_ panel: Entity, at a: (pos: SIMD3<Float>, yaw: Float)) {
        let q = simd_quatf(angle: a.yaw, axis: [0, 1, 0])
        panel.position = a.pos + q.act(offset)
        panel.orientation = simd_quatf(angle: a.yaw + faceTurn, axis: [0, 1, 0])
    }
}

// MARK: - 트리 앞으로 순간이동
//  비전프로를 쓰고 걷지 않아도 되게: 단추를 누르면 정원 전체를 옮겨서
//  트리가 내 바로 앞(입구 쪽 길 위)에 오게 해요. 한 번 더 누르면 처음 자리(입구 통로)로 돌아가요.

@MainActor
enum Teleport {
    static weak var garden: Entity?
    static var home: Transform?
    static var atTree = false

    static func toggle() {
        guard let garden else { return }
        if home == nil { home = garden.transform }
        if atTree {
            if let home { garden.transform = home }
            atTree = false
            return
        }
        guard let tree = garden.findEntity(named: "Tripo_ChristmasTree")
                ?? AssetSwap.root?.children.first(where: { $0.name.hasPrefix("Tripo_ChristmasTree") }) else { return }
        // 정원 좌표에서 트리 자리와 반지름
        let b = tree.visualBounds(relativeTo: garden)
        let c = SIMD3<Float>(b.center.x, 0, b.center.z)
        let radius = max(b.extents.x, b.extents.z) / 2
        // 입구 쪽(처음 서 있던 곳) 방향의 길 위, 트리 가장자리에서 1.2m 떨어진 곳에 서요
        let homeT = home ?? garden.transform
        let startLocal = homeT.matrix.inverse * SIMD4<Float>(0, 0, 0, 1)
        var dir = SIMD3<Float>(startLocal.x, 0, startLocal.z) - c
        if simd_length(dir) < 0.01 { dir = [0, 0, 1] }
        dir = simd_normalize(dir)
        let stand = c + dir * (radius + 1.2)
        // 내 머리 자리와 바라보는 방향 (못 받으면 원점, 앞쪽 -z)
        let h = HUDFollow.head() ?? (pos: SIMD3<Float>(0, 1.6, 0), yaw: 0)
        let fwd = SIMD3<Float>(-sin(h.yaw), 0, -cos(h.yaw))
        let q = simd_quatf(from: -dir, to: fwd)
        var t = Transform()
        t.scale = homeT.scale
        t.rotation = q
        t.translation = SIMD3<Float>(h.pos.x, 0, h.pos.z) - q.act(stand * homeT.scale)
        garden.transform = t
        atTree = true
    }
}

// MARK: - 컨트롤 패널 (HUD)
//  피그마 "Maison Botanique HUD"의 고친 안을 따라요.
//  - 위: 상태 막대 (시각 · 디데이 | 날씨 · 놓은 장식 수 · 조명 밝기)
//  - 가운데: 유리판 한 장, 옆으로 넘기는 쪽 (조명 · 온실 밖 눈 · 장식 · 소리 · 날씨)
//  - 내가 걷거나 돌아서면 HUDFollow 가 내 왼쪽 앞 같은 자리로 데려와요

extension View {
    /// HUD 유리: 조작판과 장식 막대가 같은 유리로 보이게
    func hudGlass(cornerRadius: CGFloat = 44) -> some View {
        glassBackgroundEffect(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// 유리 위의 타일 바탕 (살짝 밝은 판 + 얇은 테두리). hover 는 누를 수 있는 타일에만
    func hudTile(radius: CGFloat = 26, highlighted: Bool = false, hover: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(.white.opacity(0.08), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(highlighted ? 0.9 : 0.14), lineWidth: highlighted ? 2 : 1))
            .contentShape(shape)
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight, isEnabled: hover)
    }
}

enum HUDPage: Int, CaseIterable, Identifiable {
    case lights, snow, decor, sound, weather
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .lights: return String(localized: "조명")
        case .snow: return String(localized: "온실 밖 눈")
        case .decor: return String(localized: "장식")
        case .sound: return String(localized: "소리")
        case .weather: return String(localized: "날씨")
        }
    }
    /// 날씨 쪽은 실제 날씨를 켠 버전에서만 보여요
    static var visible: [HUDPage] { allCases.filter { $0 != .weather || ChristmasSettings.liveWeather } }
}

func hudPercent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }

struct ChristmasPanel: View {
    @State private var model = ChristmasModel.shared
    @State private var page: HUDPage = .lights
    @State private var decorGroup = 0
    @State private var open = true
    /// 길게 눌러 밝기 막대를 연 조명 묶음
    @State private var adjusting: LightGroup?
    @State private var atTree = Teleport.atTree
    @Environment(\.openURL) private var openURL

    static let width: CGFloat = 600
    static let inner: CGFloat = 549
    static let contentHeight: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if open {
                statusBar.padding(.horizontal, 24)
                panel
            } else {
                collapsed
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .animation(.smooth(duration: 0.25), value: open)
    }

    // MARK: 상태 막대

    var statusLeading: some View {
        HStack(spacing: 10) {
            // 시각 위, 오늘 날짜 아래 (두 줄로 좁게)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(model.shortClockText).font(.body.weight(.bold)).monospacedDigit()
                    Text(model.ampmText).font(.caption2.weight(.bold))
                }
                Text(model.todayText).font(.caption.weight(.medium)).opacity(0.85)
            }
            .lineLimit(1).fixedSize()
            dDayBadge
        }
    }

    /// 크리스마스 디데이: 눈에 띄게 붉은 배지 + 날짜
    var dDayBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: "gift.fill").font(.body.weight(.semibold))
            Text(model.dDayText).font(.body.weight(.bold))
        }
        .lineLimit(1).fixedSize()
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Capsule().fill(Color(red: 0.72, green: 0.1, blue: 0.12)))
        .overlay(Capsule().strokeBorder(Color(red: 0.95, green: 0.8, blue: 0.45), lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }

    var indicators: some View {
        HStack(spacing: 12) {
            if ChristmasSettings.liveWeather && model.showWeatherCard && !model.weatherTemp.isEmpty {
                indicator("cloud.snow", model.weatherTemp, label: String(localized: "바깥 기온"))
            }
            // 장식 개수는 반짝임 기호 (선물 기호는 선물 장식에만)
            indicator("sparkles", String(localized: "장식 \(model.decorCount)개"), label: String(localized: "놓은 장식"))
            indicator("lightbulb", String(localized: "조명 \(hudPercent(model.master))"), label: String(localized: "모든 조명"))
        }
        .font(.subheadline.weight(.medium))
    }

    func indicator(_ symbol: String, _ text: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(text)")
    }

    var statusBar: some View {
        HStack {
            statusLeading
            Spacer(minLength: 16)
            indicators
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)   // 밝은 온실 앞에서도 읽히게
    }

    /// 트리 앞으로 이동 / 입구로 돌아가기 단추
    var teleportButton: some View {
        Button {
            Teleport.toggle(); atTree = Teleport.atTree
        } label: {
            Label(atTree ? String(localized: "입구로") : String(localized: "트리로"), systemImage: atTree ? "arrow.uturn.backward" : "arrow.forward")
        }
        .accessibilityLabel(atTree ? String(localized: "입구로 돌아가기") : String(localized: "트리 앞으로 이동"))
    }

    /// 접힌 상태: 상태 막대 한 줄과 펼치기 단추
    var collapsed: some View {
        HStack(spacing: 18) {
            statusLeading
            Capsule().fill(.white.opacity(0.25)).frame(width: 1, height: 22)
            indicators
            teleportButton
            Button { open = true } label: { Image(systemName: "slider.horizontal.3") }
                .buttonBorderShape(.circle)
                .accessibilityLabel(String(localized: "펼치기"))
        }
        .padding(.leading, 28).padding(.trailing, 10).padding(.vertical, 10)
        .glassBackgroundEffect(in: Capsule())
    }

    // MARK: 유리판

    var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(page.title).font(.title2.weight(.bold))
                Spacer()
                teleportButton
                Button { adjusting = nil; open = false } label: { Image(systemName: "chevron.down") }
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(String(localized: "접기"))
            }
            Group {
                switch page {
                case .lights: lights
                case .snow: snow
                case .decor: decor
                case .sound: sound
                case .weather: weather
                }
            }
            .frame(width: Self.inner, height: Self.contentHeight, alignment: .top)
            pageDots
        }
        .padding(.horizontal, 25).padding(.top, 20).padding(.bottom, 12)
        .hudGlass()
        .gesture(swipe)
    }

    func go(_ p: HUDPage) {
        adjusting = nil
        withAnimation(.smooth(duration: 0.25)) { page = p }
    }

    /// 옆으로 밀어 쪽 넘기기 (타일·막대 위에서는 그 조작이 먼저예요)
    var swipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { v in
            let pages = HUDPage.visible
            guard let i = pages.firstIndex(of: page) else { return }
            if v.translation.width < -80, i + 1 < pages.count { go(pages[i + 1]) }
            if v.translation.width > 80, i > 0 { go(pages[i - 1]) }
        }
    }

    var pageDots: some View {
        HStack(spacing: 0) {
            ForEach(HUDPage.visible) { p in
                Button { go(p) } label: {
                    Circle().fill(.white.opacity(p == page ? 1 : 0.35))
                        .frame(width: 8, height: 8)
                        .frame(width: 28, height: 28)
                        .contentShape(.hoverEffect, Circle())
                        .hoverEffect(.highlight)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p.title)
                .accessibilityAddTraits(p == page ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 1쪽 조명

    static let tileW: CGFloat = (inner - 2 * 92 - 2 * 12 - 2 * 12) / 3
    static let tileH: CGFloat = (contentHeight - 12) / 2

    var lights: some View {
        HStack(alignment: .top, spacing: 12) {
            LevelColumn(title: String(localized: "모든 조명"), symbol: "sun.max", value: $model.master)
            // 천장 빛과 주변 반사 빛을 함께 바꿔요 → 하는 일대로 "온실 밝기"
            LevelColumn(title: String(localized: "온실 밝기"), symbol: "lamp.ceiling", value: $model.ambient)
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow { ForEach(LightGroup.allCases.prefix(3)) { LightTile(group: $0, adjusting: $adjusting) } }
                GridRow { ForEach(LightGroup.allCases.suffix(3)) { LightTile(group: $0, adjusting: $adjusting) } }
            }
            .overlay(alignment: .topLeading) {
                if let g = adjusting { adjustCard(g) }
            }
        }
    }

    /// 길게 누른 타일 곁에 뜨는 밝기 막대: 손을 옆으로 움직이면 밝기가 바뀌고, 손가락을 떼면 닫혀요
    func adjustCard(_ g: LightGroup) -> some View {
        let i = CGFloat(LightGroup.allCases.firstIndex(of: g) ?? 0)
        let col = i.truncatingRemainder(dividingBy: 3), row = (i / 3).rounded(.down)
        let gridW = 3 * Self.tileW + 24, cardW: CGFloat = 300, cardH: CGFloat = 118
        let x = min(max(0, col * (Self.tileW + 12) + Self.tileW / 2 - cardW / 2), gridW - cardW)
        let y = row == 0 ? Self.tileH + 8 : Self.tileH + 12 - cardH - 8
        let level = model.levels[g] ?? 1
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(g.label).font(.callout.weight(.semibold))
                Spacer()
                Text(level < 0.005 ? String(localized: "꺼짐") : hudPercent(level)).font(.callout).monospacedDigit()
            }
            FillBar(value: .constant(level), symbol: "lightbulb", height: 40, interactive: false)
            Text(String(localized: "공간 속 \(g.label) 깜빡임 중")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: cardW, height: cardH)
        // 뒤의 타일 글자가 비치지 않게 거의 불투명한 어두운 판
        .background(Color(white: 0.1).opacity(0.96), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .offset(x: x, y: y)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    // MARK: 2쪽 눈

    func option(_ title: String, selected: Bool, height: CGFloat = 48, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(selected ? .black : .white)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(selected ? 0 : 0.14)))
                .contentShape(Capsule())
                .contentShape(.hoverEffect, Capsule())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func sliderTile(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, symbol: String,
                    text: String, dimmed: Bool = false, onEdit: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.callout.weight(.semibold))
                Spacer()
                Text(text).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            FillBar(value: value, range: range, symbol: symbol, onEdit: onEdit)
                .opacity(dimmed ? 0.45 : 1)
        }
        .padding(.horizontal, 19).padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .hudTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) / 10
            let v = value.wrappedValue + (dir == .increment ? step : -step)
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, v))
            onEdit?()
        }
    }

    var snow: some View {
        let live = ChristmasSettings.liveWeather && model.useLiveWeather
        // 바람은 실제 날씨가 정해요. 손으로 바꾸면 실제 날씨에서 빠져요
        let leaveWeather: () -> Void = { if model.useLiveWeather { model.useLiveWeather = false } }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach(SnowStyle.allCases) { s in
                    option(s.label, selected: !live && model.snowStyle == s, height: 52) {
                        model.useLiveWeather = false
                        model.snowStyle = s
                    }
                }
                if ChristmasSettings.liveWeather {
                    option("실제 날씨", selected: live, height: 52) { model.useLiveWeather = true }
                }
            }
            if live {
                Label("\(model.weatherIsFallback ? "서울" : "이곳") 날씨를 따라 " +
                      (model.snowStyle == .off ? "눈이 그쳤어요" : "\(model.snowStyle.label) 내리는 중"),
                      systemImage: "location")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    sliderTile(String(localized: "눈송이 수"), value: $model.snowAmount, range: 0.1...2, symbol: "snowflake",
                               text: hudPercent(model.snowAmount / 2))
                    sliderTile(String(localized: "바람 세기"), value: $model.windStrength, range: 0...2.5, symbol: "wind",
                               text: live ? String(localized: "날씨 따름") : hudPercent(model.windStrength / 2.5), dimmed: live, onEdit: leaveWeather)
                }
                GridRow {
                    sliderTile(String(localized: "바람 방향"), value: $model.windAngle, range: 0...(2 * .pi), symbol: "arrow.up.right",
                               text: live ? String(localized: "날씨 따름") : "\(Int((model.windAngle * 180 / .pi).rounded()))°", dimmed: live, onEdit: leaveWeather)
                    sliderTile(String(localized: "눈송이 크기"), value: $model.flakeSize, range: 0.5...2, symbol: "snowflake",
                               text: hudPercent(model.flakeSize / 2))
                }
            }
            .padding(.top, live ? 12 : 22)
        }
    }

    // MARK: 3쪽 장식 (꺼내기와 모두 지우기만. 하나 지우기는 장식 위에 뜨는 막대에서)

    func wideButton(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.callout.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .hudTile(radius: 22, hover: true)
        }
        .buttonStyle(.plain)
    }

    func decorTile(_ kind: DecorKind, small: Bool) -> some View {
        Button { Decor.spawn(kind) } label: {
            VStack(spacing: small ? 5 : 10) {
                DecorSwatch(kind: kind).frame(width: small ? 28 : 40, height: small ? 28 : 40)
                Text(kind.label)
                    .font(small ? .caption.weight(.semibold) : .callout.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: small ? 62 : 97)
            .hudTile(radius: small ? 18 : 26, hover: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(kind.label) 꺼내기"))
    }

    var decor: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                option(String(localized: "트리 오너먼트 \(DecorKind.ornaments.count)종"), selected: decorGroup == 0, height: 40) { decorGroup = 0 }
                option(String(localized: "선물·소품 \(DecorKind.props.count)종"), selected: decorGroup == 1, height: 40) { decorGroup = 1 }
            }
            if decorGroup == 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                    ForEach(DecorKind.ornaments) { decorTile($0, small: true) }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(DecorKind.props) { decorTile($0, small: false) }
                }
            }
            Spacer(minLength: 0)
            wideButton(String(localized: "장식 모두 지우기")) { Decor.deleteAll() }
        }
    }

    // MARK: 4쪽 소리

    var sound: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { model.carolsOn.toggle() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(model.carolsOn ? .black : .white.opacity(0.6))
                            .frame(width: 44, height: 44)
                            .background(model.carolsOn ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "캐롤")).font(.callout.weight(.semibold))
                            Text(model.carolsOn ? String(localized: "켜짐") : String(localized: "꺼짐")).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 95)
                    .hudTile(hover: true)
                }
                .buttonStyle(.plain)
                sliderTile(String(localized: "캐롤 크기"), value: $model.carolVolume, range: 0...1, symbol: "speaker.wave.2.fill",
                           text: hudPercent(model.carolVolume))
                    .disabled(!model.carolsOn)
                    .opacity(model.carolsOn ? 1 : 0.5)
            }
            sliderTile(String(localized: "분수 물소리"), value: $model.fountainVolume, range: 0...1, symbol: "drop.fill",
                       text: hudPercent(model.fountainVolume))
            Text(String(localized: "오르골로 연주한 옛 캐롤: 고요한 밤, 징글벨, 덱 더 홀스, 위 위시 유 어 메리 크리스마스"))
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }

    // MARK: 5쪽 날씨 (실제 날씨를 켠 버전에서만): 보기 설정과 지금 날씨

    var weather: some View {
        VStack(spacing: 12) {
            Button { model.showWeatherCard.toggle() } label: {
                HStack(spacing: 14) {
                    Image(systemName: "cloud.snow")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(model.showWeatherCard ? .black : .white.opacity(0.6))
                        .frame(width: 44, height: 44)
                        .background(model.showWeatherCard ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("날씨 보이기").font(.callout.weight(.semibold))
                        Text(model.showWeatherCard ? "켜짐" : "꺼짐").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 90)
                .hudTile(hover: true)
            }
            .buttonStyle(.plain)
            HStack(spacing: 16) {
                Image(systemName: "cloud.snow")
                    .font(.system(size: 22))
                    .frame(width: 46, height: 46)
                    .background(.white.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(!model.weatherLine.isEmpty ? model.weatherLine
                         : model.weatherStatus.isEmpty ? "아직 날씨를 받지 않았어요" : model.weatherStatus)
                        .font(.title3.weight(.semibold))
                    // 보이는 날씨가 어디 날씨인지 (위치를 켜면 바람 줄로 돌아가요)
                    if model.weatherIsFallback {
                        Text("서울 기준, 위치 권한 꺼짐").font(.footnote).foregroundStyle(.secondary)
                    } else if !model.weatherWind.isEmpty {
                        Text(model.weatherWind).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.weatherIsFallback, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button { openURL(url) } label: { Label("위치 켜기", systemImage: "location") }
                        .font(.footnote)
                }
            }
            .padding(.horizontal, 19)
            .frame(maxWidth: .infinity, minHeight: 97)
            .hudTile()
            wideButton("날씨 새로 받기", symbol: "arrow.clockwise") { Task { await WeatherService.refresh() } }
        }
    }
}

// MARK: - HUD 부품

/// 세로로 긴 밝기 기둥 (모든 조명, 온실 밝기): 손을 위아래로 움직여 조절
struct LevelColumn: View {
    let title: String
    let symbol: String
    @Binding var value: Float
    @State private var start: Float?
    static let height: CGFloat = ChristmasPanel.contentHeight

    var body: some View {
        let h = Self.height
        let shape = RoundedRectangle(cornerRadius: 46, style: .continuous)
        ZStack(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.10))
            Rectangle().fill(.white).frame(height: CGFloat(value) * h)
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 26, weight: .medium))
                Text(title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(value > 0.3 ? .black : .white)
            .padding(.bottom, 30)
            Text(hudPercent(value))
                .font(.footnote.weight(.semibold)).monospacedDigit()
                .foregroundStyle(value > 0.92 ? .black.opacity(0.6) : .white.opacity(0.7))
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 18)
        }
        .frame(width: 92, height: h)
        .clipShape(shape)
        .contentShape(shape)
        .contentShape(.hoverEffect, shape)
        .hoverEffect(.highlight)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if start == nil { start = value }
                    value = min(1, max(0, (start ?? value) - Float(v.translation.height / (h * 0.9))))
                }
                .onEnded { _ in start = nil }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(hudPercent(value))
        .accessibilityAdjustableAction { dir in
            value = min(1, max(0, value + (dir == .increment ? 0.1 : -0.1)))
        }
    }
}

/// 가로 채움 막대: 손을 옆으로 움직여 조절 (손잡이 대신 채워진 길이로 값을 보여요)
struct FillBar: View {
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    var symbol: String?
    var height: CGFloat = 28
    var interactive = true
    var onEdit: (() -> Void)?
    @State private var start: Float?

    var body: some View {
        GeometryReader { geo in
            let span = range.upperBound - range.lowerBound
            let f = CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.28))
                Capsule().fill(.white.opacity(0.85)).frame(width: max(height, f * geo.size.width))
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: height * 0.42, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.65))
                        .padding(.leading, height * 0.38)
                }
            }
            .contentShape(Capsule())
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.highlight, isEnabled: interactive)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if start == nil { start = value; onEdit?() }
                        let d = Float(v.translation.width / max(1, geo.size.width)) * span
                        value = min(range.upperBound, max(range.lowerBound, (start ?? value) + d))
                    }
                    .onEnded { _ in start = nil },
                including: interactive ? .all : .subviews
            )
        }
        .frame(height: height)
    }
}

/// 조명 묶음 타일: 짧게 누르면 켜기·끄기, 길게 누르면 밝기 막대가 열리고 공간 속 그 조명이 깜빡여요
struct LightTile: View {
    let group: LightGroup
    @Binding var adjusting: LightGroup?
    @State private var model = ChristmasModel.shared
    @State private var pressing = false
    @State private var pressID = 0
    @State private var moved = false
    @State private var startLevel: Float = 0
    @State private var startDX: CGFloat = 0
    @State private var lastDX: CGFloat = 0
    static let holdDelay: Duration = .milliseconds(450)

    var level: Float { model.levels[group] ?? 1 }
    var on: Bool { level > 0.005 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: group.symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? .black : .white.opacity(0.55))
                .frame(width: 42, height: 42)
                .background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: Circle())
            Spacer(minLength: 8)
            Text(group.label).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            Text(on ? hudPercent(level) : String(localized: "꺼짐")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(15)
        .frame(width: ChristmasPanel.tileW, height: ChristmasPanel.tileH, alignment: .topLeading)
        .hudTile(highlighted: adjusting == group, hover: true)
        .gesture(press)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.label)
        .accessibilityValue(on ? hudPercent(level) : String(localized: "꺼짐"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityAdjustableAction { dir in
            model.levels[group] = min(1, max(0, level + (dir == .increment ? 0.1 : -0.1)))
        }
    }

    var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                lastDX = v.translation.width
                if !pressing {
                    pressing = true
                    moved = false
                    pressID += 1
                    let id = pressID
                    Task { @MainActor in
                        try? await Task.sleep(for: Self.holdDelay)
                        guard pressing, pressID == id, !moved else { return }
                        startLevel = level
                        startDX = lastDX
                        withAnimation(.easeOut(duration: 0.15)) { adjusting = group }
                        ChristmasLights.flash(group)
                    }
                }
                if adjusting == group {
                    model.levels[group] = min(1, max(0, startLevel + Float((v.translation.width - startDX) / 200)))
                } else if hypot(v.translation.width, v.translation.height) > 14 {
                    moved = true
                }
            }
            .onEnded { _ in
                pressing = false
                if adjusting == group {
                    withAnimation(.easeOut(duration: 0.15)) { adjusting = nil }
                } else if !moved {
                    toggle()
                }
            }
    }

    func toggle() {
        if on {
            model.savedLevels[group] = level
            model.levels[group] = 0
        } else {
            model.levels[group] = max(0.2, model.savedLevels[group] ?? 1)
        }
    }
}

/// 장식을 집거나 고르면 그 장식 바로 위에 뜨는 막대: 이름과 지우기 (놓으면 3초 뒤 사라져요)
struct DecorBar: View {
    @State private var model = ChristmasModel.shared

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.heldDecor?.label ?? String(localized: "장식")).font(.callout.weight(.semibold))
                Text(String(localized: "두 손가락으로 집어서 옮기기")).font(.caption).foregroundStyle(.secondary)
            }
            Button { Decor.deleteSelected() } label: {
                Label(String(localized: "지우기"), systemImage: "trash").font(.callout.weight(.semibold))
            }
            .buttonBorderShape(.capsule)
        }
        .padding(.leading, 22).padding(.trailing, 8).padding(.vertical, 8)
        .glassBackgroundEffect(in: Capsule())
    }
}

/// HUD 패널 아래 손잡이 (visionOS 창 손잡이처럼): 집어서 패널을 원하는 자리로 옮겨요
struct HUDHandle: View {
    var body: some View {
        Capsule()
            .fill(.white.opacity(0.55))
            .frame(width: 120, height: 10)
            .padding(.vertical, 14).padding(.horizontal, 30)
            .contentShape(Rectangle())
            .hoverEffect()
            .accessibilityLabel(String(localized: "패널 옮기기"))
    }
}
