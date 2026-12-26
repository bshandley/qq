import AppKit
import SwiftUI

final class FloatingAskPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

@MainActor
public final class SpotlightPanelController: NSObject, NSWindowDelegate {
    private let panel: FloatingAskPanel
    private let glassView: NSGlassEffectView
    private let hostingView: NSHostingView<SpotlightAskView>
    private let viewModel: AskSessionViewModel
    private let settingsStore: SettingsStore

    private var currentHeight: CGFloat = 64
    private var pendingResizeWorkItem: DispatchWorkItem?

    public init(viewModel: AskSessionViewModel, settingsStore: SettingsStore) {
        self.viewModel = viewModel
        self.settingsStore = settingsStore

        let initialWidth = CGFloat(settingsStore.settings.panelWidth)
        let initialFrame = NSRect(x: 0, y: 0, width: initialWidth, height: 64)

        let panel = FloatingAskPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: initialFrame.size))
        glass.autoresizingMask = [.width, .height]
        glass.cornerRadius = 26
        glass.style = settingsStore.settings.glassStyle == .clear ? .clear : .regular

        self.panel = panel
        self.glassView = glass

        // Placeholder hosting view; replaced right below with live height callback
        var heightCallback: ((CGFloat) -> Void)?
        let rootView = SpotlightAskView(viewModel: viewModel) { newHeight in
            heightCallback?(newHeight)
        }
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = glass.bounds

        self.hostingView = hosting

        super.init()

        heightCallback = { [weak self] newHeight in
            self?.updatePanelSize(height: newHeight)
        }

        glass.contentView = hosting
        panel.contentView = glass
        panel.delegate = self

        panel.onEscapePressed = { [weak self] in
            self?.hide()
        }

        viewModel.onRequestDismiss = { [weak self] in
            self?.hide()
        }
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public func applyAppearanceSettings(_ settings: AppSettings) {
        glassView.style = settings.glassStyle == .clear ? .clear : .regular
        updatePanelSize(height: currentHeight)
    }

    public func togglePanel() {
        if panel.isVisible && !viewModel.hasResultArea {
            hide()
            return
        }

        viewModel.prepareFreshQuestion()
        presentPanel()
    }

    public func hide() {
        viewModel.stopEverythingForDismiss()
        panel.orderOut(nil)
    }

    private func presentPanel() {
        applyAppearanceSettings(settingsStore.settings)
        if !panel.isVisible {
            positionOnActiveScreen()
        }
        viewModel.refreshActiveEndpointModelsInBackground()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func positionOnActiveScreen() {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visibleFrame = screen?.visibleFrame else { return }

        let width = CGFloat(settingsStore.settings.panelWidth)
        let height = max(62, currentHeight)
        let x = visibleFrame.midX - (width / 2.0)
        // Spotlight-style upper third positioning
        let topY = visibleFrame.maxY - (visibleFrame.height * 0.20)
        let y = topY - height

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private func updatePanelSize(height: CGFloat) {
        let maxTotalHeight = CGFloat(settingsStore.settings.maxAnswerHeight) + 220
        let clampedHeight = ceil(max(62, min(height, maxTotalHeight)))
        let targetWidth = ceil(CGFloat(settingsStore.settings.panelWidth))

        if abs(panel.frame.height - clampedHeight) < 1.0 && abs(panel.frame.width - targetWidth) < 1.0 {
            currentHeight = clampedHeight
            return
        }

        currentHeight = clampedHeight
        pendingResizeWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var frame = self.panel.frame
            if frame.width == 0 || frame.height == 0 {
                frame.size = NSSize(width: targetWidth, height: clampedHeight)
                self.panel.setFrame(frame, display: true, animate: false)
                return
            }

            // Keep top edge anchored so the answer expands cleanly downward like Spotlight.
            // Never pass animate: true here — AppKit's synchronous resize animation loop re-enters SwiftUI layout.
            let topY = frame.maxY
            let centerX = frame.midX
            let newFrame = NSRect(
                x: round(centerX - (targetWidth / 2.0)),
                y: round(topY - clampedHeight),
                width: targetWidth,
                height: clampedHeight
            )

            if abs(frame.height - clampedHeight) >= 1.0 || abs(frame.width - targetWidth) >= 1.0 {
                self.panel.setFrame(newFrame, display: true, animate: false)
            }
        }
        pendingResizeWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    // MARK: - NSWindowDelegate

    public func windowDidResignKey(_ notification: Notification) {
        guard settingsStore.settings.dismissOnClickOutside else { return }
        guard !viewModel.isPinned else { return }
        hide()
    }
}
