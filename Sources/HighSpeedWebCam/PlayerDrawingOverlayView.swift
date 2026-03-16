import AppKit
import SwiftUI

/// A single drawn shape on the player overlay (view coordinates).
enum DrawableShape: Equatable {
    case line(start: CGPoint, end: CGPoint)
    case circle(center: CGPoint, radius: CGFloat)
}

enum DrawingTool {
    case line
    case circle
}

/// Overlay for drawing lines and circles on top of the video player.
struct PlayerDrawingOverlayView: NSViewRepresentable {
    @Binding var shapes: [DrawableShape]
    var tool: DrawingTool

    func makeNSView(context: Context) -> PlayerDrawingNSView {
        let view = PlayerDrawingNSView()
        view.tool = tool
        view.onShapeAdded = { context.coordinator.addShape($0) }
        return view
    }

    func updateNSView(_ nsView: PlayerDrawingNSView, context: Context) {
        nsView.shapes = shapes
        nsView.tool = tool
        nsView.onShapeAdded = { context.coordinator.addShape($0) }
        nsView.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(shapes: $shapes)
    }

    class Coordinator {
        var shapes: Binding<[DrawableShape]>
        init(shapes: Binding<[DrawableShape]>) { self.shapes = shapes }
        func addShape(_ shape: DrawableShape) {
            shapes.wrappedValue = shapes.wrappedValue + [shape]
        }
    }
}

final class PlayerDrawingNSView: NSView {
    var shapes: [DrawableShape] = []
    var tool: DrawingTool = .line
    var onShapeAdded: ((DrawableShape) -> Void)?

    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.systemGreen.setStroke()
        ctx.setLineWidth(2)

        for shape in shapes {
            switch shape {
            case .line(let start, let end):
                ctx.move(to: CGPoint(x: start.x, y: start.y))
                ctx.addLine(to: CGPoint(x: end.x, y: end.y))
                ctx.strokePath()
            case .circle(let center, let radius):
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                ctx.strokeEllipse(in: rect)
            }
        }

        if let start = dragStart, let current = dragCurrent {
            switch tool {
            case .line:
                ctx.move(to: CGPoint(x: start.x, y: start.y))
                ctx.addLine(to: CGPoint(x: current.x, y: current.y))
                ctx.strokePath()
            case .circle:
                let radius = hypot(current.x - start.x, current.y - start.y)
                let rect = CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
                ctx.strokeEllipse(in: rect)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        dragStart = p
        dragCurrent = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragStart != nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        dragCurrent = p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart, let current = dragCurrent else {
            dragStart = nil
            dragCurrent = nil
            return
        }
        let minDistance: CGFloat = 4
        let dist = hypot(current.x - start.x, current.y - start.y)
        if dist >= minDistance {
            switch tool {
            case .line:
                onShapeAdded?(.line(start: start, end: current))
            case .circle:
                onShapeAdded?(.circle(center: start, radius: dist))
            }
        }
        dragStart = nil
        dragCurrent = nil
        needsDisplay = true
    }
}
