//
//  ImmersiveView.swift
//  돔 유리 온실 가든을 띄우고, 크리스마스 HUD를 내 왼쪽 앞에 띄워요.
//  HUD는 내가 걸어가거나 돌아서면 따라와요 (HUDFollow).
//

import SwiftUI
import RealityKit

struct ImmersiveView: View {
    var body: some View {
        RealityView { content, attachments in
            let scene = await StudioLilyScene.build()
            content.add(scene)
            Soundscape.startPending()   // 장면이 붙은 뒤에 소리를 틀어요
            Teleport.garden = scene.findEntity(named: "Garden")
            // 크리스마스 HUD: 상태 막대, 조명·눈·장식·소리 쪽 (내 왼쪽 앞, 내가 움직이면 따라와요)
            if ChristmasSettings.enabled, let panel = attachments.entity(for: "christmas") {
                panel.position = HUDFollow.fallbackPosition
                panel.orientation = HUDFollow.fallbackOrientation
                content.add(panel)
                HUDFollow.panel = panel
                Task { await HUDFollow.start() }
            }
            // 장식 위에 뜨는 이름·지우기 막대: 늘 나를 바라봐요
            if ChristmasSettings.enabled, let bar = attachments.entity(for: "decorBar") {
                bar.components.set(BillboardComponent())
                bar.isEnabled = false
                content.add(bar)
                Decor.bar = bar
            }
            // 매 프레임 분수 물줄기 무늬를 흘려보내요
            FountainFlow.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = Float(event.deltaTime)
                FountainFlow.update(dt: dt)
                Sway.update(dt: dt)
                Moths.update(dt: dt)
                Hummingbird.update(dt: dt)
                Christmas.update(dt: dt)
                HUDFollow.update(dt: dt)
            }
        } attachments: {
            Attachment(id: "christmas") {
                ChristmasPanel()
            }
            Attachment(id: "decorBar") {
                DecorBar()
            }
        }
        // 장식 탭: 고르면 이름·지우기 막대가 떠요
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    if Decor.owns(value.entity) { Decor.select(Decor.root(of: value.entity)) }
                }
        )
        // 장식 집어 옮기기: 트리 가까이 놓으면 가지에 걸려요
        .gesture(
            DragGesture(minimumDistance: 5)
                .targetedToAnyEntity()
                .onChanged { value in
                    guard Decor.owns(value.entity) else { return }
                    let start = value.convert(value.startLocation3D, from: .local, to: .scene)
                    let current = value.convert(value.location3D, from: .local, to: .scene)
                    Decor.drag(value.entity, start: start, current: current)
                }
                .onEnded { _ in Decor.endDrag() }
        )
        // 장식 돌리기: 두 손가락으로 비틀면 제자리에서 돌아요
        .gesture(
            RotateGesture3D(constrainedToAxis: .y)
                .targetedToAnyEntity()
                .onChanged { value in
                    guard Decor.owns(value.entity) else { return }
                    Decor.rotate(value.entity, angle: Float(value.rotation.angle.radians))
                }
                .onEnded { _ in Decor.endRotate() }
        )
    }
}

#Preview(immersionStyle: .full) {
    ImmersiveView()
}
