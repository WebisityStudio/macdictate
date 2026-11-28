import AppKit
import SwiftUI
import MacDictateCore

@MainActor final class IndicatorModel: ObservableObject {
    @Published var cue: IndicatorCue = .hidden
    @Published var level: Float = 0
    @Published var style: IndicatorStyle = .pill
}
private final class QuietPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
struct FrostedBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; return v }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
struct ListeningIndicator: View {
    @ObservedObject var model: IndicatorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isProblem: Bool { if case .notice = model.cue { return true }; return false }
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.08, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            if model.style == .glow && !isProblem {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: [.clear, .accentColor.opacity(0.55), .accentColor.opacity(0.9), .accentColor.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(height: 6 + CGFloat(model.level) * 8)
                    .blur(radius: 6)
                    .opacity(reduceMotion ? 0.85 : 0.6 + 0.3 * sin(time * 2))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 5)
                    .accessibilityLabel("Dictation active")
            } else {
                HStack(spacing: 12) {
                    switch model.cue {
                    case .listening(let app):
                        HStack(alignment: .center, spacing: 3) {
                            ForEach(0..<9) { i in
                                Capsule().fill(Color.accentColor)
                                    .frame(width: 3, height: 4 + CGFloat(model.level) * (reduceMotion ? 18 : CGFloat(12 + 14 * abs(sin(time * 7 + Double(i) * 0.8)))))
                            }
                        }.frame(width: 54, height: 28).accessibilityHidden(true)
                        Text(app.isEmpty ? "Listening" : app).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    case .working:
                        HStack(spacing: 5) { ForEach(0..<3) { i in Circle().frame(width: 5, height: 5).opacity(reduceMotion ? 0.7 : 0.35+0.65*abs(sin(time*3-Double(i)*0.7))) } }.frame(width: 44, height: 24).accessibilityLabel("Transcribing")
                    case .done: Image(systemName: "checkmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.green).accessibilityLabel("Inserted")
                    case .notice(let text): Image(systemName: "info.circle"); Text(text).font(.system(size: 12, weight: .medium)).lineLimit(2)
                    case .hidden: EmptyView()
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(FrostedBackground()).clipShape(Capsule())
                .overlay(Capsule().stroke(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 3)
                .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
@MainActor final class IndicatorPresenter {
    let model = IndicatorModel()
    private let panel: QuietPanel
    private var target: InsertionTarget?
    init() {
        panel = QuietPanel(contentRect: .init(x: 0, y: 0, width: 430, height: 90), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .statusBar; panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: ListeningIndicator(model: model))
    }
    func show(_ cue: IndicatorCue, target: InsertionTarget? = nil) {
        if let target { self.target = target }
        model.cue = cue
        guard cue != .hidden else { panel.orderOut(nil); return }
        let screen = targetScreen() ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let frame: NSRect
        if model.style == .glow, { if case .notice = cue { return false }; return true }() {
            frame = .init(x: screen.frame.minX+24, y: screen.frame.minY, width: screen.frame.width-48, height: 30)
        } else { frame = .init(x: screen.visibleFrame.midX-215, y: screen.visibleFrame.minY+14, width: 430, height: 90) }
        panel.setFrame(frame, display: true); panel.orderFrontRegardless()
    }
    private func targetScreen() -> NSScreen? {
        guard let window = target?.window else { return nil }
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let centre = CGPoint(x: point.x+dimensions.width/2, y: top-point.y-dimensions.height/2)
        return NSScreen.screens.first { $0.frame.contains(centre) }
    }
}
