import Foundation

enum CampWindowGeometry {
    static func contentSize(_ requested: CGSize, in available: CGSize) -> CGSize {
        CGSize(width: min(requested.width, available.width), height: min(requested.height, available.height))
    }

    /// AppKit supplies display coordinates in global points, including negative origins.
    /// Leave accessible frames alone, including intentional spans over adjoining displays.
    static func correction(for frame: CGRect, displays: [CGRect], preferred: CGRect?) -> CGRect? {
        let screens = displays.filter { !$0.isEmpty && !$0.isInfinite }
        guard !screens.isEmpty, !frame.isEmpty, !frame.isInfinite else { return nil }
        var hidden = [frame]
        for screen in screens {
            hidden = hidden.flatMap { area -> [CGRect] in
                let cut = area.intersection(screen)
                guard !cut.isNull, !cut.isEmpty else { return [area] }
                return [
                    CGRect(x: area.minX, y: area.minY, width: area.width, height: cut.minY - area.minY),
                    CGRect(x: area.minX, y: cut.maxY, width: area.width, height: area.maxY - cut.maxY),
                    CGRect(x: area.minX, y: cut.minY, width: cut.minX - area.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: area.maxX - cut.maxX, height: cut.height),
                ].filter { !$0.isEmpty }
            }
            if hidden.isEmpty { return nil }
        }
        var target = preferred.flatMap { screens.contains($0) ? $0 : nil } ?? screens[0]
        func overlap(_ screen: CGRect) -> CGFloat {
            let part = screen.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        for screen in screens where overlap(screen) > overlap(target) { target = screen }
        let size = contentSize(frame.size, in: target.size)
        // Keep the titlebar at its old top edge where possible.
        let left = min(max(frame.minX, target.minX), target.maxX - size.width)
        let top = min(max(frame.maxY, target.minY + size.height), target.maxY)
        return CGRect(x: left, y: top - size.height, width: size.width, height: size.height)
    }
}

#if os(macOS)
import AppKit
import SwiftUI

@MainActor
enum CampWindowFit {
    private static let mainStyle: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
    static var defaultSize: CGSize {
        let wanted = CGSize(width: 1180, height: 790)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return wanted }
        return CampWindowGeometry.contentSize(wanted, in: NSWindow.contentRect(forFrameRect: screen.visibleFrame, styleMask: mainStyle).size)
    }
}

/// Fit once on presentation/restoration and when the system's usable displays change.
/// Ordinary window moves and live resizes are intentionally owned by AppKit and the user.
struct CampWindowFitView: NSViewRepresentable {
    @Binding var minimum: CGSize
    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.minimum = $minimum
        return view
    }
    func updateNSView(_ view: Observer, context: Context) {
        view.minimum = $minimum
    }
    static func dismantleNSView(_ view: Observer, coordinator: ()) { view.detach() }

    final class Observer: NSView {
        var minimum: Binding<CGSize>?
        private weak var observed: NSWindow?
        private var pending = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window !== observed else { return }
            detach()
            guard let window else { return }
            observed = window
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(displayChanged), name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            center.addObserver(self, selector: #selector(windowScreenChanged), name: NSWindow.didChangeScreenNotification, object: window)
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didExitFullScreenNotification, NSWindow.didEndLiveResizeNotification] {
                center.addObserver(self, selector: #selector(wake), name: name, object: window)
            }
            pending = true
            schedule()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            NSObject.cancelPreviousPerformRequests(withTarget: self)
            observed = nil
        }

        @objc private func displayChanged(_ note: Notification) { pending = true; schedule() }
        @objc private func windowScreenChanged(_ note: Notification) {
            if NSEvent.pressedMouseButtons == 0 { displayChanged(note) }
        }
        @objc private func wake(_ note: Notification) { if pending { schedule() } }
        private func schedule() {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(repair), object: nil)
            perform(#selector(repair), with: nil, afterDelay: 0)
        }
        @objc private func repair() {
            guard pending, let window = observed, window.isVisible, !window.isMiniaturized,
                  !inLiveResize, !window.styleMask.contains(.fullScreen),
                  let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
            let allowed = window.contentRect(forFrameRect: screen.visibleFrame).size
            let minContent = CampWindowGeometry.contentSize(CGSize(width: 720, height: 480), in: allowed)
            if let minimum, minimum.wrappedValue != minContent {
                minimum.wrappedValue = minContent
                schedule()
                return
            }
            pending = false
            if let frame = CampWindowGeometry.correction(for: window.frame, displays: NSScreen.screens.map(\.visibleFrame), preferred: screen.visibleFrame) {
                window.setFrame(frame, display: true, animate: false)
            }
        }
    }
}
#endif
