import AppKit
import SwiftUI

/// Overlay for drawing and editing the ROI (region of interest) on the camera preview.
struct ROIOverlayView: NSViewRepresentable {
    let videoWidth: Int
    let videoHeight: Int
    @Binding var roi: CGRect

    func makeNSView(context: Context) -> ROIOverlayNSView {
        let view = ROIOverlayNSView()
        view.videoWidth = videoWidth
        view.videoHeight = videoHeight
        view.roi = roi
        view.onRoiChanged = { context.coordinator.roiChanged($0) }
        return view
    }

    func updateNSView(_ nsView: ROIOverlayNSView, context: Context) {
        nsView.videoWidth = videoWidth
        nsView.videoHeight = videoHeight
        if !nsView.isDragging {
            nsView.roi = roi
        }
        nsView.onRoiChanged = { context.coordinator.roiChanged($0) }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(roi: $roi)
    }

    class Coordinator {
        var roi: Binding<CGRect>
        init(roi: Binding<CGRect>) { self.roi = roi }
        func roiChanged(_ newRoi: CGRect) { roi.wrappedValue = newRoi }
    }
}

final class ROIOverlayNSView: NSView {
    var videoWidth: Int = 1280
    var videoHeight: Int = 720
    var roi: CGRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
    var onRoiChanged: ((CGRect) -> Void)?

    private var dragStart: NSPoint?
    private var dragStartRoi: CGRect?
    private var dragMode: DragMode = .none

    private enum DragMode {
        case none
        case move
        case resizeFromCorner(cornerX: CGFloat, cornerY: CGFloat)
    }

    var isDragging: Bool { dragStart != nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var contentRect: CGRect {
        guard videoWidth > 0, videoHeight > 0 else { return bounds }
        let videoAspect = CGFloat(videoWidth) / CGFloat(videoHeight)
        let viewAspect = bounds.width / bounds.height
        if videoAspect > viewAspect {
            let h = bounds.width / videoAspect
            return CGRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
        } else {
            let w = bounds.height * videoAspect
            return CGRect(x: (bounds.width - w) / 2, y: 0, width: w, height: bounds.height)
        }
    }

    private func normalizedToView(_ r: CGRect) -> CGRect {
        let c = contentRect
        let viewY = c.maxY - (r.minY + r.height) * c.height
        return CGRect(
            x: c.minX + r.minX * c.width,
            y: viewY,
            width: r.width * c.width,
            height: r.height * c.height
        )
    }

    private func viewToNormalized(_ r: CGRect) -> CGRect {
        let c = contentRect
        guard c.width > 0, c.height > 0 else { return roi }
        let normY = (c.maxY - r.maxY) / c.height
        return CGRect(
            x: (r.minX - c.minX) / c.width,
            y: normY,
            width: r.width / c.width,
            height: r.height / c.height
        ).clampedToNormalized()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = normalizedToView(roi)
        ctx.setStrokeColor(NSColor.systemGreen.cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(r)
        ctx.setFillColor(NSColor.systemGreen.withAlphaComponent(0.15).cgColor)
        ctx.fill(r)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let viewRect = normalizedToView(roi)
        let cornerSize: CGFloat = 12

        if viewRect.contains(p) {
            dragMode = .move
            dragStart = p
            dragStartRoi = roi
        } else if viewRect.insetBy(dx: -cornerSize, dy: -cornerSize).contains(p) {
            let cornerX: CGFloat = p.x < viewRect.midX ? 0 : 1
            let cornerY: CGFloat = p.y < viewRect.midY ? 0 : 1
            dragMode = .resizeFromCorner(cornerX: cornerX, cornerY: cornerY)
            dragStart = p
            dragStartRoi = roi
        } else {
            let newNorm = viewToNormalized(CGRect(x: p.x - 40, y: p.y - 40, width: 80, height: 80))
            roi = newNorm
            onRoiChanged?(roi)
            dragMode = .move
            dragStart = p
            dragStartRoi = roi
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let startRoi = dragStartRoi else { return }
        let p = convert(event.locationInWindow, from: nil)
        let delta = NSPoint(x: p.x - start.x, y: p.y - start.y)
        let c = contentRect
        let dx = c.width > 0 ? delta.x / c.width : 0
        let dy = c.height > 0 ? delta.y / c.height : 0

        switch dragMode {
        case .move:
            var r = startRoi
            r.origin.x += dx
            r.origin.y -= dy
            roi = r.clampedToNormalized()
            onRoiChanged?(roi)
        case .resizeFromCorner(let cornerX, let cornerY):
            var r = startRoi
            if cornerX < 0.5 {
                r.origin.x += dx
                r.size.width -= dx
            } else {
                r.size.width += dx
            }
            if cornerY < 0.5 {
                r.size.height -= dy
            } else {
                r.origin.y -= dy
                r.size.height += dy
            }
            r.size.width = max(0.05, r.size.width)
            r.size.height = max(0.05, r.size.height)
            if cornerX < 0.5, r.size.width < 0.05 { r.origin.x = startRoi.maxX - 0.05 }
            if cornerY < 0.5, r.size.height < 0.05 { r.origin.y = startRoi.maxY - 0.05 }
            if cornerY >= 0.5, r.size.height < 0.05 { r.origin.y = startRoi.minY }
            roi = r.clampedToNormalized()
            onRoiChanged?(roi)
        case .none:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        dragStartRoi = nil
        dragMode = .none
    }
}

private extension CGRect {
    func clampedToNormalized() -> CGRect {
        var r = self
        r.origin.x = max(0, min(1 - r.width, r.origin.x))
        r.origin.y = max(0, min(1 - r.height, r.origin.y))
        r.size.width = max(0.05, min(1 - r.origin.x, r.size.width))
        r.size.height = max(0.05, min(1 - r.origin.y, r.size.height))
        return r
    }
}
