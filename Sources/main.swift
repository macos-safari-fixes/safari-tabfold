import AppKit
import ApplicationServices
import ServiceManagement

private let title = "TabFold"
private let permissionURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

// All Accessibility IPC runs on one background queue, never in the menu loop.
private final class SafariWorker {
    private var pid: pid_t = -1
    private var watcher = Watcher<AXNode>()

    func reset() {
        watcher = Watcher<AXNode>()
        pid = -1
    }

    func run(pid: pid_t, expand: Bool, manual: Bool, valid: () -> Bool) -> (String, String, String) {
        if self.pid != pid { reset(); self.pid = pid }
        let app = AXNode(AXUIElementCreateApplication(pid))
        AXUIElementSetMessagingTimeout(app.element, 0.35)
        let attrs = app.read(["AXFocusedWindow", "AXFrontmost"])
        guard attrs["AXFrontmost"] as? Bool == true, let window = attrs["AXFocusedWindow"] as? AXNode,
              window.read(["AXRole"])["AXRole"] as? String == "AXWindow" else {
            return ("Waiting for a Safari window", watcher.lastAction, watcher.diagnostic)
        }
        watcher.update(window: window, expand: expand, force: manual) {
            guard valid() && NSEvent.pressedMouseButtons == 0 else { return false }
            let current = app.read(["AXFocusedWindow", "AXFrontmost"])
            return current["AXFrontmost"] as? Bool == true && current["AXFocusedWindow"] as? AXNode == window
        }
        return (watcher.status, watcher.lastAction, watcher.diagnostic)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let status = NSMenuItem(title: "Waiting for Safari", action: nil, keyEquivalent: "")
    private let activity = NSMenuItem(title: "No switches yet", action: nil, keyEquivalent: "")
    private let menu = NSMenu()
    private var pauseItem: NSMenuItem!
    private var expandItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var foldItem: NSMenuItem!
    private var timer: Timer?
    private var busy = false
    private var requested = false
    private var trusted = false
    private var paused = false
    private var diagnostic = "No scan yet"
    private let worker = SafariWorker()
    private let queue = DispatchQueue(label: "local.tabfold.sidebar", qos: .utility)
    private var job = Progress(totalUnitCount: 1)
    private var expand: Bool {
        get { UserDefaults.standard.bool(forKey: "expandActive") }
        set { UserDefaults.standard.set(newValue, forKey: "expandActive") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "TabFold for Safari"
        menu.autoenablesItems = false
        menu.delegate = self
        for line in [status, activity] { line.isEnabled = false; menu.addItem(line) }
        menu.addItem(.separator())
        pauseItem = add("Pause TabFold", #selector(togglePause))
        expandItem = add("Also Expand Selected Group", #selector(toggleExpand))
        foldItem = add("Collapse Other Groups Now", #selector(fold))
        menu.addItem(.separator())
        loginItem = add("Open at Login", #selector(toggleLogin))
        _ = add("Accessibility Settings…", #selector(settings))
        _ = add("Copy Sidebar Diagnostics", #selector(copyDetails))
        _ = add("About TabFold…", #selector(about))
        menu.addItem(.separator())
        _ = add("Quit TabFold", #selector(quit), key: "q")
        item.menu = menu
        trusted = AXIsProcessTrusted()
        icon()
        if !trusted { setup() }
        tick()
        let clock = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in self?.tick() }
        clock.tolerance = 0.065
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    private func add(_ label: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: label, action: action, keyEquivalent: key)
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    private func icon() {
        let symbol = !trusted ? "exclamationmark.circle" : (paused ? "pause.circle" : "sidebar.left")
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            image.isTemplate = true
            item.button?.image = image
        } else { item.button?.title = title }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pauseItem.title = paused ? "Resume TabFold" : "Pause TabFold"
        expandItem.state = expand ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        foldItem.isEnabled = trusted && !paused && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Safari"
    }

    private func tick() {
        let allowed = AXIsProcessTrusted()
        if allowed != trusted { trusted = allowed; cancel(); icon() }
        if !trusted { status.title = "Allow Accessibility to start"; return }
        if paused { status.title = "Paused"; return }
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.Safari" else {
            requested = false
            status.title = "Waiting for Safari"
            return
        }
        guard !busy && NSEvent.pressedMouseButtons == 0 else { return }
        let manual = requested, shouldExpand = expand, pid = app.processIdentifier
        requested = false
        busy = true
        let token = Progress(totalUnitCount: 1)
        job = token
        queue.async { [worker] in
            let result = worker.run(pid: pid, expand: shouldExpand, manual: manual) { !token.isCancelled }
            DispatchQueue.main.async {
                self.busy = false
                guard !token.isCancelled else { return }
                self.status.title = result.0
                self.activity.title = result.1
                self.diagnostic = result.2
            }
        }
    }

    private func cancel() {
        job.cancel()
        requested = false
        queue.async { [worker] in worker.reset() }
    }

    @objc private func togglePause() { paused.toggle(); cancel(); icon(); tick() }
    @objc private func toggleExpand() { expand.toggle() }
    @objc private func fold() { requested = true; tick() }
    @objc private func quit() { job.cancel(); NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() }
            else if service.status != .requiresApproval { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            let alert = NSAlert(error: error)
            alert.informativeText += "\nTry moving TabFold to Applications and reopening it."
            alert.runModal()
        }
    }

    @objc private func copyDetails() {
        let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
        let version = safariURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String } ?? "unknown"
        let info = ["TabFold 1.0 • Safari " + version, ProcessInfo.processInfo.operatingSystemVersionString,
                    status.title, activity.title, diagnostic].joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(info, forType: .string)
    }

    private func setup() {
        status.title = "Allow Accessibility to start"
        let prompt = NSAlert()
        prompt.messageText = "Let TabFold fold Safari’s tab groups"
        prompt.informativeText = "Enable TabFold in Privacy & Security → Accessibility. macOS grants broad control with this permission. TabFold uses it only for Safari’s sidebar and group picker.\n\nShow the Tab Groups sidebar in Safari and switch groups. Use the menu bar icon to pause or quit."
        prompt.addButton(withTitle: "Set Up Accessibility")
        prompt.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if prompt.runModal() == .alertFirstButtonReturn {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
    }

    @objc private func settings() { NSWorkspace.shared.open(permissionURL) }
    @objc private func about() {
        let alert = NSAlert()
        alert.messageText = "TabFold 1.0"
        alert.informativeText = "Show Safari’s Tab Groups sidebar (⇧⌘L). When you switch groups, TabFold folds the other groups in that window. To open the selected one too, enable Also Expand Selected Group.\n\nTabFold runs locally. It doesn’t save names, read webpages or send data. Diagnostics contain control types, row positions and states only."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

let application = NSApplication.shared
private let delegate = AppDelegate()
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
