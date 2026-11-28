import CoreGraphics
import ShotPadCore

/// A gesture edits the original object in image pixels and records one undo step.
struct AnnotationDrag {
    let handle: AnnotationHandle?
    let original: Annotation
    let grab: CGPoint
    private(set) var moved = false

    init(handle: AnnotationHandle?, original: Annotation, grab: CGPoint) {
        self.handle = handle
        self.original = original
        self.grab = grab
    }

    mutating func update(in document: EditorDocument, to point: CGPoint, pixelsPerPoint: CGFloat,
                         handlePoint: CGPoint? = nil) -> Annotation? {
        let dx = point.x - grab.x, dy = point.y - grab.y
        guard moved || hypot(dx, dy) >= 3 * pixelsPerPoint else { return nil }
        var updated = original
        if let handle {
            updated = original.dragged(handle, to: handlePoint ?? point)
        } else {
            updated.move(by: CGSize(width: dx.rounded(), height: dy.rounded()))
        }
        document.replaceAnnotation(updated, record: !moved)
        moved = true
        return updated
    }
}

enum PatchDrag {
    case move(grab: CGPoint, origin: CGRect)
    case resize(Handle, CGRect)

    func apply(to document: EditorDocument, at point: CGPoint, within limits: CGRect? = nil, record: Bool) {
        let rect: CGRect
        switch self {
        case .move(let grab, let origin):
            let moved = origin.offsetBy(dx: (point.x - grab.x).rounded(), dy: (point.y - grab.y).rounded())
            rect = limits.map { Self.contained(moved, in: $0) } ?? moved
        case .resize(let handle, let original):
            let target = CGPoint(x: point.x.rounded(), y: point.y.rounded())
            let resized = Patch.resized(original, handle: handle, to: target)
            rect = limits.map { resized.intersection($0) } ?? resized
        }
        document.setPatchRect(rect, record: record)
    }

    static func contained(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        var result = rect
        result.origin.x = min(max(bounds.minX, rect.minX), max(bounds.minX, bounds.maxX - rect.width))
        result.origin.y = min(max(bounds.minY, rect.minY), max(bounds.minY, bounds.maxY - rect.height))
        return result
    }
}

enum SelectionImage {
    case region(CGRect)
    case patch

    func copy(from document: EditorDocument, extendingBoard: Bool = false) -> CGImage? {
        switch self {
        case .region(let rect): return extendingBoard ? document.image(in: rect) : document.copyRegion(rect)
        case .patch: return document.patch?.rasterized()
        }
    }

    func cut(from document: EditorDocument) -> CGImage? {
        guard let image = copy(from: document) else { return nil }
        switch self {
        case .region(let rect): document.erase(rect)
        case .patch: document.deletePatch()
        }
        return image
    }
}
