//
//  ContentView.swift
//  MouseScopeApp
//
//  Main UI for managing the MouseScope LaunchAgent.
//

import SwiftUI
import ServiceManagement
import AppKit

struct ContentView: View {
    @EnvironmentObject var agentManager: AgentManager
    
    var body: some View {
        VStack(spacing: 24) {
            // Header
            VStack(spacing: 8) {
                Image(systemName: "computermouse.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                
                Text("MouseScope")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                
                Text("Mouse Button Remapper")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            
            Divider()
            
            // Status
            VStack(spacing: 12) {
                HStack {
                    Circle()
                        .fill(agentManager.statusColor)
                        .frame(width: 12, height: 12)
                    
                    Text("Status: \(agentManager.statusDescription)")
                        .font(.headline)
                }
                
                if let error = agentManager.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            
            // Buttons
            HStack(spacing: 16) {
                Button("Enable") {
                    agentManager.register()
                }
                .buttonStyle(.borderedProminent)
                .disabled(agentManager.status == .enabled)
                
                Button("Disable") {
                    agentManager.unregister()
                }
                .buttonStyle(.bordered)
                .disabled(agentManager.status == .notRegistered || agentManager.status == .notFound)
                
                Button {
                    agentManager.refreshStatus()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }
            
            Divider()
            
            // Button Mappings Info
            VStack(alignment: .leading, spacing: 8) {
                Text("Button Mappings")
                    .font(.headline)
                
                VStack(alignment: .leading, spacing: 4) {
                    MappingRow(button: "Button 3 (Middle)", shortcut: "⌘⌃⇧4", action: "Screenshot")
                    MappingRow(button: "Button 4 (Forward)", shortcut: "⌘C", action: "Copy")
                    MappingRow(button: "Button 5 (Back)", shortcut: "⌘V", action: "Paste")
                    MappingRow(button: "Gesture Button", shortcut: "⌘Q", action: "Quit App")
                }
                .font(.system(.caption, design: .monospaced))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            Spacer()
            
            // Footer with Accessibility settings link
            VStack(spacing: 8) {
                Button("Open Accessibility Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                
                Text("Add MouseScopeAgent to Accessibility to enable remapping")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(width: 360, height: 480)
    }
}

struct MappingRow: View {
    let button: String
    let shortcut: String
    let action: String
    
    var body: some View {
        HStack {
            Text(button)
                .frame(width: 140, alignment: .leading)
            Text("→")
            Text(shortcut)
                .foregroundStyle(.tint)
            Text("(\(action))")
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AgentManager())
}
