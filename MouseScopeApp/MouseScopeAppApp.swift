//
//  MouseScopeAppApp.swift
//  MouseScopeApp
//
//  Host application for managing the MouseScopeAgent LaunchAgent.
//

import SwiftUI

@main
struct MouseScopeAppApp: App {
    var body: some Scene {
        WindowGroup("MouseScope") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
