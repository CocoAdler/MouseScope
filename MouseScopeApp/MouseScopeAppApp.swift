//
//  MouseScopeAppApp.swift
//  MouseScopeApp
//
//  Host application for managing the MouseScopeAgent LaunchAgent.
//  Uses SMAppService API (macOS 13+) for registration.
//

import SwiftUI
import ServiceManagement
import Combine
import os

@main
struct MouseScopeAppApp: App {
    @StateObject private var agentManager = AgentManager()
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(agentManager)
        }
        .windowResizability(.contentSize)
    }
}

// MARK: - Agent Manager

@MainActor
class AgentManager: ObservableObject {
    private let logger = Logger(subsystem: "com.adlerscope.mousescope", category: "AgentManager")
    private let agentService: SMAppService
    
    @Published var status: SMAppService.Status = .notRegistered
    @Published var lastError: String?
    
    init() {
        // The plist must be at Contents/Library/LaunchAgents/com.adlerscope.agent.plist
        self.agentService = SMAppService.agent(plistName: "com.adlerscope.agent.plist")
        refreshStatus()
    }
    
    var statusDescription: String {
        switch status {
        case .notRegistered:
            return "Not Registered"
        case .enabled:
            return "Enabled & Running"
        case .requiresApproval:
            return "Requires Approval"
        case .notFound:
            return "Agent Not Found"
        @unknown default:
            return "Unknown"
        }
    }
    
    var statusColor: Color {
        switch status {
        case .enabled:
            return .green
        case .requiresApproval:
            return .orange
        case .notRegistered, .notFound:
            return .secondary
        @unknown default:
            return .secondary
        }
    }
    
    func refreshStatus() {
        status = agentService.status
        logger.info("Agent status: \(self.statusDescription)")
    }
    
    func register() {
        lastError = nil
        do {
            try agentService.register()
            refreshStatus()
            logger.info("Agent registered successfully")
        } catch {
            lastError = error.localizedDescription
            logger.error("Failed to register agent: \(error.localizedDescription)")
            refreshStatus()
        }
    }
    
    func unregister() {
        lastError = nil
        do {
            try agentService.unregister()
            refreshStatus()
            logger.info("Agent unregistered successfully")
        } catch {
            lastError = error.localizedDescription
            logger.error("Failed to unregister agent: \(error.localizedDescription)")
            refreshStatus()
        }
    }
}
