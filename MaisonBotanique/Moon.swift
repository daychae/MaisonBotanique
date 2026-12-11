//
//  Moon.swift
//  밤하늘에 오늘 실제 모양의 달을 띄워요 (인터넷 없이 날짜로 계산).
//  - 달의 나이(마지막 삭에서 지난 날 수)로 차오른 정도와 밝은 쪽을 정해요
//  - 달빛(디렉셔널 라이트)이 오는 쪽 하늘에 떠서, 그림자 방향과 달 위치가 맞아요
//  - 달빛 세기도 달이 찬 만큼 (보름에 가장 밝고, 그믐엔 어두워요)
//

import RealityKit
import UIKit

enum MoonPhase {
    /// 삭망월 (일)
    static let synodicMonth = 29.530588853
    /// 기준 삭(새달): 2000-01-06 18:14 UTC
    static let referenceNewMoon = Date(timeIntervalSince1970: 947_182_440)

    /// 마지막 삭에서 지난 날 수 (0 = 삭, 14.8 = 보름)
    static func age(at date: Date) -> Double {
        let days = date.timeIntervalSince(referenceNewMoon) / 86_400
        let a = days.truncatingRemainder(dividingBy: synodicMonth)
        return a < 0 ? a + synodicMonth : a
    }

    /// 빛나는 면의 비율 (0...1)
    static func illumination(at date: Date) -> Double {
        (1 - cos(2 * .pi * age(at: date) / synodicMonth)) / 2
    }

    static func name(at date: Date) -> String {
        let a = age(at: date)
        switch a {
        case ..<1.85: return "삭"
        case ..<5.54: return "초승달"
        case ..<9.23: return "상현달"
        case ..<12.92: return "차오르는 달"
        case ..<16.61: return "보름달"
        case ..<20.30: return "기우는 달"
        case ..<23.99: return "하현달"
        case ..<27.68: return "그믐달"
        default: return "삭"
        }
    }
}

@MainActor
enum Moon {
    static weak var entity: Entity?
    /// 하늘에서 보이는 크기 (도). 실제 달은 0.5°지만 유리 돔 너머로 알아보기 쉽게 조금 크게
    static let apparentDegrees: Float = 1.4

    /// 달빛이 오는 방향(루트 기준, 달 쪽을 가리키는 단위 벡터)에 맞춰 하늘에 달을 띄워요
    static func build(in garden: Entity, lightFrom moonLight: Entity?, date: Date) {
        guard garden.findEntity(named: "Sky") != nil else { return }   // 크리스마스 밤하늘이 있을 때만
        entity?.removeFromParent()

        // 달빛 엔티티는 -Z 쪽으로 비춰요 → 달은 그 반대(+Z) 쪽 하늘에. 달빛과 같은 루트(월드) 기준으로 놓아요
        var dir = SIMD3<Float>(0.33, 0.73, -0.57)
        if let moonLight {
            let m = moonLight.transformMatrix(relativeTo: nil)
            dir = simd_normalize(SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        }
        let distance: Float = 25                       // 하늘 구 안쪽
        let size = 2 * distance * tan(apparentDegrees * .pi / 180 / 2)

        guard let image = disc(age: MoonPhase.age(at: date), size: 256),
              let tex = try? TextureResource(image: image, withName: "MoonDisc", options: .init(semantic: .color))
        else { return }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(tex))
        // 반투명으로 그리면 유리 돔 뒤에서 가려져요 → 둥근 모양만 오려 내는 불투명 재질로
        m.opacityThreshold = 0.5
        let moon = ModelEntity(mesh: .generatePlane(width: size * 2, height: size * 2), materials: [m])  // 그림 가운데 절반이 달
        moon.name = "Moon"
        let root = garden.parent ?? garden
        root.addChild(moon)
        let eye = SIMD3<Float>(0, 1.5, 0)
        let at = eye + dir * distance
        // 판이 눈 쪽을 보도록 (달은 멀리 있어서 걸어 다녀도 방향이 거의 안 바뀌어요)
        moon.look(at: eye, from: at, relativeTo: nil, forward: .positiveZ)   // 내 눈높이에서 달빛 쪽으로
        entity = moon
    }

    /// 달 그림 (RGBA). 그림 가운데 절반 크기가 달. 빛을 받는 부분만 불투명(알파 1)이라
    /// 재질이 그 모양대로 오려 내요 → 초승달·반달·보름달 모양 그대로 보여요
    /// 밝은 쪽: 차오를 때 오른쪽, 기울 때 왼쪽 (북반구에서 보는 모양)
    static func disc(age: Double, size n: Int) -> CGImage? {
        let k = Float(cos(2 * .pi * age / MoonPhase.synodicMonth))   // 1 = 삭, -1 = 보름
        let waxing = age < MoonPhase.synodicMonth / 2
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        func noise(_ x: Float, _ y: Float) -> Float {
            // 달의 바다(어두운 무늬)를 흉내 낸 부드러운 얼룩
            let a = sin(x * 5.1 + 1.3) * cos(y * 4.3 - 0.7)
            let b = sin(x * 9.7 - y * 6.1 + 2.0) * 0.5
            let c = cos(x * 15.0 + y * 13.0) * 0.25
            return (a + b + c) / 1.75
        }
        for py in 0..<n {
            for px in 0..<n {
                let x = (Float(px) + 0.5) / Float(n) * 4 - 2
                let y = 2 - (Float(py) + 0.5) / Float(n) * 4
                let r = sqrt(x * x + y * y)
                guard r <= 1 else { continue }
                let edge = sqrt(max(0, 1 - y * y))
                let t = k * edge                                    // 명암 경계선
                let s = waxing ? (x - t) : (-t - x)                 // > 0 이면 빛을 받는 쪽
                let light = min(1, max(0, s * 18 + 0.5))
                let limb = 0.8 + 0.2 * sqrt(max(0, 1 - r * r))      // 가장자리는 조금 어둡게
                let maria = 0.84 + 0.16 * noise(x, y)
                let rgb = SIMD3<Float>(0.98, 0.96, 0.89) * limb * maria * (0.75 + 0.25 * light)
                let alpha = min(light, (1 - r) * 60)
                let i = (py * n + px) * 4
                bytes[i] = UInt8(max(0, min(255, rgb.x * 255)))
                bytes[i + 1] = UInt8(max(0, min(255, rgb.y * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, rgb.z * 255)))
                bytes[i + 3] = UInt8(max(0, min(255, alpha * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
