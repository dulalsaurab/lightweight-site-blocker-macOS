import AppKit

// Menu bar control for the siteblock daemon. Writes flag files that the root
// daemon (com.siteblock) picks up on its next 60s pass — no sudo needed:
//   ~/.siteblock-disabled    -> pause: force blocking OFF, even in schedule
//   ~/.siteblock-force       -> block now: force blocking ON, even off-hours
//   ~/.siteblock-extra-domains -> user-added sites, one per line
// The icon reflects the *effective* state by replicating the daemon's
// schedule logic locally, so it stays honest on weekends and off-hours.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let flagPath = NSString(string: "~/.siteblock-disabled").expandingTildeInPath
    private let forcePath = NSString(string: "~/.siteblock-force").expandingTildeInPath
    private let extraPath = NSString(string: "~/.siteblock-extra-domains").expandingTildeInPath
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
    private var isPaused: Bool { exists(flagPath) }
    private var isForced: Bool { exists(forcePath) }

    // Must match the daemon: Mon–Fri 08:00–17:59.
    private var inScheduleWindow: Bool {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: Date()) // 1=Sun … 7=Sat
        let hour = cal.component(.hour, from: Date())
        return (2...6).contains(weekday) && hour >= 8 && hour < 18
    }

    // FORCE > OVERRIDE > schedule, same precedence as the daemon.
    private var effectivelyBlocking: Bool {
        if isForced { return true }
        if isPaused { return false }
        return inScheduleWindow
    }

    private var extraSites: [String] {
        (try? String(contentsOfFile: extraPath, encoding: .utf8))?
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty } ?? []
    }

    private func writeExtras(_ sites: [String]) {
        if sites.isEmpty {
            try? FileManager.default.removeItem(atPath: extraPath)
        } else {
            try? (sites.joined(separator: "\n") + "\n")
                .write(toFile: extraPath, atomically: true, encoding: .utf8)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()
        // Re-evaluate periodically so the icon flips at window edges (e.g. 6pm)
        // and when an override auto-expires, without any user action.
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.refreshIcon()
        }
    }

    private func refreshIcon() {
        let title: String
        if effectivelyBlocking {
            title = "⛔️"
        } else if isPaused {
            title = "🟢"
        } else {
            title = "😴"
        }
        statusItem.button?.title = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let statusText: String
        if isForced {
            statusText = "Blocking now (manual override)"
        } else if isPaused {
            statusText = inScheduleWindow ? "Paused (auto-resumes in ≤12h)" : "Paused (off-hours anyway)"
        } else if inScheduleWindow {
            statusText = "Blocking now (scheduled)"
        } else {
            statusText = "Off-hours — not blocking"
        }
        let header = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Mutually exclusive controls — only show the ones that change state.
        if !isForced {
            let block = NSMenuItem(title: "Block now", action: #selector(forceBlock), keyEquivalent: "")
            block.target = self
            menu.addItem(block)
        }
        if !isPaused {
            let pause = NSMenuItem(title: "Pause blocking", action: #selector(pauseBlock), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)
        }
        if isForced || isPaused {
            let resume = NSMenuItem(
                title: "Follow schedule (Mon–Fri 8am–6pm)",
                action: #selector(followSchedule),
                keyEquivalent: ""
            )
            resume.target = self
            menu.addItem(resume)
        }

        menu.addItem(.separator())

        let add = NSMenuItem(title: "Block another site…", action: #selector(addSite), keyEquivalent: "")
        add.target = self
        menu.addItem(add)

        let extras = extraSites
        if !extras.isEmpty {
            let sub = NSMenu()
            for site in extras {
                let item = NSMenuItem(
                    title: "Unblock \(site)",
                    action: #selector(removeSite(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = site
                sub.addItem(item)
            }
            let parent = NSMenuItem(title: "Custom sites (\(extras.count))", action: nil, keyEquivalent: "")
            menu.addItem(parent)
            menu.setSubmenu(sub, for: parent)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
    }

    // Setting one override clears the other so they can never conflict.
    @objc private func forceBlock() {
        try? FileManager.default.removeItem(atPath: flagPath)
        FileManager.default.createFile(atPath: forcePath, contents: nil)
        refreshIcon()
    }

    @objc private func pauseBlock() {
        try? FileManager.default.removeItem(atPath: forcePath)
        FileManager.default.createFile(atPath: flagPath, contents: nil)
        refreshIcon()
    }

    @objc private func followSchedule() {
        try? FileManager.default.removeItem(atPath: flagPath)
        try? FileManager.default.removeItem(atPath: forcePath)
        refreshIcon()
    }

    @objc private func addSite() {
        let alert = NSAlert()
        alert.messageText = "Block another site"
        alert.informativeText =
            "Enter a domain, e.g. tiktok.com. The www. variant is added automatically. Takes effect within 60 seconds."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "example.com"
        alert.accessoryView = field
        alert.addButton(withTitle: "Block")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let domain = Self.normalizeDomain(field.stringValue) else {
            let err = NSAlert()
            err.alertStyle = .warning
            err.messageText = "Not a valid domain"
            err.informativeText = "\"\(field.stringValue)\" doesn't look like a domain. Try something like tiktok.com."
            err.runModal()
            return
        }

        var sites = extraSites
        for candidate in [domain, domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : "www.\(domain)"] {
            if !sites.contains(candidate) { sites.append(candidate) }
        }
        writeExtras(sites)
    }

    @objc private func removeSite(_ sender: NSMenuItem) {
        guard let site = sender.representedObject as? String else { return }
        // Drop the site and its www./bare twin together, since they were added as a pair.
        let twin = site.hasPrefix("www.") ? String(site.dropFirst(4)) : "www.\(site)"
        writeExtras(extraSites.filter { $0 != site && $0 != twin })
    }

    // Accepts bare domains or pasted URLs; returns a lowercased bare domain,
    // matching the strict character set the root daemon will accept.
    static func normalizeDomain(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = s.range(of: "://") { s = String(s[range.upperBound...]) }
        s = s.components(separatedBy: "/")[0].components(separatedBy: ":")[0]
        let pattern = "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$"
        guard s.count <= 253, s.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return s
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
