import AgyAcctCore
import AppKit
import SwiftUI

@MainActor
final class GlassPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let panel: GlassPanel
    private let state: AppState
    private var globalMonitor: Any?
    private var localMonitor: Any?

    private let panelSize = NSSize(width: 396, height: 600)

    init(state: AppState) {
        self.state = state
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panel = GlassPanel(contentRect: NSRect(origin: .zero, size: panelSize))
        super.init()

        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "person.2.circle.fill", accessibilityDescription: "AgyAcct")
            img?.isTemplate = true
            button.image = img
            button.toolTip = "agy-acct — Antigravity Account Switcher"
            button.target = self
            button.action = #selector(togglePanel(_:))
        }

        let rootView = PopoverRootView(
            state: state,
            form: PopoverFormModel(),
            onClose: { [weak self] in self?.closePanel() },
            onQuit: { NSApp.terminate(nil) }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.onEscape = { [weak self] in self?.closePanel() }
    }

    @objc private func togglePanel(_ sender: Any?) {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    func openPanel() {
        positionPanelBelowStatusItem()
        panel.makeKeyAndOrderFront(nil)
        installEventMonitors()
        Task {
            await state.refreshAll()
        }
        Task {
            await state.refreshQuota(force: false)
        }
        Task {
            await state.checkForUpdates(manual: false)
        }
    }

    func closePanel() {
        removeEventMonitors()
        panel.orderOut(nil)
    }

    private func positionPanelBelowStatusItem() {
        guard let button = statusItem.button,
              let btnWindow = button.window
        else {
            panel.center()
            return
        }

        let rectInScreen = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = (btnWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        var x = rectInScreen.midX - (panelSize.width / 2)
        let minX = screenFrame.minX + 8
        let maxX = screenFrame.maxX - panelSize.width - 8
        x = min(max(x, minX), maxX)

        var y = rectInScreen.minY - panelSize.height - 6
        if y < screenFrame.minY + 8 {
            y = screenFrame.minY + 8
        }

        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: panelSize), display: true)
    }

    private func installEventMonitors() {
        removeEventMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePanel()
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            let winNum = event.windowNumber
            MainActor.assumeIsolated {
                guard let self else { return }
                if winNum != self.panel.windowNumber && winNum != self.statusItem.button?.window?.windowNumber {
                    self.closePanel()
                }
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
        if let l = localMonitor {
            NSEvent.removeMonitor(l)
            localMonitor = nil
        }
    }
}
