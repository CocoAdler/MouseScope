//
//  ContentView.swift
//  MouseScopeApp
//
//  Root window: a three-tab layout (Setup / System Status / Settings) sharing a
//  single AgentInstaller, mirroring MarkdownQuickLook's structure.
//

import SwiftUI

struct ContentView: View {
    @State private var installer = AgentInstaller()
    @State private var scrollSettings = ScrollSettingsStore.loadFromDisk()

    var body: some View {
        TabView {
            SetupView(installer: installer)
                .tabItem { Label("Setup", systemImage: "arrow.down.app") }

            SystemStatusView(installer: installer)
                .tabItem { Label("System Status", systemImage: "stethoscope") }

            SettingsView(installer: installer, scrollSettings: scrollSettings)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 640)
        .task { installer.refresh() }
    }
}

#Preview {
    ContentView()
}
