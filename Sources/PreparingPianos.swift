import AppKit

/// This panel is only needed while an offline distribution expands its samples.
/// No Studio or PianoTone is constructed before the cache is ready.
@MainActor
final class PreparingPianos {
    private let window: NSWindow
    private let bar = NSProgressIndicator()
    private let label = NSTextField(labelWithString:"正在检查本地采样…")

    init() {
        window = NSWindow(contentRect: NSRect(x:0,y:0,width:432,height:156),
                          styleMask:[.titled], backing:.buffered, defer:false)
        window.title = "PianoLog"
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.center()
        let title = NSTextField(labelWithString:"正在准备钢琴音色")
        title.font = NSFont.systemFont(ofSize:17, weight:.semibold)
        let detail = NSTextField(labelWithString:"首次使用需约 8 GB 缓存空间，解压在这台 Mac 上完成。")
        detail.font = NSFont.systemFont(ofSize:12)
        detail.textColor = .secondaryLabelColor
        label.font = NSFont.monospacedDigitSystemFont(ofSize:12, weight:.regular)
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        for (view, y) in [(title,109), (detail,82), (bar,50), (label,18)] as [(NSView,Int)] {
            view.frame = NSRect(x:24,y:y,width:384,height:24)
            window.contentView?.addSubview(view)
        }
    }

    func start(resources:URL, destination:URL, done:@escaping (String?)->Void) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            let issue: String?
            do {
                try BankCache.restore(resources:resources, destination:destination) { fraction, name in
                    DispatchQueue.main.async {
                        self.bar.doubleValue = fraction
                        self.label.stringValue = "\(Int(fraction * 100))%    \(name)"
                    }
                }
                issue = nil
            } catch {
                issue = "部分音色未能准备完成，仍可使用可用的钢琴。\n" + error.localizedDescription
            }
            DispatchQueue.main.async {
                done(issue)
                self.window.orderOut(nil)
            }
        }
    }
}
