import AppKit
import Carbon.HIToolbox
import SwiftUI

public struct ShortcutRecorderButton: View {
    @Binding public var shortcut: HotkeyShortcut
    @State private var isRecording = false
    @State private var monitor: Any?

    public init(shortcut: Binding<HotkeyShortcut>) {
        self._shortcut = shortcut
    }

    public var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "Press shortcut… (Esc to cancel)" : shortcut.displayString)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(minWidth: 110)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Require at least one modifier key (Command, Option, or Control) for a global hotkey
            let hasPrimaryModifier = flags.contains(.command) || flags.contains(.option) || flags.contains(.control)
            guard hasPrimaryModifier else {
                NSSound.beep()
                return nil
            }

            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }

            shortcut = HotkeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
