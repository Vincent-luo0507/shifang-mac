import AppKit

/// 逐项定位匹配内容，保留原列表和分组顺序。
final class ShelfSearch: NSView, NSSearchFieldDelegate {
    weak var owner: ShelfController?
    let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let next = ShelfButton("chevron.down", tip: "下一项（回车）", size: 11)
    private let previous = ShelfButton("chevron.up", tip: "上一项（⇧ 回车）", size: 11)
    private let close = ShelfButton("xmark", tip: "收起查找（Esc）", size: 11)
    private(set) var ids: [UUID] = []
    private var cursor = -1
    private var pending: Task<Void, Never>?
    private var generation = 0
    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero)
        isHidden = true
        field.placeholderString = "查找名称或内容"
        field.font = .systemFont(ofSize: 12)
        field.sendsSearchStringImmediately = true
        field.focusRingType = .none
        field.delegate = self
        field.setAccessibilityLabel("在暂存架中查找")
        count.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        count.textColor = Palette.secondary
        count.alignment = .center
        [field, count, previous, next, close].forEach { addSubview($0) }
        next.onClick = { [weak self] in self?.move(1) }
        previous.onClick = { [weak self] in self?.move(-1) }
        close.onClick = { [weak self] in self?.end() }
        previous.isEnabled = false
        next.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        field.frame = NSRect(x: 12, y: 9, width: bounds.width - 148, height: 27)
        count.frame = NSRect(x: bounds.width - 134, y: 15, width: 53, height: 17)
        previous.frame = NSRect(x: bounds.width - 83, y: 10, width: 24, height: 24)
        next.frame = NSRect(x: bounds.width - 59, y: 10, width: 24, height: 24)
        close.frame = NSRect(x: bounds.width - 35, y: 10, width: 24, height: 24)
    }
    func start() {
        guard let owner, !owner.store.groups.isEmpty else { return }
        if owner.tucked || !owner.panel.isVisible { owner.show() }
        isHidden = false
        owner.canvas.updateHeader()
        window?.makeKey()
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }
    func end() {
        pending?.cancel()
        generation += 1
        ids = []
        cursor = -1
        count.stringValue = ""
        field.stringValue = ""
        isHidden = true
        owner?.canvas.updateHeader()
        if let owner, window?.isKeyWindow == true { window?.makeFirstResponder(owner.canvas) }
    }
    func controlTextDidChange(_ obj: Notification) { search() }
    func search() {
        guard !isHidden, let owner else { return }
        generation += 1
        let token = generation
        pending?.cancel()
        let q = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = owner.store.groups
        ids = []
        cursor = -1
        count.stringValue = q.isEmpty ? "" : "…"
        previous.isEnabled = false
        next.isEnabled = false
        guard !q.isEmpty else { return }
        pending = Task.detached(priority: .userInitiated) { [weak self] in
            do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
            var matches: [UUID] = []
            for group in groups {
                if Task.isCancelled { return }
                if group.items.contains(where: { item in
                    if let content = item.content { return content.localizedStandardContains(q) }
                    return item.url.lastPathComponent.localizedStandardContains(q)
                }) { matches.append(group.id) }
            }
            guard !Task.isCancelled else { return }
            await self?.applyMatches(matches, generation: token)
        }
    }

    private func applyMatches(_ matches: [UUID], generation token: Int) {
        guard generation == token, !isHidden else { return }
        ids = matches
        previous.isEnabled = matches.count > 1
        next.isEnabled = matches.count > 1
        count.stringValue = "无结果"
        if !matches.isEmpty { move(1) }
    }

    func move(_ step: Int) {
        guard let owner, !ids.isEmpty else { return }
        cursor = (cursor + step + ids.count) % ids.count
        let id = ids[cursor]
        guard let index = owner.store.groups.firstIndex(where: { $0.id == id }) else { search(); return }
        owner.select(id, flags: [])
        owner.canvas.scrollTo(index)
        count.stringValue = "\(cursor + 1)/\(ids.count)"
        count.toolTip = "第 \(cursor + 1) 项，共 \(ids.count) 个匹配项"
    }

    func handle(_ event: NSEvent) -> Bool {
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        switch event.keyCode {
        case 53: end(); return true
        case 36, 76: move(event.modifierFlags.contains(.shift) ? -1 : 1); return true
        default: break
        }
        if event.modifierFlags.contains(.command) {
            switch event.keyCode {
            case 3: start(); return true
            case 0: field.currentEditor()?.selectAll(nil); return true
            case 8: field.currentEditor()?.copy(nil); return true
            case 9: field.currentEditor()?.paste(nil); return true
            case 7: field.currentEditor()?.cut(nil); return true
            case 13: end(); return true
            case 12: owner?.quitOrHide(); return true
            default: break
            }
        }
        return false
    }
}
