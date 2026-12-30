import SwiftUI
// Alias selects the property wrapper on SDKs which also ship a State macro.
typealias Local<Value> = SwiftUI.State<Value>


extension Color {
    init(_ hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

enum Ink {
    static let base = Color(0x292A2C)
    static let header = Color(0x414244)
    static let side = Color(0x292A2C)
    static let panel = Color(0x36373A)
    static let inset = Color(0x292B2E)
    static let hover = Color.white.opacity(0.062)
    static let border = Color.white.opacity(0.085)
    static let line = Color(0x303136)
    static let paper = Color(0xF3F3F5)
    static let body = Color(0xD2D3D5)
    static let muted = Color(0xAFB1B5)
    static let gold = Color(0x69AEFF)
    static let mint = Color(0x96DE66)
    static let red = Color(0xFF514D)
    static let green = Color(0x83D658)
    static let blue = Color(0x2475DB)
    static let purple = Color(0xA76EEF)
    static let seam = Color.black.opacity(0.56)
    static let grand: NSImage = {
        let file = Bundle.main.url(forResource: "Grand", withExtension: "png")
        let path = URL(filePath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Grand.png")
        return NSImage(contentsOf: file ?? path) ?? NSImage()
    }()
    static let brand: NSImage = {
        let file = Bundle.main.url(forResource: "Mark", withExtension: "png")
        let path = URL(filePath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Mark.png")
        return NSImage(contentsOf: file ?? path) ?? NSImage()
    }()
}

struct EdgeLine: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Ink.border).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

struct TapStyle: ButtonStyle {
    var fill: Color = .clear
    var radius: CGFloat = 7
    var outline: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        TapSurface(label: configuration.label, pressed: configuration.isPressed, style: self)
    }
    struct TapSurface: View {
        var label: ButtonStyleConfiguration.Label
        var pressed: Bool
        var style: TapStyle
        @Local private var hover = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.radius, style: .continuous)
            label.contentShape(shape)
                .background(shape.fill(style.fill))
                .background(shape.fill(hover && enabled ? Ink.hover : .clear))
                .overlay(shape.strokeBorder(style.outline ? Ink.border : .clear, lineWidth: 1))
                .brightness(hover && enabled ? 0.045 : 0)
                .opacity(enabled ? pressed ? 0.64 : 1 : 0.4)
                .onHover { hover = $0 }
        }
    }
}

struct ToolButton: View {
    let icon: String
    let hint: String
    var size: CGFloat = 15
    var tint: Color = Ink.body
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .medium))
                .foregroundStyle(tint).frame(width: 29, height: 29)
        }.buttonStyle(TapStyle()).help(hint).accessibilityLabel(hint)
    }
}

struct KeyCap: View {
    var label: String
    var body: some View {
        Text(label).font(.system(size: 11, weight: .medium))
            .foregroundStyle(Ink.body)
            .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Ink.border))
    }
}

struct Level: View {
    @Binding var value: Double
    var tint: Color = Ink.body
    var label: String = "主音量"
    var body: some View {
        GeometryReader { proxy in
            let span = max(1, proxy.size.width - 10)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.48)).frame(height: 4)
                Capsule().fill(tint).frame(width: value * span + 5, height: 4)
                Circle().fill(Color(0xF6F5F1)).frame(width: 10, height: 10)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1).offset(x: value * span)
            }
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .overlay(TouchSurface(change: { point in
                value = min(1, max(0, (point.x - 5) / span))
            }, end: {}))
        }.frame(height: 22)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100))%")
        .accessibilityAdjustableAction { direction in value = min(1, max(0, value + (direction == .increment ? 0.05 : -0.05))) }
    }
}

extension View {
    func quietMenu() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().buttonStyle(.plain)
    }
}

/// Use mouse-down directly so a short tap plays even if the pointer never moves.
struct TouchSurface: NSViewRepresentable {
    let change: (CGPoint) -> Void
    let end: () -> Void
    final class Pad: NSView {
        var change: ((CGPoint) -> Void)?
        var end: (() -> Void)?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { change?(convert(event.locationInWindow,from:nil)) }
        override func mouseDragged(with event: NSEvent) { change?(convert(event.locationInWindow,from:nil)) }
        override func mouseUp(with event: NSEvent) { end?() }
    }
    func makeNSView(context:Context) -> Pad { Pad() }
    func updateNSView(_ nsView:Pad,context:Context) { nsView.change = change; nsView.end = end }
}
