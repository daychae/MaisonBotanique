//
//  Perf.swift
//  Maison Botanique
//
//  기기 성능에 맞춰 장면의 무게를 고르는 곳.
//  구형 Apple Vision Pro(M2)에서는 가벼운 설정(lite)으로, 그 밖에는 원래 모습으로 보여줘요.
//

import Foundation
import RealityKit

enum Perf {
    /// 가벼운 설정을 쓸지. 시뮬레이터에서는 실행 인자 `-liteMode YES` / `-liteMode NO` 로 강제할 수 있어요
    static let lite: Bool = {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.bool(forKey: "liteMode")
        #else
        return isOlderDevice(machine)
        #endif
    }()

    /// 기기 모델 이름 (예: "RealityDevice14,1")
    static let machine: String = {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var chars = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &chars, &size, nil, 0)
        return String(cString: chars)
    }()

    /// "RealityDevice14,1"(M2)처럼 앞 번호가 17보다 작으면 구형으로 봐요.
    /// 모델 이름을 읽지 못하면 안전하게 가벼운 쪽을 골라요
    static func isOlderDevice(_ name: String) -> Bool {
        let prefix = "RealityDevice"
        guard name.hasPrefix(prefix),
              let major = Int(name.dropFirst(prefix.count).prefix { $0.isNumber }) else { return true }
        return major < 17
    }

    /// 가벼운 설정에서는 삼각형 수를 줄인 모델(<이름>_Lite.usdz)이 있으면 그걸 써요
    static func asset(_ name: String) -> String {
        guard lite, Bundle.main.url(forResource: name + "_Lite", withExtension: "usdz") != nil else { return name }
        return name + "_Lite"
    }

    /// 시뮬레이터 점검용: 실행 인자 `-perfReport YES` 를 주면 장면의 무게를 콘솔에 적어요
    @MainActor
    static func report(_ root: Entity) {
        #if targetEnvironment(simulator)
        guard UserDefaults.standard.bool(forKey: "perfReport") else { return }
        var entities = 0, models = 0, triangles = 0, pointLights = 0, emitters = 0
        var heavy: [(String, Int)] = []
        var emitterNames: [String: Int] = [:], lightNames: [String: Int] = [:]
        func walk(_ e: Entity) {
            entities += 1
            if let m = e.components[ModelComponent.self] {
                models += 1
                var t = 0
                for model in m.mesh.contents.models {
                    for part in model.parts { t += (part.triangleIndices?.count ?? 0) / 3 }
                }
                // 인스턴스로 그리는 모델은 인스턴스 수만큼 곱해요
                let instances = max(1, m.mesh.contents.instances.filter { _ in true }.count)
                triangles += t * instances
                var owner = e.name.isEmpty ? (e.parent?.name ?? "?") : e.name
                if owner.hasPrefix("tripo_mesh") {   // Tripo 모델은 어느 파일에서 왔는지로 묶어요
                    var p = e.parent
                    while let q = p, q.name.isEmpty || q.name.hasPrefix("tripo") || q.name == "root" || q.name.hasPrefix("Geom") || q.name.hasPrefix("node") || q.name.hasPrefix("world") { p = q.parent }
                    owner = "T:" + (p?.name ?? "?") + " (\(t))"
                }
                heavy.append((owner, t * instances))
            }
            if e.components.has(PointLightComponent.self) { pointLights += 1 }
            if e.components.has(ParticleEmitterComponent.self) { emitters += 1; emitterNames[e.name.isEmpty ? (e.parent?.name ?? "?") : e.name, default: 0] += 1 }
            if e.components.has(PointLightComponent.self) { lightNames[e.name.isEmpty ? (e.parent?.name ?? "?") : e.name, default: 0] += 1 }
            for c in e.children { walk(c) }
        }
        walk(root)
        var lines = ["PERF lite=\(lite) entities=\(entities) models=\(models) triangles=\(triangles) pointLights=\(pointLights) emitters=\(emitters)"]
        var byName: [String: Int] = [:]
        for (n, t) in heavy { byName[n, default: 0] += t }
        for (n, t) in byName.sorted(by: { $0.value > $1.value }).prefix(40) { lines.append("PERF  \(t)  \(n)") }
        lines.append("EMITTERS \(emitterNames.sorted { $0.value > $1.value }.prefix(12))")
        lines.append("LIGHTS \(lightNames.sorted { $0.value > $1.value }.prefix(20))")
        // 콘솔 출력은 버퍼에 남아 늦게 나오므로 파일로도 적어요 (앱의 Documents/perf.txt)
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("perf.txt"), atomically: true, encoding: .utf8)
        }
        #endif
    }
}
