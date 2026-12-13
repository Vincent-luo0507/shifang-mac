import AppKit

extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

enum Palette {
    static func adaptive(_ light: Int, _ dark: Int, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: alpha)
        }
    }
    static let ink = adaptive(0x192B2D, 0xF0F8F8)
    static let secondary = adaptive(0x596D70, 0xB1C3C5)
    static let soft = adaptive(0x425F61, 0xDEF8F8, alpha: 0.11)
    static let line = adaptive(0x2B5253, 0xB4D9DC, alpha: 0.14)
    static let ring = adaptive(0x448584, 0x89D9D5, alpha: 0.32)
    static let brand = adaptive(0x007974, 0x69E1D5)
    static let accent = adaptive(0x007974, 0x007F79)
    static let surface = adaptive(0xF6FBFA, 0x192526, alpha: 0.83)
    static let card = adaptive(0xFFFFFF, 0x2B3A3B, alpha: 0.81)
    static let highlight = adaptive(0x008479, 0x76E5D6, alpha: 0.13)
    static let warning = adaptive(0xBC4E23, 0xFFB478)
    static let error = adaptive(0xC13538, 0xFF908B)
}

func symbol(_ name: String, size: CGFloat = 14, weight: NSFont.Weight = .medium) -> NSImage? {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
}

func drawSymbol(_ name: String, at center: NSPoint, size: CGFloat, color: NSColor, weight: NSFont.Weight = .medium) {
    guard let image = symbol(name, size: size, weight: weight)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color])) else { return }
    let rect = NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height)
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func text(_ value: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left,
          truncation: NSLineBreakMode = .byTruncatingTail) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = truncation
    let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
    let height = ceil((value as NSString).size(withAttributes: attr).height)
    let line = NSRect(x: rect.minX, y: floor(rect.midY - height / 2), width: rect.width, height: height + 1)
    (value as NSString).draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attr)
}

func roundRect(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor, border: NSColor? = nil, width: CGFloat = 1) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    color.setFill()
    path.fill()
    if let border {
        border.setStroke()
        path.lineWidth = width
        path.stroke()
    }
}

final class ShelfButton: NSButton {
    enum Style { case plain, soft, prominent }
    let icon: String
    var caption: String { didSet { needsDisplay = true } }
    var style: Style
    var normalColor: NSColor = Palette.secondary { didSet { needsDisplay = true } }
    var pointSize: CGFloat
    var onClick: (() -> Void)?
    private var hovered = false
    private var tracker: NSTrackingArea?

    init(_ icon: String, title: String = "", tip: String, size: CGFloat = 13, style: Style = .plain) {
        self.icon = icon
        self.caption = title
        self.pointSize = size
        self.style = style
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        self.title = ""
        target = self
        action = #selector(didClick)
        toolTip = tip
        setAccessibilityLabel(tip)
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func didClick() { onClick?() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let t = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        tracker = t
        addTrackingArea(t)
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hovered = false }
    override func draw(_ dirtyRect: NSRect) {
        let hot = isEnabled && (hovered || isHighlighted)
        var color = hot ? Palette.brand : normalColor
        if style == .prominent {
            color = .white
            roundRect(bounds, 9, hot ? NSColor(hex: 0x00645F) : Palette.accent)
        } else if style == .soft {
            roundRect(bounds, 9, hot ? Palette.highlight : Palette.soft)
        } else if hot {
            roundRect(bounds.insetBy(dx: 1.5, dy: 1.5), 7, Palette.soft)
        }
        if !isEnabled { color = color.withAlphaComponent(0.38) }
        if caption.isEmpty {
            drawSymbol(icon, at: NSPoint(x: bounds.midX, y: bounds.midY), size: pointSize, color: color, weight: .semibold)
        } else {
            let font = NSFont.systemFont(ofSize: style == .plain ? 11.5 : 12, weight: .medium)
            let width = ceil((caption as NSString).size(withAttributes: [.font: font]).width)
            let iw: CGFloat = icon.isEmpty ? 0 : pointSize + 7
            let x = floor((bounds.width - width - iw) / 2)
            if !icon.isEmpty {
                drawSymbol(icon, at: NSPoint(x: x + pointSize / 2, y: bounds.midY), size: pointSize, color: color)
            }
            text(caption, in: NSRect(x: x + iw, y: 0, width: width + 2, height: bounds.height), font: font, color: color)
        }
    }
}

final class ActionItem: NSMenuItem {
    private let performBlock: () -> Void
    init(_ title: String, icon: String? = nil, key: String = "", flags: NSEvent.ModifierFlags = .command,
         enabled: Bool = true, checked: Bool = false, action: @escaping () -> Void) {
        performBlock = action
        super.init(title: title, action: nil, keyEquivalent: key)
        target = self
        self.action = #selector(performClick)
        keyEquivalentModifierMask = flags
        isEnabled = enabled
        state = checked ? .on : .off
        if let icon { image = symbol(icon, size: 13) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func performClick() { performBlock() }
}

extension NSMenu {
    func item(_ title: String, _ icon: String? = nil, key: String = "", flags: NSEvent.ModifierFlags = .command,
              enabled: Bool = true, checked: Bool = false, action: @escaping () -> Void) {
        addItem(ActionItem(title, icon: icon, key: key, flags: flags, enabled: enabled, checked: checked, action: action))
    }
    func branch(_ title: String, icon: String, _ fill: (NSMenu) -> Void) {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.image = symbol(icon, size: 13)
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        fill(menu)
        entry.submenu = menu
        addItem(entry)
    }
}
