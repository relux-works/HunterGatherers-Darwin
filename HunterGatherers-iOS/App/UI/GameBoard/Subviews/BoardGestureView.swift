import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The native camera gesture recognizer forwards drags that started on the staged tile.
/// Canceled drags never reach the board's explicit placement command.
enum CampPreviewDragEvent {
    case moved(CGPoint)
    case ended(CGPoint)
    case cancelled
}

// MARK: - Shared anchor-preserving zoom math (platform-neutral)

/// Pure zoom math shared by the iOS and macOS gesture backends so both platforms keep the point
/// under the cursor / fingers anchored while the zoom level changes. Operates purely on
/// CoreGraphics values, so it carries no UIKit/AppKit dependency and is unit-testable.
enum BoardGestureMath {
    /// Returns the clamped zoom and the offset adjustment that keeps `anchor` (a location in the
    /// gesture view) stationary as the zoom moves from `currentZoom` to `proposedZoom`.
    static func anchoredZoom(
        currentZoom: CGFloat,
        currentOffset: CGSize,
        anchor: CGPoint,
        viewCenter: CGPoint,
        proposedZoom: CGFloat,
        minZoom: CGFloat,
        maxZoom: CGFloat
    ) -> (zoom: CGFloat, offset: CGSize) {
        let newZoom = max(minZoom, min(maxZoom, proposedZoom))
        guard currentZoom > 0 else { return (newZoom, currentOffset) }

        let effectiveScale = newZoom / currentZoom

        // Board origin (center of board content) relative to the view: origin = viewCenter + offset.
        let currentOrigin = CGPoint(
            x: viewCenter.x + currentOffset.width,
            y: viewCenter.y + currentOffset.height
        )
        // Vector from board origin to the anchor, scaled by the effective zoom step.
        let vector = CGPoint(x: anchor.x - currentOrigin.x, y: anchor.y - currentOrigin.y)
        let newVector = CGPoint(x: vector.x * effectiveScale, y: vector.y * effectiveScale)
        // Shift required to keep the anchor stationary.
        let shift = CGSize(width: newVector.x - vector.x, height: newVector.y - vector.y)

        return (newZoom, CGSize(
            width: currentOffset.width - shift.width,
            height: currentOffset.height - shift.height
        ))
    }
}

#if canImport(UIKit)
struct BoardGestureView: UIViewRepresentable {
    @Binding var zoom: CGFloat
    @Binding var offset: CGSize
    @Binding var doubleTapDragZoomDirection: UI.GameBoard.DoubleTapDragZoomDirection
    var onTap: (CGPoint) -> Void = { _ in }
    var beginPreviewDrag: (CGPoint) -> Bool = { _ in false }
    var previewDrag: (CampPreviewDragEvent) -> Void = { _ in }

    // Zoom limits matching the original GameBoardView logic
    private let minZoom: CGFloat = 0.25
    private let maxZoom: CGFloat = 4.0
    private let doubleTapDragZoomPointsPerDoubling: CGFloat = 200

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch))
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan))
        pan.delegate = context.coordinator
        // Default max touches for pan is usually fine, but we want to allow 2-finger pan alongside pinch?
        // Standard behavior allows 1 or 2 finger pan.
        pan.maximumNumberOfTouches = 2
        view.addGestureRecognizer(pan)

        let doubleTapDragZoom = DoubleTapDragZoomGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTapDragZoom)
        )
        doubleTapDragZoom.delegate = context.coordinator
        view.addGestureRecognizer(doubleTapDragZoom)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: doubleTapDragZoom)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: BoardGestureView
        private var zoomDragState: ZoomDragState?
        private var movingPreview = false

        init(_ parent: BoardGestureView) {
            self.parent = parent
        }

        @objc func handleTap(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended, let view = tap.view else { return }
            parent.onTap(tap.location(in: view))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UIPanGestureRecognizer, zoomDragState != nil {
                return false
            }

            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .began && movingPreview {
                movingPreview = false
                parent.previewDrag(.cancelled)
            }
            guard let view = gesture.view else { return }

            switch gesture.state {
            case .began:
                zoomDragState = nil
            case .changed, .ended:
                let scale = gesture.scale
                let currentZoom = parent.zoom
                var newZoom = currentZoom * scale

                // Clamp zoom
                newZoom = max(parent.minZoom, min(parent.maxZoom, newZoom))

                // If we hit the limit, we might want to stop panning to avoid drift,
                // or just clamp the effective scale applied to the offset.
                // Calculating effective scale used for this step:
                let effectiveScale = newZoom / currentZoom

                let location = gesture.location(in: view)
                let viewCenter = CGPoint(x: view.bounds.midX, y: view.bounds.midY)

                // Current board origin (center of board content) relative to view center
                // origin = viewCenter + offset
                let currentOffset = parent.offset
                let currentOrigin = CGPoint(
                    x: viewCenter.x + currentOffset.width,
                    y: viewCenter.y + currentOffset.height
                )

                // Vector from board origin to pinch location
                let vector = CGPoint(
                    x: location.x - currentOrigin.x,
                    y: location.y - currentOrigin.y
                )

                // New vector after scaling
                let newVector = CGPoint(
                    x: vector.x * effectiveScale,
                    y: vector.y * effectiveScale
                )

                // The shift needed to keep the point under finger stationary
                // shift = newVector - vector
                let shift = CGSize(
                    width: newVector.x - vector.x,
                    height: newVector.y - vector.y
                )

                // Update state
                parent.zoom = newZoom
                parent.offset = CGSize(
                    width: currentOffset.width - shift.width,
                    height: currentOffset.height - shift.height
                )

                gesture.scale = 1.0

            default:
                break
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let point = gesture.location(in: view)
            let delta = gesture.translation(in: view)
            switch gesture.state {
            case .began:
                let start = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
                movingPreview = gesture.numberOfTouches == 1 && parent.beginPreviewDrag(start)
                if movingPreview { parent.previewDrag(.moved(point)) }
            case .changed, .ended:
                if movingPreview && gesture.numberOfTouches > 1 {
                    parent.previewDrag(.cancelled)
                    movingPreview = false
                    gesture.setTranslation(.zero, in: view)
                    return
                }
                if movingPreview {
                    parent.previewDrag(gesture.state == .ended ? .ended(point) : .moved(point))
                    if gesture.state == .ended { movingPreview = false }
                } else if zoomDragState == nil {
                    parent.offset = CGSize(width: parent.offset.width + delta.x, height: parent.offset.height + delta.y)
                }
                gesture.setTranslation(.zero, in: view)
            case .cancelled, .failed:
                if movingPreview { parent.previewDrag(.cancelled) }
                movingPreview = false
            default: break
            }
        }

        @objc func handleDoubleTapDragZoom(_ gesture: DoubleTapDragZoomGestureRecognizer) {
            guard let view = gesture.view else { return }

            switch gesture.state {
            case .began:
                zoomDragState = ZoomDragState(
                    startZoom: parent.zoom,
                    startOffset: parent.offset,
                    startLocation: gesture.currentLocation
                )

            case .changed:
                guard let zoomDragState else { return }

                let location = gesture.currentLocation
                let deltaY = location.y - zoomDragState.startLocation.y

                // Match the user's preferred direction mapping (Apple Maps vs Google Maps).
                let scale = GameBoardDoubleTapDragZoomLogic.zoomScale(
                    deltaY: deltaY,
                    direction: parent.doubleTapDragZoomDirection,
                    pointsPerDoubling: parent.doubleTapDragZoomPointsPerDoubling
                )

                var newZoom = zoomDragState.startZoom * scale
                newZoom = max(parent.minZoom, min(parent.maxZoom, newZoom))

                let effectiveScale = newZoom / zoomDragState.startZoom
                let viewCenter = CGPoint(x: view.bounds.midX, y: view.bounds.midY)

                // Keep the original double-tap location anchored as zoom changes.
                let startOrigin = CGPoint(
                    x: viewCenter.x + zoomDragState.startOffset.width,
                    y: viewCenter.y + zoomDragState.startOffset.height
                )
                let startVector = CGPoint(
                    x: zoomDragState.startLocation.x - startOrigin.x,
                    y: zoomDragState.startLocation.y - startOrigin.y
                )
                let newVector = CGPoint(
                    x: startVector.x * effectiveScale,
                    y: startVector.y * effectiveScale
                )
                let newOrigin = CGPoint(
                    x: zoomDragState.startLocation.x - newVector.x,
                    y: zoomDragState.startLocation.y - newVector.y
                )

                parent.zoom = newZoom
                parent.offset = CGSize(
                    width: newOrigin.x - viewCenter.x,
                    height: newOrigin.y - viewCenter.y
                )

            case .ended, .cancelled, .failed:
                zoomDragState = nil

            default:
                break
            }
        }

        private struct ZoomDragState {
            let startZoom: CGFloat
            let startOffset: CGSize
            let startLocation: CGPoint
        }
    }

    /// Recognizes a "double-tap, hold, then drag" gesture (like Maps zoom).
    ///
    /// `UILongPressGestureRecognizer(numberOfTapsRequired: 2, minimumPressDuration: 0)` looks like it should work,
    /// but in practice it's easy to miss `.changed` updates (often only `.began/.ended` fire). This custom recognizer
    /// begins on the second tap's touch-down and stays active while the finger drags.
    final class DoubleTapDragZoomGestureRecognizer: UIGestureRecognizer {
        private enum Phase {
            case idle
            case trackingFirstTap(startTime: TimeInterval, startLocation: CGPoint)
            case awaitingSecondTap(firstTapEndTime: TimeInterval, firstTapLocation: CGPoint)
            case zooming
        }

        var currentLocation: CGPoint = .zero

        private var phase: Phase = .idle

        // Tuned for "feel" rather than strict tap semantics.
        private let maxTapDuration: TimeInterval = 0.30
        private let maxInterTapInterval: TimeInterval = 0.40
        private let maxTapMovement: CGFloat = 24
        private let maxDistanceBetweenTaps: CGFloat = 44

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touches.count == 1, let touch = touches.first, let view else {
                state = .failed
                return
            }

            guard (event.allTouches?.count ?? 0) == 1 else {
                // Multi-touch should be handled by pinch.
                state = .failed
                return
            }

            let location = touch.location(in: view)
            currentLocation = location
            let timestamp = touch.timestamp

            switch phase {
            case .idle:
                phase = .trackingFirstTap(startTime: timestamp, startLocation: location)

            case let .awaitingSecondTap(firstTapEndTime, firstTapLocation):
                let dt = timestamp - firstTapEndTime
                let distance = hypot(location.x - firstTapLocation.x, location.y - firstTapLocation.y)

                if dt <= maxInterTapInterval, distance <= maxDistanceBetweenTaps {
                    phase = .zooming
                    state = .began
                } else {
                    // Treat as a new first tap attempt.
                    phase = .trackingFirstTap(startTime: timestamp, startLocation: location)
                }

            case .trackingFirstTap:
                // A second finger down / re-entrant touches begin shouldn't happen for a 1-touch gesture.
                state = .failed

            case .zooming:
                state = .failed
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touches.count == 1, let touch = touches.first, let view else {
                state = .failed
                return
            }

            guard (event.allTouches?.count ?? 0) == 1 else {
                state = .failed
                return
            }

            let location = touch.location(in: view)
            currentLocation = location

            switch phase {
            case let .trackingFirstTap(_, startLocation):
                let movement = hypot(location.x - startLocation.x, location.y - startLocation.y)
                if movement > maxTapMovement {
                    state = .failed
                }

            case .zooming:
                if state == .began {
                    state = .changed
                } else if state == .changed {
                    // keep sending updates
                    state = .changed
                }

            case .idle, .awaitingSecondTap:
                break
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard touches.count == 1, let touch = touches.first, let view else {
                state = .failed
                return
            }

            let location = touch.location(in: view)
            currentLocation = location
            let timestamp = touch.timestamp

            switch phase {
            case let .trackingFirstTap(startTime, startLocation):
                let duration = timestamp - startTime
                let movement = hypot(location.x - startLocation.x, location.y - startLocation.y)

                if duration <= maxTapDuration, movement <= maxTapMovement {
                    phase = .awaitingSecondTap(firstTapEndTime: timestamp, firstTapLocation: location)
                    // Release the dependent single-tap recognizer even when a second touch never arrives.
                    DispatchQueue.main.asyncAfter(deadline: .now() + maxInterTapInterval) { [weak self] in
                        guard let self, case let .awaitingSecondTap(start, _) = self.phase, start == timestamp else { return }
                        self.state = .failed
                    }
                } else {
                    state = .failed
                }

            case .zooming:
                if state == .began || state == .changed {
                    state = .ended
                } else {
                    state = .failed
                }

            case .awaitingSecondTap, .idle:
                state = .failed
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            if state == .began || state == .changed {
                state = .cancelled
            } else {
                state = .failed
            }
        }

        override func reset() {
            phase = .idle
            currentLocation = .zero
        }
    }
}
#elseif canImport(AppKit)
struct BoardGestureView: NSViewRepresentable {
    @Binding var zoom: CGFloat
    @Binding var offset: CGSize
    // Kept for API parity with the iOS backend. The Maps-style double-tap-drag-zoom has no macOS
    // analog (trackpad magnify + scroll-to-zoom cover the same need), so the direction is unused.
    @Binding var doubleTapDragZoomDirection: UI.GameBoard.DoubleTapDragZoomDirection
    var onTap: (CGPoint) -> Void = { _ in }
    var beginPreviewDrag: (CGPoint) -> Bool = { _ in false }
    var previewDrag: (CampPreviewDragEvent) -> Void = { _ in }

    fileprivate let minZoom: CGFloat = 0.25
    fileprivate let maxZoom: CGFloat = 4.0
    // How much a scroll-with-modifier tick changes the zoom.
    private let scrollZoomSensitivity: CGFloat = 0.01

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = BoardEventView()
        view.coordinator = context.coordinator
        view.scrollZoomSensitivity = scrollZoomSensitivity
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Refresh the captured bindings on each SwiftUI update.
        context.coordinator.parent = self
        (nsView as? BoardEventView)?.coordinator = context.coordinator
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: BoardGestureView

        init(_ parent: BoardGestureView) {
            self.parent = parent
        }

        var currentZoom: CGFloat { parent.zoom }

        func applyZoom(proposedZoom: CGFloat, anchor: CGPoint, viewCenter: CGPoint) {
            let result = BoardGestureMath.anchoredZoom(
                currentZoom: parent.zoom,
                currentOffset: parent.offset,
                anchor: anchor,
                viewCenter: viewCenter,
                proposedZoom: proposedZoom,
                minZoom: parent.minZoom,
                maxZoom: parent.maxZoom
            )
            parent.zoom = result.zoom
            parent.offset = result.offset
        }

        func applyPan(dx: CGFloat, dy: CGFloat) {
            parent.offset = CGSize(
                width: parent.offset.width + dx,
                height: parent.offset.height + dy
            )
        }
    }

    /// AppKit event view. Uses a flipped coordinate system (top-left origin, y-down) so the shared
    /// zoom/pan math — authored for the UIKit/`Canvas` convention — works unchanged.
    final class BoardEventView: NSView {
        weak var coordinator: Coordinator?
        var scrollZoomSensitivity: CGFloat = 0.01
        private var lastDragLocation: CGPoint?
        private var pressLocation: CGPoint?
        private var didPan = false
        private var movingPreview = false

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private var viewCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
        private func location(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        // Pinch-to-zoom (trackpad), anchored under the cursor.
        override func magnify(with event: NSEvent) {
            guard let coordinator else { return super.magnify(with: event) }
            let proposed = coordinator.currentZoom * (1 + event.magnification)
            coordinator.applyZoom(proposedZoom: proposed, anchor: location(of: event), viewCenter: viewCenter)
        }

        // Two-finger trackpad scroll / mouse wheel: pan, or zoom while a modifier is held.
        override func scrollWheel(with event: NSEvent) {
            guard let coordinator else { return super.scrollWheel(with: event) }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                let factor = 1 + (dy * scrollZoomSensitivity)
                coordinator.applyZoom(
                    proposedZoom: coordinator.currentZoom * factor,
                    anchor: location(of: event),
                    viewCenter: viewCenter
                )
            } else {
                coordinator.applyPan(dx: dx, dy: dy)
            }
        }

        // Click-drag pan on empty board area. Interactive overlays sit above this layer in the
        // ZStack, so they receive their clicks first; only empty-board clicks reach here.
        override func mouseDown(with event: NSEvent) {
            lastDragLocation = location(of: event)
            pressLocation = lastDragLocation
            didPan = false
            movingPreview = lastDragLocation.map { coordinator?.parent.beginPreviewDrag($0) == true } ?? false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let coordinator, let last = lastDragLocation else { return }
            let point = location(of: event)
            if let pressLocation, hypot(point.x - pressLocation.x, point.y - pressLocation.y) > 4 { didPan = true }
            guard didPan else { return }
            if movingPreview { coordinator.parent.previewDrag(.moved(point)) }
            else { coordinator.applyPan(dx: point.x - last.x, dy: point.y - last.y) }
            lastDragLocation = point
        }

        private func finishPointerGesture() {
            lastDragLocation = nil
            pressLocation = nil
            movingPreview = false
        }

        override func cancelOperation(_ sender: Any?) {
            if movingPreview { coordinator?.parent.previewDrag(.cancelled) }
            finishPointerGesture()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil && movingPreview {
                coordinator?.parent.previewDrag(.cancelled)
                finishPointerGesture()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func mouseUp(with event: NSEvent) {
            let point = location(of: event)
            if movingPreview && didPan {
                coordinator?.parent.previewDrag(.ended(point))
            } else {
                if movingPreview { coordinator?.parent.previewDrag(.cancelled) }
                if !didPan, let pressLocation, hypot(point.x - pressLocation.x, point.y - pressLocation.y) <= 4 {
                    coordinator?.parent.onTap(point)
                }
            }
            finishPointerGesture()
        }
    }
}
#endif
