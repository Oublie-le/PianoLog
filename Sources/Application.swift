import AppKit

@main
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private lazy var studio = Studio()
    private var window: StudioWindow?
    private var pendingPacks: [URL] = []

    // Finder can send an open event before the studio window has been created.
    func application(_ application: NSApplication, open urls: [URL]) {
        let packs = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pianopack" }
        guard !packs.isEmpty else { return }
        if let window {
            window.makeKeyAndOrderFront(nil)
            studio.importPacks(packs)
        } else {
            pendingPacks.append(contentsOf: packs)
        }
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let resources = Bundle.main.resourceURL,
           let destination = PianoTone.cacheDirectory {
            PreparingPianos().start(resources:resources, destination:destination) { [weak self] issue in
                self?.showStudio(issue)
            }
        } else {
            showStudio(nil)
        }
    }

    private func showStudio(_ issue: String?) {
        let w = StudioWindow(studio)
        window = w
        w.delegate = self
        installMenus()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        studio.start(w)
        if !pendingPacks.isEmpty {
            studio.importPacks(pendingPacks)
            pendingPacks = []
        }
        if let issue { studio.problem = [studio.problem, issue].compactMap { $0 }.joined(separator:"\n") }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard window != nil else { return .terminateNow }
        if studio.busy { NSSound.beep(); return .terminateCancel }
        return .terminateNow
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { !studio.busy }
    func windowDidResignKey(_ notification:Notification) { studio.focusLost() }
    func applicationWillTerminate(_ notification:Notification) { if window != nil { studio.shutdown() } }

    @objc private func importItem() { studio.importPanel() }
    @objc private func importPackItem() { studio.importPackPanel() }
    @objc private func exportItem() { studio.exportPanel(.both) }
    @objc private func renameItem() { if !studio.blocked { studio.beginRename() } }
    @objc private func guide() { if !studio.blocked { studio.help() } }

    private func installMenus() {
        let bar = NSMenu()
        func menu(_ name:String) -> NSMenu {
            let item = NSMenuItem()
            item.submenu = NSMenu(title:name)
            bar.addItem(item)
            return item.submenu!
        }
        let app = menu("PianoLog")
        app.addItem(withTitle:"关于 PianoLog",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏 PianoLog",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出 PianoLog",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = menu("文件")
        file.addItem(withTitle:"导入 MIDI…",action:#selector(importItem),keyEquivalent:"o").target = self
        file.addItem(withTitle:"导入音色包…",action:#selector(importPackItem),keyEquivalent:"").target = self
        file.addItem(withTitle:"导出 MIDI 和 WAV…",action:#selector(exportItem),keyEquivalent:"e").target = self
        file.addItem(withTitle:"重命名录音…",action:#selector(renameItem),keyEquivalent:"l").target = self
        file.addItem(.separator())
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = menu("编辑")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let window = menu("窗口")
        window.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        window.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = window
        let help = menu("帮助")
        help.addItem(withTitle:"使用 PianoLog",action:#selector(guide),keyEquivalent:"?").target = self
        NSApp.mainMenu = bar
    }
}
