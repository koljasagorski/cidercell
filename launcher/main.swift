// cidercell launcher — a tiny AppKit menu-bar app.
//
// On launch it runs bin/start.sh; on quit (Cmd+Q, log out, shut down) it runs
// bin/stop.sh. No autostart, no LaunchAgent: the only way it runs is you opening it.
// The repository path is baked in at build time as CidercellRepo in Info.plist.
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let repo: String =
        Bundle.main.object(forInfoDictionaryKey: "CidercellRepo") as? String ?? ""
    private var busy = false
    private var stopped = false

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "🍏"
        rebuildMenu(status: "starting…")

        // Run stop.sh on log out / shut down too, not only on Quit.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(willPowerOff),
            name: NSWorkspace.willPowerOffNotification, object: nil)

        runScript("start") { [weak self] code in
            self?.rebuildMenu(status: code == 0 ? "running" : "start failed (\(code))")
        }
    }

    @objc private func willPowerOff() { shutdownCidercell() }

    func applicationWillTerminate(_ note: Notification) { shutdownCidercell() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if stopped { return .terminateNow }
        rebuildMenu(status: "stopping…")
        runScript("stop") { _ in
            self.stopped = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func shutdownCidercell() {
        guard !stopped else { return }
        stopped = true
        // Synchronous best-effort stop so it completes before the session ends.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["\(repo)/bin/stop.sh"]
        try? p.run()
        p.waitUntilExit()
    }

    private func rebuildMenu(status: String) {
        let menu = NSMenu()
        menu.addItem(withTitle: "cidercell — \(status)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open ARTEX UI", action: #selector(openUI), keyEquivalent: "o")
        menu.addItem(withTitle: "Restart", action: #selector(restart), keyEquivalent: "r")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit (stops the VM)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func openUI() {
        // start.sh writes the live UI URL (ARTEX on the mgmt net); fall back to the default.
        let urlFile = "\(NSHomeDirectory())/VMs/cidercell/run/ui-url"
        var ui = "http://10.13.37.137:8787"
        if let s = try? String(contentsOfFile: urlFile, encoding: .utf8) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { ui = trimmed }
        }
        if let url = URL(string: ui) { NSWorkspace.shared.open(url) }
    }

    @objc private func restart() {
        guard !busy else { return }
        rebuildMenu(status: "restarting…")
        runScript("stop") { [weak self] _ in
            self?.runScript("start") { code in
                self?.rebuildMenu(status: code == 0 ? "running" : "start failed (\(code))")
            }
        }
    }

    private func runScript(_ name: String, done: @escaping (Int32) -> Void) {
        busy = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["\(repo)/bin/\(name).sh", "--no-browser"]
        let log = FileHandle(forWritingAtPath: "\(NSHomeDirectory())/VMs/cidercell/logs/launcher-\(name).log")
        if let log = log { p.standardOutput = log; p.standardError = log }
        p.terminationHandler = { proc in
            DispatchQueue.main.async { self.busy = false; done(proc.terminationStatus) }
        }
        do { try p.run() } catch { busy = false; done(127) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu-bar only, no dock icon
app.run()
