//
//  ContentView.swift
//  Maison Botanique
//
//  Created by Day Chae on 11/28/26.
//
//  시작 화면: 앱 이름, 부제(Noël Under Glass), 한 줄 소개, "온실로 들어가기" 버튼.
//  버튼을 누르면 온실(몰입 공간)을 열고, 장면이 준비되면 이 창은 닫혀요.
//  온실에서 나오면 MaisonBotaniqueApp 이 이 창을 다시 열어요.
//

import SwiftUI

struct ContentView: View {

    @Environment(AppModel.self) private var appModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissWindow) private var dismissWindow

    /// 온실을 열지 못했을 때 안내를 보여줘요
    @State private var failed = false

    private var busy: Bool { appModel.immersiveSpaceState != .closed }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text(verbatim: "Maison Botanique")
                .font(.extraLargeTitle)
                .foregroundStyle(.white)
            Text(verbatim: "Noël Under Glass")
                .font(.title.italic())
                .foregroundStyle(.white.opacity(0.92))
                .padding(.top, -8)
            Text("눈 내리는 밤의 유리 온실. 손으로 트리를 꾸며 보세요.")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.92))
            HStack(spacing: 16) {
                Button {
                    enter()
                } label: {
                    Label("온실로 들어가기", systemImage: "arrow.right")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.62, green: 0.13, blue: 0.14))
                .disabled(busy)

                if busy {
                    ProgressView()
                    Text("온실을 준비하는 중…")
                        .foregroundStyle(.secondary)
                } else if failed {
                    Text("온실을 열지 못했어요. 다시 눌러 주세요.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 10)
        }
        .padding(44)
        .frame(width: 900, height: 560, alignment: .bottomLeading)
        .background {
            ZStack {
                Image("StartHero")
                    .resizable()
                    .scaledToFill()
                // 글씨가 잘 읽히도록 아래쪽을 어둡게 해요
                LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.35), .black.opacity(0.82)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
        }
        .clipped()
        .onAppear { appModel.startWindowOpen = true }
        .onDisappear { appModel.startWindowOpen = false }
        .onChange(of: appModel.sceneReady) { _, ready in
            if ready { dismissWindow() }   // 장면이 보이면 창을 닫아요
        }
    }

    private func enter() {
        guard appModel.immersiveSpaceState == .closed else { return }
        failed = false
        appModel.immersiveSpaceState = .inTransition
        Task { @MainActor in
            switch await openImmersiveSpace(id: appModel.immersiveSpaceID) {
            case .opened:
                break   // .open 은 ImmersiveView 가 나타날 때 바뀌어요
            case .userCancelled, .error:
                fallthrough
            @unknown default:
                appModel.immersiveSpaceState = .closed
                failed = true
            }
        }
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
        .environment(AppModel())
}
