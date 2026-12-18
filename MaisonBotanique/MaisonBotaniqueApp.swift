//
//  MaisonBotaniqueApp.swift
//  Maison Botanique
//
//  Created by Day Chae on 11/28/26.
//

import SwiftUI

@main
struct MaisonBotaniqueApp: App {
    
    @State private var appModel = AppModel()
    @State private var avPlayerViewModel = AVPlayerViewModel()
    
    var body: some Scene {
        WindowGroup(id: appModel.startWindowID) {
            if avPlayerViewModel.isPlaying {
                AVPlayerView(viewModel: avPlayerViewModel)
            } else {
                ContentView()
                    .environment(appModel)
            }
        }
        .defaultSize(width: 900, height: 560)
        .windowResizability(.contentSize)
        
        ImmersiveSpace(id: appModel.immersiveSpaceID) {
            ImmersiveView()
                .environment(appModel)
                .onAppear {
                    appModel.immersiveSpaceState = .open
                    avPlayerViewModel.play()
                }
                .onDisappear {
                    appModel.immersiveSpaceState = .closed
                    appModel.sceneReady = false
                    avPlayerViewModel.reset()
                }
                .modifier(ReopenStartWindow())
                .environment(appModel)   // 위 modifier 도 AppModel 을 읽어요
        }
        .immersionStyle(selection: .constant(.full), in: .full)
    }
}

/// 온실에서 나오면(디지털 크라운 등) 시작 창을 다시 열어요
private struct ReopenStartWindow: ViewModifier {
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onDisappear {
            if !appModel.startWindowOpen { openWindow(id: appModel.startWindowID) }
        }
    }
}
