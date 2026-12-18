//
//  AppModel.swift
//  Maison Botanique
//
//  Created by Day Chae on 11/28/26.
//

import SwiftUI

/// Maintains app-wide state
@MainActor
@Observable
class AppModel {
    let immersiveSpaceID = "ImmersiveSpace"
    enum ImmersiveSpaceState {
        case closed
        case inTransition
        case open
    }
    var immersiveSpaceState = ImmersiveSpaceState.closed

    /// 시작 창
    let startWindowID = "Start"
    /// 시작 창이 지금 열려 있는지 (온실에서 나올 때 창을 두 개 열지 않으려고)
    var startWindowOpen = false
    /// 온실 장면이 다 만들어져서 보이기 시작했는지 (시작 창을 닫는 신호)
    var sceneReady = false
}
