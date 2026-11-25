import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var items: [(id: String, item: NSStatusItem)] = []
    private var providers: [ProviderUsage] = []
    private var panel: NSPanel?
    private weak var anchor: NSStatusBarButton?
    private var clickMonitor: Any?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        providers = loadProviders()
        let ids = providers.map(\.id)
        if ids != items.map(\.id) {
            items.forEach { NSStatusBar.system.removeStatusItem($0.item) }
            items = providers.reversed().map { (id: $0.id, item: makeItem()) }.reversed()
        }
        for (provider, entry) in zip(providers, items) {
            let renderer = ImageRenderer(content: Pill(provider: provider))
            renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
            entry.item.button?.image = renderer.nsImage
            entry.item.button?.setAccessibilityLabel("\(provider.name) \(provider.percent)% of weekly limit used")
        }
        if panel != nil, let anchor, items.contains(where: { $0.item.button === anchor }) {
            showPanel(at: anchor)
        } else if panel != nil {
            closePanel()
        }
    }

    private func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePanel()
            showMenu(at: sender)
        } else if panel != nil, anchor === sender {
            closePanel()
        } else {
            let id = items.first { $0.item.button === sender }?.id
            refresh()
            if let button = (items.first { $0.id == id } ?? items.first)?.item.button {
                showPanel(at: button)
            }
        }
    }

    private func showPanel(at button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        let buttonRect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let width = UsagePanel.width
        let visible = screen.visibleFrame
        let x = min(max(buttonRect.midX - 38, visible.minX + 8), visible.maxX - width - 8)
        let tailX = min(max(buttonRect.midX - x, 24), width - 24)
        let host = NSHostingView(rootView: UsagePanel(providers: providers, tailX: tailX) { [weak self] in self?.closePanel() })
        let size = host.fittingSize
        let frame = NSRect(x: x, y: buttonRect.minY - 3 - size.height, width: width, height: size.height)

        let panel = self.panel ?? makePanel()
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        self.panel = panel
        anchor = button

        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePanel() }
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        return panel
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel = nil
        anchor = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func showMenu(at button: NSStatusBarButton) {
        let menu = NSMenu()
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit T3 Usage Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--check") {
    let args = CommandLine.arguments
    let directory = args.indices.contains(flag + 1) ? URL(fileURLWithPath: args[flag + 1]) : cacheDirectory
    let providers = loadProviders(in: directory)
    if providers.isEmpty { print("No providers with weekly limits in \(directory.path)") }
    for provider in providers {
        print([provider.name, "\(provider.percent)%", subtitle(for: provider), resetCreditsLine(for: provider) ?? ""].joined(separator: "\t"))
    }
    exit(0)
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
