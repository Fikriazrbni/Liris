import AppKit
import SwiftUI

private enum OverlayLayout {
    static let outerPadding: CGFloat = 4
    static let horizontalPadding: CGFloat = 22
    static let verticalPadding: CGFloat = 14
    static let lockSize = NSSize(width: 28, height: 22)
}

@MainActor
final class OverlayController: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    private var panel: NSPanel?
    private var unlockPanel: NSPanel?
    private var screenObserver: NSObjectProtocol?
    private var temporarilyHidden = false

    init(model: AppModel) {
        self.model = model
        super.init()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.ensureOnScreen() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func show() {
        guard let model else { return }
        temporarilyHidden = false
        if panel == nil {
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let defaultWidth = min(800, visible.width - 80)
            let defaultHeight: CGFloat = model.overlayMode == .classic ? 184 : 96
            var frame = NSRect(x: visible.midX - defaultWidth / 2, y: visible.minY + 60, width: defaultWidth, height: defaultHeight)
            if let saved = UserDefaults.standard.string(forKey: "overlayFrame") {
                let rect = NSRectFromString(saved)
                if let clamped = Self.validatedFrame(rect, minSize: minSize(for: model.overlayMode), maxSize: maxSize) {
                    frame = clamped
                }
            }
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
            panel.title = "Liris Overlay"
            panel.isFloatingPanel = true; panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isOpaque = false; panel.backgroundColor = .clear
            panel.hasShadow = model.overlayMode != .minimal
            panel.isMovableByWindowBackground = !model.overlayLocked
            panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
            panel.minSize = minSize(for: model.overlayMode); panel.maxSize = maxSize
            let hostingView = NSHostingView(rootView: OverlayView(interactive: true).environmentObject(model))
            hostingView.sizingOptions = []
            panel.contentView = hostingView
            panel.delegate = self
            self.panel = panel
        }
        updateAppearance()
        panel?.orderFrontRegardless()
        model.overlayVisible = true
        updateLock()
    }

    func hide() {
        temporarilyHidden = false
        unlockPanel?.orderOut(nil)
        panel?.orderOut(nil)
        model?.overlayVisible = false
    }

    func setTemporarilyHidden(_ hidden: Bool) {
        guard let panel, let model, model.overlayVisible else { return }
        temporarilyHidden = hidden
        if hidden {
            unlockPanel?.orderOut(nil)
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            updateLock()
        }
    }

    func updateAppearance() {
        guard let panel, let model else { return }
        let targetMin = minSize(for: model.overlayMode)
        panel.minSize = targetMin
        panel.maxSize = maxSize
        panel.hasShadow = model.overlayMode != .minimal
        panel.isMovableByWindowBackground = !model.overlayLocked
        var frame = panel.frame
        if model.overlayMode == .classic && frame.height < targetMin.height {
            frame.size.height = max(180, targetMin.height)
            panel.setFrame(frame, display: true, animate: true)
        } else if model.overlayMode != .classic && frame.height > 140 {
            let delta = frame.height - 96
            frame.origin.y += delta / 2
            frame.size.height = 96
            panel.setFrame(frame, display: true, animate: true)
        }
        positionUnlockPanel()
    }

    func updateLock() {
        guard let panel, let model else { return }
        panel.ignoresMouseEvents = model.overlayLocked
        panel.isMovableByWindowBackground = !model.overlayLocked
        guard model.overlayLocked, panel.isVisible, !temporarilyHidden else {
            unlockPanel?.orderOut(nil)
            return
        }

        // Only the lock button intercepts clicks while the lyrics panel is click-through.
        let control = unlockPanel ?? makeUnlockPanel()
        unlockPanel = control
        positionUnlockPanel()
        if control.parent !== panel { panel.addChildWindow(control, ordered: .above) }
        control.orderFrontRegardless()
    }

    private var maxSize: NSSize { NSSize(width: 1200, height: 400) }

    private func minSize(for mode: OverlayMode) -> NSSize {
        switch mode {
        case .classic: NSSize(width: 460, height: 146)
        case .compact, .minimal: NSSize(width: 360, height: 76)
        }
    }

    static func validatedFrame(_ rect: NSRect, minSize: NSSize, maxSize: NSSize, screens: [NSRect]? = nil) -> NSRect? {
        guard rect.width.isFinite, rect.height.isFinite, rect.origin.x.isFinite, rect.origin.y.isFinite else { return nil }
        let frames = screens ?? NSScreen.screens.map(\.visibleFrame)
        guard let host = frames.first(where: { visible in
            let intersection = visible.intersection(rect)
            return intersection.width >= 120 && intersection.height >= 60
        }) else { return nil }
        var clamped = rect
        clamped.size.width = min(maxSize.width, max(minSize.width, clamped.size.width))
        clamped.size.height = min(maxSize.height, max(minSize.height, clamped.size.height))
        clamped.origin.x = min(host.maxX - clamped.size.width, max(host.minX, clamped.origin.x))
        clamped.origin.y = min(host.maxY - clamped.size.height, max(host.minY, clamped.origin.y))
        return clamped
    }

    private func ensureOnScreen() {
        guard let panel, let model else { return }
        if Self.validatedFrame(panel.frame, minSize: minSize(for: model.overlayMode), maxSize: maxSize) == nil {
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let width = min(panel.frame.width, visible.width - 80)
            let height = panel.frame.height
            let reset = NSRect(x: visible.midX - width / 2, y: visible.minY + 60, width: width, height: height)
            panel.setFrame(reset, display: true)
        }
        positionUnlockPanel()
    }

    private func makeUnlockPanel() -> NSPanel {
        let control = NSPanel(contentRect: NSRect(origin: .zero, size: OverlayLayout.lockSize),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        control.title = "Unlock Overlay"
        control.level = .floating
        control.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        control.isOpaque = false
        control.backgroundColor = .clear
        control.hasShadow = true
        control.hidesOnDeactivate = false
        control.isReleasedWhenClosed = false
        control.isExcludedFromWindowsMenu = true

        let button = OverlayUnlockButton(frame: NSRect(origin: .zero, size: OverlayLayout.lockSize))
        button.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Unlock Overlay")
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = .white.withAlphaComponent(0.92)
        button.toolTip = "Unlock Overlay (⌃⌥K)"
        button.setAccessibilityLabel("Unlock Overlay")
        button.target = self
        button.action = #selector(unlockOverlay)
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.10, alpha: 0.78).cgColor
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        button.layer?.borderWidth = 1
        button.layer?.cornerRadius = OverlayLayout.lockSize.height / 2
        control.contentView = button
        return control
    }

    private func positionUnlockPanel() {
        guard let panel, let unlockPanel else { return }
        let x = panel.frame.maxX - OverlayLayout.outerPadding - OverlayLayout.horizontalPadding - OverlayLayout.lockSize.width
        let y = panel.frame.maxY - OverlayLayout.outerPadding - OverlayLayout.verticalPadding - OverlayLayout.lockSize.height
        unlockPanel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    @objc private func unlockOverlay() {
        model?.overlayLocked = false
        updateLock()
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame()
        positionUnlockPanel()
    }

    func windowDidResize(_ notification: Notification) {
        saveFrame()
        positionUnlockPanel()
    }

    private func saveFrame() {
        if let panel { UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "overlayFrame") }
    }
}

private final class OverlayUnlockButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
    }
}

struct OverlayView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false
    var interactive = false

    private var isMinimal: Bool { model.overlayMode == .minimal }
    private var isCompact: Bool { model.overlayMode == .compact }
    private var showChrome: Bool {
        if isMinimal {
            return (interactive && hovered && !model.overlayLocked) || model.audioActivity.isEngaged || model.transientNotice != nil
        }
        return !interactive || hovered || model.audioActivity.isEngaged || model.transientNotice != nil
    }
    private var cornerRadius: CGFloat { isCompact ? 15 : 18 }

    private var trackLabel: String {
        guard model.hasTrack else { return "Waiting for music" }
        let artist = [model.snapshot?.artist, model.record?.artistName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let artist else { return model.title }
        return "\(model.title) · \(artist)"
    }

    private var activeLyric: String {
        guard model.record?.hasSync == false else { return model.currentText }
        return model.record?.instrumental == true ? "♪ Instrumental" : "These lyrics have no timestamps"
    }

    private func lyricRows(fontSize: CGFloat, activeLineLimit: Int) -> some View {
        VStack(spacing: isCompact || isMinimal ? 0 : 5) {
            if model.overlayMode == .classic {
                nearbyLyric(model.previousText, fontSize: fontSize)
            }
            Text(activeLyric)
                .font(.system(size: fontSize, weight: .semibold)).tracking(-0.4)
                .foregroundStyle(model.accent)
                .lineLimit(activeLineLimit)
                .minimumScaleFactor(0.62)
                .shadow(color: .black.opacity(isMinimal ? 0.85 : 0.45), radius: isMinimal ? 8 : 3, x: 0, y: 1)
                .id(activeLyric)
                .transition(reduceMotion ? .identity : .opacity)
            if model.overlayMode == .classic {
                nearbyLyric(model.nextText, fontSize: fontSize)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: activeLyric)
    }

    private func nearbyLyric(_ text: String, fontSize: CGFloat) -> some View {
        Text(text.isEmpty ? " " : text)
            .font(.system(size: max(13, fontSize * 0.54), weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
            .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
            .lineLimit(1)
            .accessibilityHidden(text.isEmpty)
    }

    @ViewBuilder private var backgroundSurface: some View {
        if isMinimal {
            if hovered && !model.overlayLocked && interactive {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Palette.background.opacity(0.45))
                    .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.white.opacity(0.14)))
            } else if interactive && !model.overlayLocked {
                // Keep a virtually invisible hit-testable surface so hover and drag still work in Minimal mode.
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.black.opacity(0.002))
            } else {
                Color.clear
            }
        } else {
            ZStack {
                if model.overlayVibrancy {
                    VisualEffectBackdrop(cornerRadius: cornerRadius)
                        .opacity(min(1, max(0.35, model.opacity)))
                }
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Palette.background.opacity(model.overlayVibrancy ? model.opacity * 0.68 : model.opacity))
            }
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.white.opacity(hovered && !model.overlayLocked ? 0.18 : 0.1)))
        }
    }

    var body: some View {
        VStack(spacing: isCompact || isMinimal ? 4 : 8) {
            HStack(spacing: 7) {
                Image(nsImage: LirisMark.image).resizable().scaledToFit().frame(width: 15, height: 10)
                    .foregroundStyle(model.accent).accessibilityHidden(true)
                Text("LIRIS").tracking(1.8)
                Text("/").foregroundStyle(.white.opacity(0.22))
                Text(trackLabel).lineLimit(1).help(trackLabel)
                if model.hasTrack && !model.demo {
                    Image(systemName: model.syncNeedsAttention ? "exclamationmark.circle" : "checkmark.shield")
                        .foregroundStyle(model.syncNeedsAttention ? Color.orange : model.accent)
                        .help(model.syncHeadline + ". " + model.syncExplanation)
                }
                if model.demo { Text("· DEMO").foregroundStyle(model.accent) }
                if let notice = model.transientNotice {
                    Text(notice)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.background)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(model.accent, in: Capsule())
                        .transition(.opacity)
                }
                Spacer(minLength: 5)
                if model.audioActivity.isEngaged {
                    HStack(spacing: 4) {
                        Image(systemName: "record.circle.fill")
                        Text(model.audioActivity.phase == .stopping ? "STOPPING" : "AUDIO ON")
                    }.foregroundStyle(.orange).help(model.audioActivity.headline + ". " + model.audioActivity.detail)
                    if !model.overlayLocked {
                        Button("Stop") { model.stopAudioRecognition() }
                            .buttonStyle(.plain).foregroundStyle(.orange)
                            .disabled(model.audioActivity.phase == .stopping)
                            .accessibilityLabel("Stop system audio recognition")
                    }
                }
                if interactive && !model.overlayLocked && hovered {
                    HStack(spacing: 4) {
                        Button { model.nudgeOffset(-0.2) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).help("Delay lyrics 0.2 s (⌃⌥←)")
                        Button { model.nudgeOffset(0.2) } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.plain).help("Advance lyrics 0.2 s (⌃⌥→)")
                        Button {
                            let all = OverlayMode.allCases
                            if let idx = all.firstIndex(of: model.overlayMode) {
                                model.overlayMode = all[(idx + 1) % all.count]
                            }
                        } label: {
                            Image(systemName: model.overlayMode.symbol)
                        }.buttonStyle(.plain).help("Switch overlay style (\(model.overlayMode.rawValue))")
                    }
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.trailing, 4)
                    .transition(.opacity)
                }
                if interactive && !model.overlayLocked {
                    OverlayHandle(mode: .move)
                        .frame(width: 28, height: 20)
                        .overlay {
                            Image(systemName: "line.3.horizontal")
                                .opacity(hovered ? 0.85 : 0.35)
                                .allowsHitTesting(false)
                        }
                        .accessibilityLabel("Move overlay")
                }
                if (interactive || hovered) && !model.overlayLocked {
                    Button { model.toggleOverlay() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).padding(.leading, 4).help("Close Overlay (⌃⌥L)")
                        .opacity(interactive ? (hovered ? 0.85 : 0.25) : 0.5)
                    Button { model.overlayLocked = true; model.overlayController.updateLock() } label: {
                        Image(systemName: "lock.open")
                            .frame(width: OverlayLayout.lockSize.width, height: OverlayLayout.lockSize.height)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Lock Overlay (⌃⌥K)")
                        .opacity(interactive ? (hovered ? 0.85 : 0.25) : 0.5)
                } else if interactive && model.overlayLocked {
                    Color.clear.frame(width: OverlayLayout.lockSize.width, height: OverlayLayout.lockSize.height)
                        .accessibilityHidden(true)
                } else if model.overlayLocked || !interactive {
                    Image(systemName: model.overlayLocked ? "lock.fill" : "hand.draw").opacity(0.55)
                }
            }
            .frame(maxWidth: .infinity)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(isMinimal && !showChrome ? 0 : (showChrome ? 0.6 : 0.3)))
            .opacity(isMinimal && !showChrome && !model.overlayLocked ? 0 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showChrome)

            ZStack {
                if interactive && !model.overlayLocked {
                    OverlayHandle(mode: .move)
                        .accessibilityLabel("Drag to move overlay")
                }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ViewThatFits(in: .vertical) {
                        lyricRows(fontSize: model.fontSize, activeLineLimit: isCompact ? 1 : 2)
                            .fixedSize(horizontal: false, vertical: true)
                        lyricRows(fontSize: min(model.fontSize, 28), activeLineLimit: 1)
                            .fixedSize(horizontal: false, vertical: true)
                        lyricRows(fontSize: min(model.fontSize, 20), activeLineLimit: 1)
                    }
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, OverlayLayout.horizontalPadding)
        .padding(.vertical, isCompact || isMinimal ? 10 : OverlayLayout.verticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backgroundSurface)
        .overlay(alignment: .bottomTrailing) {
            if interactive && !model.overlayLocked {
                OverlayHandle(mode: .resize)
                    .frame(width: 24, height: 24)
                    .overlay {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(hovered ? 0.7 : 0))
                            .allowsHitTesting(false)
                    }
                    .padding(5)
                    .accessibilityLabel("Resize overlay")
            }
        }
        .padding(OverlayLayout.outerPadding)
        .onHover { isOver in hovered = model.overlayLocked ? false : isOver }
        .onChange(of: model.overlayLocked) { _, locked in if locked { hovered = false } }
    }
}

private struct OverlayHandle: NSViewRepresentable {
    enum Mode { case move, resize }
    let mode: Mode

    func makeNSView(context: Context) -> HandleView { HandleView(mode: mode) }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        private let mode: Mode
        private var start: (pointer: NSPoint, frame: NSRect)?

        init(mode: Mode) {
            self.mode = mode
            super.init(frame: .zero)
            toolTip = mode == .move ? "Drag to move the overlay" : "Drag to resize the overlay"
        }

        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: mode == .move ? .openHand : .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window, !window.ignoresMouseEvents else { return }
            if mode == .move {
                window.performDrag(with: event)
            } else {
                start = (NSEvent.mouseLocation, window.frame)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard mode == .resize, let start, let window, !window.ignoresMouseEvents else { return }
            let pointer = NSEvent.mouseLocation
            let width = min(window.maxSize.width, max(window.minSize.width, start.frame.width + pointer.x - start.pointer.x))
            let height = min(window.maxSize.height, max(window.minSize.height, start.frame.height + start.pointer.y - pointer.y))
            let frame = NSRect(x: start.frame.minX, y: start.frame.maxY - height, width: width, height: height)
            window.setFrame(frame, display: true)
        }

        override func mouseUp(with event: NSEvent) { start = nil }
    }
}
