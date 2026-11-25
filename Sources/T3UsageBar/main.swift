import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let loader = UsageLoader()
    private var items: [(id: String, item: NSStatusItem)] = []
    private var rendered: [String: ProviderUsage] = [:]
    private var providers: [ProviderUsage] = []
    private var panel: NSPanel?
    private weak var anchor: NSStatusBarButton?
    private var placed: (frame: NSRect, tail: CGFloat?)?
    private var clickMonitor: Any?
    private var followTimer: Timer?
    private var fallbackTimer: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingRefresh: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        refresh()
        watchCacheDirectory()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.watcher == nil { self.watchCacheDirectory() }
                self.refresh()
            }
        }
        fallbackTimer?.tolerance = 30
    }

    private func watchCacheDirectory() {
        let fd = open(loader.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if source.data.contains(.delete) || source.data.contains(.rename) {
                    source.cancel()
                    self.watcher = nil
                }
                self.scheduleRefresh()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func refresh() {
        providers = loader.load()
        if providers.map(\.id) != items.map(\.id) {
            items.forEach { NSStatusBar.system.removeStatusItem($0.item) }
            items = providers.reversed().map { (id: $0.id, item: makeItem()) }.reversed()
            rendered = [:]
        }
        for (provider, entry) in zip(providers, items) where rendered[provider.id] != provider {
            let renderer = ImageRenderer(content: Pill(provider: provider))
            renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
            entry.item.button?.image = renderer.nsImage
            entry.item.button?.setAccessibilityLabel("\(provider.name) \(provider.percent)% of weekly limit used")
            rendered[provider.id] = provider
        }
        guard panel != nil else { return }
        if let anchor, items.contains(where: { $0.item.button === anchor }) {
            layoutPanel(animated: false, rebuild: true)
        } else {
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
            guard let button = (items.first { $0.id == id } ?? items.first)?.item.button else { return }
            anchor = button
            placed = nil
            if panel == nil { panel = makePanel() }
            layoutPanel(animated: false, rebuild: true)
            panel?.orderFrontRegardless()
            startFollowing()
        }
    }

    private func anchorRect() -> (rect: NSRect?, screen: NSScreen)? {
        guard let anchor, let window = anchor.window else { return nil }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let inMenuBar = NSScreen.screens.first {
            $0.frame.minX <= rect.midX && rect.midX <= $0.frame.maxX && rect.minY >= $0.frame.maxY - 60
        }
        if let inMenuBar { return (rect, inMenuBar) }
        let mouse = NSEvent.mouseLocation
        return (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main).map { (nil, $0) }
    }

    private func layoutPanel(animated: Bool, rebuild: Bool) {
        guard let panel, let (rect, screen) = anchorRect() else { return }
        let width = UsagePanel.width
        let full = screen.frame
        let barShowing = rect.map { $0.maxY <= full.maxY + 1 && $0.minY >= full.maxY - 60 } ?? false
        let centerX = rect.map(\.midX) ?? full.maxX - width + 30
        let x = placed.map(\.frame.minX) ?? min(max(centerX - 38, full.minX + 8), full.maxX - width - 8)
        let tail: CGFloat? = barShowing ? min(max(centerX - x, 24), width - 24) : nil

        if rebuild || tail != placed?.tail {
            panel.contentView = NSHostingView(rootView: UsagePanel(providers: providers, tailX: tail) { [weak self] in self?.closePanel() })
        }
        let height = panel.contentView?.fittingSize.height ?? 0
        let top = barShowing ? rect!.minY - 3 : full.maxY - 8
        let frame = NSRect(x: x, y: top - height, width: width, height: height)
        guard frame != placed?.frame || tail != placed?.tail else { return }
        placed = (frame, tail)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        panel.invalidateShadow()
    }

    private func startFollowing() {
        followTimer?.invalidate()
        followTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutPanel(animated: true, rebuild: false) }
        }
        followTimer?.tolerance = 0.05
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
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        panel.setAccessibilityLabel("Weekly Usage")
        return panel
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel = nil
        anchor = nil
        placed = nil
        followTimer?.invalidate()
        followTimer = nil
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
