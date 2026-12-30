import SwiftUI
import AppKit

/// Run in a separate process. No global event taps or keyboard permissions.
/// The mouse events below are dispatched directly to this test's own off-screen window.
@main struct WindowTest {
    @MainActor static func main() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let dst = URL(fileURLWithPath:CommandLine.arguments[1])
            .appendingPathComponent(UUID().uuidString,isDirectory:true)
        let studio = Studio(store: TakeStore(folder:dst.appendingPathComponent("Takes")))
        studio.volume = 0
        let w = StudioWindow(studio)
        studio.start(w)
        studio.choose(nil)
        w.setFrameOrigin(CGPoint(x:8000,y:2900))
        w.orderFrontRegardless()
        defer { studio.shutdown(); w.orderOut(nil) }
        func wait(_ seconds:Double = 0.1) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow:seconds))
        }
        func snap(_ name:String) throws {
            wait(0.3)
            w.layoutIfNeeded()
            w.displayIfNeeded()
            let view = w.contentView!.superview!
            let image = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(name+".png"))
        }
        func click(_ x: Double, _ y: Double) {
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = NSEvent.mouseEvent(with:type, location:CGPoint(x:x,y:w.frame.height-y),modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,
                    eventNumber:1,clickCount:1,pressure:1)!
                NSApp.sendEvent(event)
                wait(0.08)
            }
        }
        func keyTap(_ code: UInt16, _ chars: String) {
            for type in [NSEvent.EventType.keyDown,.keyUp] {
                let event = NSEvent.keyEvent(with: type, location:.zero, modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
                    context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code)!
                let used = studio.handleKeyEvent(event)
                precondition(type == .keyUp || used)
                wait(0.04)
            }
        }
        studio.volume = 0.76
        try snap("PianoLog")
        studio.volume = 0
        wait()
        let originalTone = studio.tone
        if PianoTone.concert.available {
            studio.togglePlay()
            click(193,239)
            let switchedAt = studio.position
            precondition(studio.isPlaying && studio.tone != originalTone && switchedAt > 0, "Next piano")
            click(22,239)
            precondition(studio.isPlaying && studio.position > switchedAt && studio.tone == originalTone, "Previous piano")
            studio.escape()
            print("PASS tone arrows while playing")
        }
        click(417,56)
        precondition(studio.mode == .armed)
        click(681,w.frame.height-31)
        precondition(studio.mode == .recording && studio.score.notes.count == 1)
        click(417,56)
        precondition(studio.mode == .ready && studio.take.events.count == 2)
        print("PASS record button, mouse piano, stop")
        studio.open(.demo)
        wait(0.25)
        click(750,170)
        precondition((7.6...8.6).contains(studio.position))
        wait()
        click(970,57)
        precondition((0.2...0.4).contains(studio.volume), "Slider value \(studio.volume)")
        studio.volume = 0
        click(850,56)
        precondition(!studio.monitor)
        studio.monitor = true
        print("PASS seek, volume and monitor")
        // AppKit can shorten the window to the usable display height. Locate
        // C3 in the actual piano roll rather than assuming a fixed row height.
        let center = CGPoint(x:469, y:w.frame.height / 2)
        guard let pad = w.contentView?.hitTest(center) as? TouchSurface.Pad else {
            preconditionFailure("Missing piano roll input surface")
        }
        let roll = RollView(studio:studio)
        let (low,high) = studio.score.pitchBounds
        let step = (pad.bounds.height - roll.ruler - roll.foot) / Double(high-low+1)
        let c3 = roll.ruler + (Double(high-48) + 0.5) * step
        click(center.x, w.frame.height - pad.convert(CGPoint(x:0,y:c3),to:nil).y)
        precondition(studio.selectedNote != nil, "Piano roll hit test")
        let index = studio.selectedNote!
        let bar = studio.score.notes[index]
        precondition(bar.pitch == 48 && bar.start == 0, "Expected first C3")
        let before = studio.take
        studio.editPitch = 47
        studio.editVelocity = 100
        studio.saveNoteCopy()
        precondition(studio.take.id != before.id && !studio.take.isDemo)
        precondition(studio.take.events[bar.attackIndex].data1 == 47 && studio.take.events[bar.attackIndex].data2 == 100)
        precondition(studio.take.events[bar.releaseIndex!].data1 == 47 && Take.demo.events == before.events)
        studio.updateTempo(128)
        precondition(studio.take.bpm == 128 && studio.take.duration == before.duration)
        studio.click = true
        studio.cycle = true
        studio.seek(studio.take.duration - 0.08)
        studio.togglePlay()
        wait(0.25)
        precondition(studio.isPlaying && studio.position < 1)
        studio.escape()
        studio.click = false
        studio.cycle = false
        print("PASS non-destructive pitch + velocity editing, grid tempo, click and cycle")
        keyTap(15,"r")
        precondition(studio.mode == .armed)
        keyTap(0,"a")
        keyTap(13,"w")
        precondition(studio.mode == .recording && studio.score.notes.count == 2)
        keyTap(49," ")
        precondition(studio.mode == .ready && studio.take.events.count == 4)
        precondition(studio.take.events[0].data1 == 60 && studio.take.events[2].data1 == 61)
        print("PASS key handler for R, A, W, space")
        studio.beginRename()
        studio.newName = "键盘试录"
        studio.commitRename()
        wait()
        let id = studio.take.id
        studio.archive(studio.take)
        precondition(studio.library.contains { $0.id == id && $0.archived && $0.title == "键盘试录" })
        let midi = dst.appendingPathComponent("test.mid")
        try Take.demo.midi().write(to:midi)
        studio.importMIDI(midi)
        for _ in 0..<120 where studio.busy || studio.isSaving { wait(0.04) }
        precondition(studio.take.title == Take.demo.title && !studio.take.isDemo && studio.problem == nil)
        studio.export(.both,folder:dst)
        studio.selectTone(originalTone == .concert ? .soft : .concert)
        precondition(studio.busy && studio.tone == originalTone, "Tone changed during export")
        for _ in 0..<250 where studio.busy { wait(0.04) }
        precondition(studio.lastExport.count == 2 && studio.problem == nil)
        w.setFrame(NSRect(origin:w.frame.origin,size:StudioWindow.smallSize),display:true)
        if PianoTone.steinway.available { studio.selectTone(.steinway) }
        try snap("PianoLog-compact")
        studio.selectTone(originalTone)
        print("PASS rename, archive, import, dual export | \(dst.path)")
    }
}
