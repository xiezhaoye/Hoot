import AppKit
import ShotPadCore

struct TextBoxLayout {
    let size: CGSize
    let wrapWidth: CGFloat?

    init(text: String, fontName: String?, fontSize: CGFloat, fixedWidth: CGFloat?, minimumWidth: CGFloat,
         tail: CGFloat, padding: CGFloat) {
        let natural = Renderer.textSize(text, fontSize: fontSize, fontName: fontName).width + tail
        let width = fixedWidth ?? max(minimumWidth, natural)
        wrapWidth = fixedWidth.flatMap { natural > $0 ? $0 : nil }
        let height = Renderer.textSize(text, fontSize: fontSize, width: wrapWidth, fontName: fontName).height
        size = CGSize(width: width + 2 * padding, height: max(fontSize * 1.25, height) + 2 * padding)
    }

    static func field(text: String, color: NSColor, delegate: NSTextViewDelegate) -> NSTextView {
        let field = NSTextView(frame: .zero)
        field.isRichText = false
        field.importsGraphics = false
        field.allowsUndo = true
        field.drawsBackground = true
        field.backgroundColor = NSColor.white.withAlphaComponent(0.85)
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = false
        field.textContainer?.containerSize = NSSize(width: 10_000_000, height: 10_000_000)
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = false
        field.string = text
        field.delegate = delegate
        field.textColor = color
        return field
    }
}

struct TextBoxResize {
    let anchor: CGPoint
    let handle: Handle
    let fontSize: CGFloat
    let fixedWidth: CGFloat?
    let changesFont: Bool

    init(handle: Handle, original: CGRect, font: CGFloat, width: CGFloat?, point: CGPoint,
         minimumWidth: CGFloat, padding: CGFloat) {
        self.handle = handle
        anchor = CGPoint(x: handle.movesLeft ? original.maxX : original.minX,
                         y: handle.movesTop ? original.maxY : original.minY)
        changesFont = handle != .left && handle != .right
        if changesFont {
            let dx = (point.x - anchor.x) * (handle.movesLeft ? -1 : 1)
            let dy = (point.y - anchor.y) * (handle.movesTop ? -1 : 1)
            let ratio = max(0.1, (dx * original.width + dy * original.height) /
                            max(1, original.width * original.width + original.height * original.height))
            let size = max(8, min(1000, font * ratio))
            fontSize = size
            fixedWidth = width.map { $0 * size / font }
        } else {
            fontSize = font
            let outer = handle == .left ? original.maxX - point.x : point.x - original.minX
            fixedWidth = max(minimumWidth, outer - 2 * padding)
        }
    }

    func origin(for size: CGSize) -> CGPoint {
        CGPoint(x: handle.movesLeft ? anchor.x - size.width : anchor.x,
                y: handle.movesTop ? anchor.y - size.height : anchor.y)
    }
}

extension Annotation {
    mutating func updateText(_ text: String, rect: CGRect, fontSize: CGFloat, wrap: CGFloat?,
                             fixedWidth: CGFloat?, minimumWidth: CGFloat, padding: CGFloat) {
        let inner = rect.insetBy(dx: padding, dy: padding)
        kind = .text(text, origin: inner.origin, fontSize: fontSize)
        boxWidth = wrap
        textFixedWidth = fixedWidth
        textAreaWidth = max(minimumWidth, inner.width)
    }
}
