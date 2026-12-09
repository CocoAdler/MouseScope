//
//  SettingsView.swift
//  MouseScopeApp
//
//  Reference of the fixed button mappings with the gesture-button switch, the
//  adjustable per-wheel scroll speed, the Control-scroll zoom switch, and quick
//  links to the permission panes the agent depends on.
//

import SwiftUI

struct SettingsView: View {
    let installer: AgentInstaller
    @Bindable var scrollSettings: ScrollSettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Button Mappings").font(.title2.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                MappingRow(button: "Button 3 (Middle)", shortcut: "⌘⌃⇧4", action: "Screenshot")
                MappingRow(button: "Button 4 (Back)", shortcut: "⌘C", action: "Copy")
                MappingRow(button: "Button 5 (Forward)", shortcut: "⌘V", action: "Paste")
            }
            .font(.system(.callout, design: .monospaced))

            Toggle("Gesture button quits the front app (⌘Q)", isOn: $scrollSettings.gestureButtonQuitsApp)
                .toggleStyle(.checkbox)

            Text("When off, the gesture button keeps the ⌘Tab the mouse sends.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Scroll Speed").font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                ScrollWheelControl(
                    title: "Vertical wheel",
                    speed: $scrollSettings.verticalSpeed,
                    inverted: $scrollSettings.verticalInverted
                )
                ScrollWheelControl(
                    title: "Horizontal thumb wheel",
                    speed: $scrollSettings.horizontalSpeed,
                    inverted: $scrollSettings.horizontalInverted
                )
            }

            Text("Speed and inversion apply to the discrete mouse wheel only; the trackpad (incl. Continuity) is left untouched. Changes take effect within about a second.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Zoom").font(.headline)

            Toggle("Control + scroll wheel zooms like a trackpad pinch", isOn: $scrollSettings.ctrlScrollZoom)
                .toggleStyle(.checkbox)

            Text("Zooms the window under the pointer, smoothly and around the pointer, in any app that supports pinch to zoom. Turn off “Use scroll gesture with modifier keys to zoom” in Accessibility → Zoom, or set it to another modifier key, so the whole screen does not zoom as well.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Permissions").font(.headline)
            HStack(spacing: 12) {
                Button("Accessibility")    { installer.openSettings(.accessibility) }
                Button("Input Monitoring") { installer.openSettings(.inputMonitoring) }
                Button("Login Items")      { installer.openSettings(.loginItems) }
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MappingRow: View {
    let button: String
    let shortcut: String
    let action: String

    var body: some View {
        HStack {
            Text(button).frame(width: 150, alignment: .leading)
            Text("→")
            Text(shortcut).foregroundStyle(.tint)
            Text("(\(action))").foregroundStyle(.secondary)
        }
    }
}

private struct ScrollWheelControl: View {
    let title: String
    @Binding var speed: Double
    @Binding var inverted: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 170, alignment: .leading)
            Slider(value: $speed, in: ScrollSettingsStore.minSpeed...ScrollSettingsStore.maxSpeed)
            Text(speed.formatted(.number.precision(.fractionLength(0...2))) + "×")
                .font(.system(.callout, design: .monospaced))
                .frame(width: 52, alignment: .trailing)
            Toggle("Invert", isOn: $inverted)
                .toggleStyle(.checkbox)
        }
    }
}

#Preview {
    SettingsView(
        installer: AgentInstaller(),
        scrollSettings: ScrollSettingsStore(config: .default, persists: false)
    )
    .frame(width: 460, height: 640)
}

#Preview("Wheel control") {
    ScrollWheelControl(title: "Vertical wheel", speed: .constant(1.5), inverted: .constant(true))
        .padding()
        .frame(width: 460)
}
