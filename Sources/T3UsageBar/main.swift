import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class ShadowTracker: NSObject {
    private var link: CADisplayLink?
    private weak var panel: NSPanel?
    private var end: CFTimeInterval = 0

    func follow(_ panel: NSPanel, view: NSView?, for duration: TimeInterval) {
        self.panel = panel
        end = CACurrentMediaTime() + duration + 0.05
        link?.invalidate()
        link = nil
        guard let view else { return }
        link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    func stop(_ panel: NSPanel) {
        guard self.panel === panel else { return }
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        panel?.invalidateShadow()
        if panel == nil || CACurrentMediaTime() > end {
            link.invalidate()
            self.link = nil
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let loader = UsageLoader()
    private let usesFixtures = ProcessInfo.processInfo.environment["T3_USAGE_CACHE_DIR"] != nil
    private lazy var autosavePrefix = usesFixtures ? "verify-usage" : "usage"
    private lazy var live: LiveConnection? = usesFixtures ? nil : LiveConnection()
    private var items: [String: NSStatusItem] = [:]
    private var rendered: [String: (provider: ProviderUsage, resetPassed: Bool)] = [:]
    private var providers: [ProviderUsage] = []
    private var panel: NSPanel?
    private var host: NSHostingView<UsagePanel>?
    private var fading: (panel: NSPanel, host: NSHostingView<UsagePanel>?)?
    private var anchorID: String?
    private var anchor: NSStatusBarButton? { anchorID.flatMap { items[$0]?.button } }
    private var placed: (frame: NSRect, tail: CGFloat?)?
    private var clickMonitor: Any?
    private var followLink: CADisplayLink?
    private var menuBars: [CGWindowID] = []
    private var fallbackTimer: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingRefresh: DispatchWorkItem?
    private let shadowTracker = ShadowTracker()

    func applicationDidFinishLaunching(_ notification: Notification) {
        live?.onChange = { [weak self] in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.panel != nil { self?.findMenuBars() } }
        }
        live?.start()
        refresh()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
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
        if let liveProviders = live?.providers {
            watcher?.cancel()
            watcher = nil
            providers = liveProviders
        } else {
            if watcher == nil { watchCacheDirectory() }
            providers = loader.load()
        }
        let ids = Set(providers.map(\.id))
        for (id, item) in items where !ids.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
            rendered[id] = nil
        }
        let now = Date()
        for provider in providers {
            let item = items[provider.id] ?? makeItem(for: provider)
            items[provider.id] = item
            let passed = provider.resetPassed(at: now)
            if let last = rendered[provider.id], last.provider.left == provider.left, last.provider.name == provider.name, last.resetPassed == passed { continue }
            item.button?.image = pillImage(provider)
            item.button?.setAccessibilityLabel("\(provider.name) \(provider.left)% of weekly limit left")
            rendered[provider.id] = (provider, passed)
        }
        guard panel != nil else { return }
        if anchor == nil { anchorID = providers.first?.id }
        if anchor == nil { closePanel() } else { layoutPanel(animated: false, rebuild: true) }
    }

    private func makeItem(for provider: ProviderUsage) -> NSStatusItem {
        let name = "\(autosavePrefix)-\(provider.id)"
        let rank = providerOrder[provider.id]?.rank ?? 50
        UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position \(name)": 1000 - rank * 10])
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = name
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let id = items.first { $0.value.button === sender }?.key
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePanel()
            showMenu(at: sender)
        } else if panel != nil, anchorID == id {
            closePanel()
        } else {
            live?.refreshProviders()
            refresh()
            anchorID = id.flatMap { items[$0] == nil ? nil : $0 } ?? providers.first?.id
            guard anchor != nil else { return }
            placed = nil
            if panel == nil {
                if let fading {
                    self.fading = nil
                    panel = fading.panel
                    host = fading.host
                } else {
                    panel = makePanel()
                }
                layoutPanel(animated: false, rebuild: true)
                if let panel { present(panel, tail: placed?.tail) }
                startFollowing()
            } else {
                layoutPanel(animated: true, rebuild: true)
            }
        }
    }

    private func anchorRect() -> (rect: NSRect?, screen: NSScreen)? {
        guard let anchor, let window = anchor.window else { return nil }
        let local = anchor.convert(anchor.bounds, to: nil)
        var rect = window.convertToScreen(local)
        let inMenuBar = NSScreen.screens.first {
            $0.frame.minX <= rect.midX && rect.midX <= $0.frame.maxX && rect.minY >= $0.frame.maxY - 60
        }
        if let inMenuBar {
            if let bottom = menuBarBottom(on: inMenuBar) { rect.origin.y = bottom + local.minY }
            return (rect, inMenuBar)
        }
        let mouse = NSEvent.mouseLocation
        return (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main).map { (nil, $0) }
    }

    private func findMenuBars() {
        Task {
            menuBars = await Task.detached {
                let level = Int(CGWindowLevelForKey(.mainMenuWindow))
                let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
                return all.filter { $0[kCGWindowLayer as String] as? Int == level && $0[kCGWindowOwnerName as String] as? String == "Window Server" }
                    .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
            }.value
        }
    }

    private func menuBarBottom(on screen: NSScreen) -> CGFloat? {
        guard !menuBars.isEmpty, let primary = NSScreen.screens.first else { return nil }
        var ids = menuBars.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let windows = CGWindowListCreateDescriptionFromArray(CFArrayCreate(nil, &ids, ids.count, nil)) as? [[String: Any]] ?? []
        let bottoms = windows.compactMap { window -> CGFloat? in
            guard window[kCGWindowIsOnscreen as String] as? Bool == true,
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  screen.frame.minX <= bounds.midX, bounds.midX <= screen.frame.maxX else { return nil }
            return primary.frame.maxY - bounds.maxY
        }
        return bottoms.min() ?? screen.frame.maxY
    }

    private func layoutPanel(animated: Bool, rebuild: Bool) {
        guard let panel, let (rect, screen) = anchorRect() else { return }
        let width = UsagePanel.width
        let full = screen.frame
        let shown = rect.map { min(max((full.maxY - $0.minY) / $0.height, 0), 1) } ?? 0
        let centerX = rect.map(\.midX) ?? full.maxX - width + 30
        let x = placed.map(\.frame.minX) ?? min(max(centerX - 38, full.minX + 8), full.maxX - width - 8)
        let tailX = min(max(centerX - x, 24), width - 24)
        let tail: CGFloat? = shown > 0 ? tailX : nil

        if rebuild || tail != placed?.tail {
            host?.rootView = UsagePanel(providers: providers, tailX: tailX, showsTail: tail != nil) { [weak self] in self?.closePanel() }
        }
        let height = (rebuild ? nil : placed?.frame.height) ?? host?.fittingSize.height ?? 0
        let bodyTop = rect.map { min($0.minY - 4 - 9 * shown, full.maxY - 4) } ?? full.maxY - 4
        let top = bodyTop + 10
        let frame = NSRect(x: x, y: top - height, width: width, height: height)
        guard frame != placed?.frame || tail != placed?.tail else { return }
        placed = (frame, tail)
        if animated && !Motion.reduced {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.645, 0.045, 0.355, 1)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        panel.invalidateShadow()
    }

    private func startFollowing() {
        findMenuBars()
        followLink?.invalidate()
        followLink = panel?.contentView?.displayLink(target: self, selector: #selector(follow))
        followLink?.add(to: .main, forMode: .common)
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePanel() }
            }
        }
    }

    @objc private func follow() {
        layoutPanel(animated: false, rebuild: false)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        panel.setAccessibilityLabel("Weekly Usage")
        let bounds = NSRect(x: 0, y: 0, width: UsagePanel.width, height: 100)
        let host = NSHostingView(rootView: UsagePanel(providers: providers, tailX: 0, showsTail: false) {})
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        let container = NSView(frame: bounds)
        container.wantsLayer = true
        container.addSubview(host)
        panel.contentView = container
        self.host = host
        return panel
    }

    private func present(_ panel: NSPanel, tail: CGFloat?) {
        guard let layer = panel.contentView?.layer else { return }
        let resuming = layer.animation(forKey: "dismiss") != nil
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = resuming ? layer.presentation()?.opacity ?? 0 : 0
        fade.toValue = 1
        layer.removeAnimation(forKey: "dismiss")
        var animations = [fade]
        if !Motion.reduced && !resuming {
            let size = layer.bounds.size
            let scale: CGFloat = 0.96
            let shift = CATransform3DMakeTranslation((1 - scale) * ((tail ?? size.width) - size.width / 2), (1 - scale) * size.height / 2, 0)
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = NSValue(caTransform3D: CATransform3DScale(shift, scale, scale, 1))
            grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.19, 1, 0.22, 1)
        group.fillMode = .backwards
        layer.add(group, forKey: "present")
        panel.orderFrontRegardless()
        shadowTracker.follow(panel, view: panel.contentView, for: group.duration)
    }

    private func dismiss(_ panel: NSPanel) {
        guard let layer = panel.contentView?.layer else { return panel.orderOut(nil) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.15
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.45, 0.94)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        layer.removeAnimation(forKey: "present")
        layer.add(fade, forKey: "dismiss")
        shadowTracker.follow(panel, view: panel.contentView, for: fade.duration)
        DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration) { [weak self] in
            guard let self, self.fading?.panel === panel else { return }
            self.fading = nil
            panel.orderOut(nil)
            self.shadowTracker.stop(panel)
        }
    }

    private func closePanel() {
        if let panel {
            fading = (panel, host)
            dismiss(panel)
        }
        panel = nil
        host = nil
        anchorID = nil
        placed = nil
        followLink?.invalidate()
        followLink = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func showMenu(at button: NSStatusBarButton) {
        let menu = NSMenu()
        if let live {
            switch live.status {
            case .live:
                menu.addItem(NSMenuItem(title: "Live from T3 Code", action: nil, keyEquivalent: ""))
            case .connecting, .offline:
                menu.addItem(NSMenuItem(title: "Waiting for T3 Code", action: nil, keyEquivalent: ""))
            case .notPaired, .rejected:
                let connect = NSMenuItem(title: "Connect to T3 Code", action: #selector(connectT3), keyEquivalent: "")
                connect.target = self
                menu.addItem(connect)
            }
            menu.addItem(.separator())
        }
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit T3 Usage Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func connectT3() {
        Task {
            if await Task.detached(operation: { issueToken() }).value {
                live?.start()
            } else {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Couldn't connect to T3 Code"
                alert.informativeText = "Open T3 Code once so its t3 command is set up, then try again."
                alert.runModal()
            }
        }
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

@MainActor func pillImage(_ provider: ProviderUsage) -> NSImage? {
    var image: NSImage?
    ImageRenderer(content: Pill(provider: provider)).render { size, draw in
        let result = NSImage(size: size)
        for scale in [1.0, 2.0] {
            guard let context = CGContext(data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.scaleBy(x: scale, y: scale)
            draw(context)
            guard let cgImage = context.makeImage() else { continue }
            let rep = NSBitmapImageRep(cgImage: cgImage)
            rep.size = size
            result.addRepresentation(rep)
        }
        image = result.representations.isEmpty ? nil : result
    }
    return image
}

func printCheck(_ providers: [ProviderUsage]) {
    for provider in providers {
        print([provider.name, "\(provider.left)% left", subtitle(for: provider), othersLine(for: provider) ?? "", resetCreditsLine(for: provider) ?? "", refreshLine(for: provider) ?? ""].joined(separator: "\t"))
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--check") {
    let args = CommandLine.arguments
    let directory = args.indices.contains(flag + 1) ? URL(fileURLWithPath: args[flag + 1]) : cacheDirectory
    let providers = loadProviders(in: directory)
    if providers.isEmpty { print("No providers with weekly limits in \(directory.path)") }
    printCheck(providers)
    exit(0)
}

if CommandLine.arguments.contains("--connect") || CommandLine.arguments.contains("--live"),
   ProcessInfo.processInfo.environment["T3_USAGE_CACHE_DIR"] != nil {
    print("--connect and --live talk to the real T3 Code, so they don't run with T3_USAGE_CACHE_DIR set.")
    exit(2)
}

if CommandLine.arguments.contains("--connect") {
    let ok = issueToken()
    print(ok ? "Connected. Saved a read-only T3 Code key." : "Couldn't get a key from T3 Code's t3 command.")
    exit(ok ? 0 : 1)
}

if CommandLine.arguments.contains("--live") {
    setvbuf(stdout, nil, _IOLBF, 0)
    func printAges(_ providers: [ProviderUsage]) {
        print(providers.map { "\($0.name) checked \($0.checkedAt.map { "\(Int(-$0.timeIntervalSinceNow))s ago" } ?? "never")" }.joined(separator: " · "))
    }
    let args = CommandLine.arguments
    if let flag = args.firstIndex(of: "--stay"), let seconds = args.indices.contains(flag + 1) ? Double(args[flag + 1]) : nil {
        let start = Date()
        let live = MainActor.assumeIsolated {
            let live = LiveConnection()
            live.onChange = {
                let providers = live.providers ?? []
                let drawn = providers.compactMap(pillImage).count
                print(String(format: "%6.1fs", Date().timeIntervalSince(start)), providers.map { "\($0.name) \($0.left)%" }.joined(separator: " · "), "· drew \(drawn) pills")
            }
            live.onRefreshed = { ok in print(String(format: "%6.1fs", Date().timeIntervalSince(start)), ok ? "refreshed" : "refresh failed") }
            live.start()
            return live
        }
        RunLoop.main.run(until: start + seconds)
        print("Done: \(MainActor.assumeIsolated { live.status })")
        exit(0)
    }
    let live = MainActor.assumeIsolated {
        let live = LiveConnection()
        var printed = false
        live.onChange = {
            guard !printed, let providers = live.providers else { return }
            printed = true
            print("Snapshot:")
            printCheck(providers)
            printAges(providers)
        }
        live.onRefreshed = { ok in
            guard ok, let providers = live.providers else {
                print("Refresh failed.")
                exit(1)
            }
            print("After refresh:")
            printCheck(providers)
            printAges(providers)
            exit(0)
        }
        live.start()
        return live
    }
    RunLoop.main.run(until: Date() + 90)
    print("No refresh within 90 s: \(MainActor.assumeIsolated { live.status })")
    exit(1)
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
