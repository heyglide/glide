import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_: Notification) {
        let model = AppModel.shared
        Core.shared.onEvent = { e in
            model.handle(e)
            if ["cursor", "annotate", "ripple"].contains(e["type"] as? String ?? "") { OverlayController.shared.show() }
            if e["type"] as? String == "explain_3d" { ExplainerController.shared.show(e) }
        }
        Core.shared.start()
        model.load()

        NSApp.mainMenu = mainMenu()
        setUpStatusItem()
        HotKey.shared.action = { PushToTalk.shared.pressed() }
        HotKey.shared.release = { PushToTalk.shared.released() }
        HotKey.shared.register(model.settings.shortcut)
        InputWatch.shared.start()
        OverlayController.shared.show()

        if model.settings.onboarded { PanelController.shared.show() } else { SettingsController.shared.show() }
        Updater.shared.start()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        PanelController.shared.show() // Dock icon click
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    func applicationDockMenu(_: NSApplication) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Open Glide", action: #selector(openPanel), keyEquivalent: "")
        m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        return m
    }

    @objc func openPanel() { PanelController.shared.show() }
    @objc func openSettings() { SettingsController.shared.show() }
    @objc func stopTask() { AppModel.shared.stop() }
    @objc func newSession() { AppModel.shared.clearSession() }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let url = Bundle.main.url(forResource: "glyph", withExtension: "svg"), let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: 17, height: 17)
            img.isTemplate = true
            item.button?.image = img
        } else {
            item.button?.image = NSImage(systemSymbolName: "cursorarrow.motionlines", accessibilityDescription: "Glide")
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Glide", action: #selector(openPanel), keyEquivalent: "")
        menu.addItem(withTitle: "Stop Task", action: #selector(stopTask), keyEquivalent: "")
        menu.addItem(withTitle: "New Session", action: #selector(newSession), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(checkForUpdatesItem())
        menu.addItem(withTitle: "Quit Glide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func checkForUpdatesItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(Updater.check), keyEquivalent: "")
        item.target = Updater.shared
        return item
    }

    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "About Glide", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(checkForUpdatesItem())
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Glide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Glide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for sub in [app, edit, window] { let i = NSMenuItem(); i.submenu = sub; main.addItem(i) }
        return main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
