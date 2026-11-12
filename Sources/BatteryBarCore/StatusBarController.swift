import AppKit
import Combine
import SwiftUI

final class StatusPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: BatteryModel
    private let statusItem: NSStatusItem
    private let panel: StatusPanel
    private let hosting: NSHostingView<PanelView>
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []
    private var renderedIcon = ""
    private let historyWindow = HistoryWindowController()

    init(model: BatteryModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        panel = StatusPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hosting = NSHostingView(rootView: PanelView(model: model))
        super.init()
        model.onShowHistory = { [weak self] in self?.showHistory() }
        configurePanel()
        configureStatusItem()
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.render()
            }
            .store(in: &cancellables)
        render()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
    }

    private func configurePanel() {
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = false

        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear

        let background = NSHostingView(rootView: RoundedEffectView())
        background.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(background)
        container.addSubview(hosting)
        panel.contentView = container

        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            background.topAnchor.constraint(equalTo: container.topAnchor),
            background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    private func render() {
        let snap = model.snapshot
        let critical = snap.percent <= 10 && !snap.isCharging
        let lowPower = model.energyMode == .lowPower && !critical
        // The bolt means the charger is connected. macOS can report "AC attached" while
        // IsCharging is still false, and that is when the icon should already show it.
        let showBolt = snap.isPluggedIn || snap.isCharging
        let appearance = statusItem.button?.effectiveAppearance ?? .currentDrawing()
        let iconKey = "\(snap.percent)|\(showBolt)|\(lowPower)|\(critical)|\(appearance.name.rawValue)"
        if iconKey != renderedIcon {
            renderedIcon = iconKey
            statusItem.button?.image = MenuBatteryImage.make(
                percent: snap.percent,
                charging: showBolt,
                lowPower: lowPower,
                appearance: appearance
            )
        }
        if panel.isVisible {
            resizeAndPosition(force: false)
        }
    }

    private func showHistory() {
        closePanel()
        historyWindow.show(currentSerial: model.snapshotSerial)
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }
        let right = event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        if right {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func togglePanel() {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    func showPanel() {
        openPanel()
    }

    private func openPanel() {
        resizeAndPosition(force: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        statusItem.button?.highlight(true)
        DispatchQueue.main.async { [weak self] in
            self?.installMonitors()
        }
    }

    private func closePanel() {
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        removeMonitors()
    }

    private func resizeAndPosition(force: Bool) {
        let size = hosting.fittingSize
        guard size.width > 50, size.height > 50 else { return }
        let current = panel.frame.size
        let changed = abs(current.width - size.width) > 1 || abs(current.height - size.height) > 1
        guard force || changed else { return }
        panel.setContentSize(size)
        guard let button = statusItem.button, let window = button.window else { return }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        var origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 6)
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        panel.setFrameOrigin(origin)
    }

    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.closeIfOutside(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func closeIfOutside(_ event: NSEvent) {
        guard panel.isVisible, !model.isChangingMode else { return }
        let point = event.locationInWindow
        if panel.frame.contains(point) { return }
        if let button = statusItem.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            if rect.contains(point) { return }
        }
        closePanel()
    }

    private func showContextMenu() {
        closePanel()
        let menu = NSMenu()
        menu.delegate = self
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = model.launchAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Battery Bar", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    @objc private func toggleLogin() {
        model.setLaunchAtLogin(!model.launchAtLogin)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
