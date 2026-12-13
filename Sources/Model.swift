import Foundation

/// 文件只记录位置。图片、文字和其他应用提供的临时文件由拾放单独保存。
struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable { case file, image, text, link, received }
    let id: UUID
    let kind: Kind
    var path: String
    var bookmark: Data?
    var content: String?
    var created: Date

    init(id: UUID = UUID(), kind: Kind, path: String, bookmark: Data? = nil, content: String? = nil) {
        self.id = id
        self.kind = kind
        self.path = path
        self.bookmark = bookmark
        self.content = content
        self.created = Date()
    }

    static func reference(_ url: URL) -> ShelfItem {
        let url = url.standardizedFileURL
        let bookmark = try? url.bookmarkData(options: [.minimalBookmark, .withoutImplicitSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        return ShelfItem(kind: .file, path: url.path, bookmark: bookmark)
    }

    var url: URL { URL(fileURLWithPath: path) }
    var isTextual: Bool { kind == .text || kind == .link }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }

    var displayName: String {
        switch kind {
        case .text:
            let snippet = String((content ?? "").prefix(180))
            return snippet.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        case .link:
            return content.flatMap { URL(string: $0)?.host } ?? content ?? url.lastPathComponent
        default: return url.lastPathComponent
        }
    }

    var identity: String {
        if let content { return kind.rawValue + ":" + content }
        return "file:" + path
    }

    /// 书签可以在本地文件改名或移动到同一磁盘的其他位置后重新找到它。
    @discardableResult mutating func refreshLocation() -> Bool {
        guard let bookmark, kind == .file else { return false }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale),
              resolved.isFileURL, FileManager.default.fileExists(atPath: resolved.path) else { return false }
        guard stale || resolved.path != path else { return false }
        path = resolved.standardizedFileURL.path
        if let updated = try? resolved.bookmarkData(options: [.minimalBookmark, .withoutImplicitSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            self.bookmark = updated
        }
        return true
    }
}

struct ShelfGroup: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var items: [ShelfItem]
    var pinned = false
    var label: String {
        if items.count > 1 { return "\(items.count) 个项目" }
        return items.first?.displayName ?? ""
    }
}

enum ShelfError: LocalizedError, Equatable {
    case invalidContent, empty, invalidArchive, inaccessible, inUse
    var errorDescription: String? {
        switch self {
        case .inUse: return "另一个正在运行的暂存架已打开这些记录。"
        case .invalidContent: return "这项内容无法暂存。"
        case .empty: return "没有可以添加的内容。"
        case .invalidArchive: return "暂存记录无法读取，原记录已保留。"
        case .inaccessible: return "没有找到文件，请检查原件的位置或访问权限。"
        }
    }
}

final class ShelfStore {
    private struct Archive: Codable {
        var version: Int = 1
        var groups: [ShelfGroup]
    }

    struct Change {
        let groups: [ShelfGroup]
        let label: String
    }

    let root: URL
    var attachments: URL { root.appendingPathComponent("Attachments", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("Shelf.plist") }
    private(set) var groups: [ShelfGroup] = []
    private(set) var undoStack: [Change] = []
    private(set) var redoStack: [Change] = []
    private(set) var loadWarning: String?
    private let fm = FileManager.default

    private var lease: ShelfLease?
    private var closed = false

    func close() {
        closed = true
        lease = nil
    }

    init(root: URL, exclusive: Bool = false) throws {
        self.root = root
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lease = exclusive ? try ShelfLease(directory: root) : nil
        try fm.createDirectory(at: attachments, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if fm.fileExists(atPath: indexURL.path) {
            let data = try Data(contentsOf: indexURL)
            do {
                let archive = try PropertyListDecoder().decode(Archive.self, from: data)
                guard archive.version == 1, Self.isValid(archive.groups) else { throw ShelfError.invalidArchive }
                groups = archive.groups
            } catch {
                // 保留原始内容，避免损坏或较新版本的索引被覆盖。
                let backup = root.appendingPathComponent("Shelf-recovery-\(UUID().uuidString).plist")
                try fm.copyItem(at: indexURL, to: backup)
                loadWarning = ShelfError.invalidArchive.localizedDescription
            }
        }
    }

    static func isValid(_ groups: [ShelfGroup]) -> Bool {
        var groupIDs: Set<UUID> = [], itemIDs: Set<UUID> = []
        for group in groups {
            guard !group.items.isEmpty, groupIDs.insert(group.id).inserted else { return false }
            for item in group.items {
                guard itemIDs.insert(item.id).inserted, item.path.hasPrefix("/"),
                      !item.isTextual || item.content != nil else { return false }
            }
        }
        return true
    }

    var count: Int { groups.reduce(0) { $0 + $1.items.count } }
    var unpinnedCount: Int { groups.filter { !$0.pinned }.reduce(0) { $0 + $1.items.count } }

    func selected(_ ids: Set<UUID>) -> [ShelfGroup] {
        groups.filter { ids.contains($0.id) }
    }

    func items(in ids: Set<UUID>) -> [ShelfItem] {
        selected(ids).flatMap(\.items)
    }

    private func save(_ next: [ShelfGroup]) throws {
        guard !closed else { throw ShelfError.inUse }
        guard Self.isValid(next) else { throw ShelfError.invalidArchive }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Archive(groups: next))
        try data.write(to: indexURL, options: .atomic)
        groups = next
    }

    private func commit(_ next: [ShelfGroup], _ label: String) throws {
        guard next != groups else { return }
        let change = Change(groups: groups, label: label)
        try save(next)
        undoStack.append(change)
        if undoStack.count > 16 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    /// 同一文件再次拖入时保留原来的固定状态，不创建重复记录。
    @discardableResult func add(_ incoming: [ShelfItem], stack: Bool) throws -> Set<UUID> {
        guard !incoming.isEmpty else { throw ShelfError.empty }
        var existing: [String: UUID] = [:]
        for group in groups { for item in group.items { existing[item.identity] = group.id } }
        var seen = Set<String>(), result = Set<UUID>(), added: [ShelfItem] = []
        for item in incoming where seen.insert(item.identity).inserted {
            if let id = existing[item.identity] {
                result.insert(id)
            } else {
                added.append(item)
            }
        }
        guard !added.isEmpty else { return result }
        let newGroups = stack ? [ShelfGroup(items: added)] : added.map { ShelfGroup(items: [$0]) }
        try commit(newGroups + groups, "添加")
        result.formUnion(newGroups.map(\.id))
        return result
    }

    func remove(_ ids: Set<UUID>, unlessPinned: Bool = false, label: String = "移除") throws {
        let next = groups.filter { !ids.contains($0.id) || (unlessPinned && $0.pinned) }
        try commit(next, label)
    }

    func clearUnpinned() throws {
        try commit(groups.filter(\.pinned), "清空")
    }

    func pin(_ ids: Set<UUID>, value: Bool) throws {
        var next = groups
        for i in next.indices where ids.contains(next[i].id) { next[i].pinned = value }
        try commit(next, value ? "固定" : "取消固定")
    }

    @discardableResult func split(_ ids: Set<UUID>) throws -> Set<UUID> {
        var next: [ShelfGroup] = [], result = Set<UUID>()
        for group in groups {
            if ids.contains(group.id) && group.items.count > 1 {
                let parts = group.items.map { ShelfGroup(items: [$0], pinned: group.pinned) }
                result.formUnion(parts.map(\.id))
                next.append(contentsOf: parts)
            } else {
                next.append(group)
                if ids.contains(group.id) { result.insert(group.id) }
            }
        }
        try commit(next, "拆分")
        return result
    }

    @discardableResult func merge(_ ids: Set<UUID>) throws -> Set<UUID> {
        let chosen = selected(ids)
        guard chosen.count > 1, let index = groups.firstIndex(where: { ids.contains($0.id) }) else { return ids }
        var next = groups.filter { !ids.contains($0.id) }
        let combined = ShelfGroup(items: chosen.flatMap(\.items), pinned: chosen.contains(where: \.pinned))
        next.insert(combined, at: index)
        try commit(next, "合并")
        return [combined.id]
    }

    func reorder(_ ids: Set<UUID>, before index: Int) throws {
        let retained = groups.filter { !ids.contains($0.id) }
        let destination = groups.prefix(max(0, index)).filter { !ids.contains($0.id) }.count
        var next = retained
        next.insert(contentsOf: selected(ids), at: min(destination, retained.count))
        try commit(next, "排序")
    }

    func undo() throws {
        guard let change = undoStack.last else { return }
        let current = Change(groups: groups, label: change.label)
        try save(change.groups)
        undoStack.removeLast()
        redoStack.append(current)
    }

    func redo() throws {
        guard let change = redoStack.last else { return }
        let current = Change(groups: groups, label: change.label)
        try save(change.groups)
        redoStack.removeLast()
        undoStack.append(current)
    }

    @discardableResult func refresh(_ ids: Set<UUID>? = nil, missingOnly: Bool = true, leadingOnly: Bool = false) throws -> Bool {
        var next = groups
        var changed = false
        for i in next.indices where ids == nil || ids!.contains(next[i].id) {
            for j in 0..<(leadingOnly ? min(1, next[i].items.count) : next[i].items.count) where next[i].items[j].kind == .file {
                if missingOnly && next[i].items[j].exists { continue }
                if next[i].items[j].refreshLocation() { changed = true }
            }
        }
        if changed { try save(next) }
        return changed
    }

    var writer: AttachmentWriter { AttachmentWriter(attachments: attachments) }

    func makeText(_ string: String, link explicitURL: URL? = nil) throws -> ShelfItem {
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ShelfError.empty }
        let candidate = explicitURL ?? (clean.rangeOfCharacter(from: .whitespacesAndNewlines) == nil ? URL(string: clean) : nil)
        if let url = candidate, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty {
            let value = url.absoluteString
            let data = try PropertyListSerialization.data(fromPropertyList: ["URL": value], format: .xml, options: 0)
            let name = String(host.prefix(72)).replacingOccurrences(of: "/", with: "-") + ".webloc"
            return try writer.writeAttachment(data, named: name, kind: .link, content: value)
        }
        let data = Data(string.utf8)
        return try writer.writeAttachment(data, named: "文字-\(Self.timeStamp()).txt", kind: .text, content: string)
    }

    static func timeStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date())
    }

    /// 清理仅限于拾放自行创建的附件目录。普通文件永远不会被这个方法删除。
    func pruneAttachments(olderThan cutoff: Date) {
        guard loadWarning == nil, let names = try? fm.contentsOfDirectory(atPath: root.path),
              !names.contains(where: { $0.hasPrefix("Shelf-recovery-") }) else { return }
        let all = [groups] + (undoStack + redoStack).map(\.groups)
        var protected = Set<String>()
        let prefix = attachments.path + "/"
        for snapshot in all {
            for item in snapshot.flatMap(\.items) where item.path.hasPrefix(prefix) {
                if let folder = item.path.dropFirst(prefix.count).split(separator: "/").first {
                    protected.insert(String(folder))
                }
            }
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let dirs = try? fm.contentsOfDirectory(at: attachments, includingPropertiesForKeys: Array(keys)) else { return }
        for dir in dirs {
            guard UUID(uuidString: dir.lastPathComponent) != nil, !protected.contains(dir.lastPathComponent),
                  let info = try? dir.resourceValues(forKeys: keys), info.isDirectory == true, info.isSymbolicLink != true,
                  let modified = info.contentModificationDate, modified < cutoff,
                  (try? Data(contentsOf: dir.appendingPathComponent(".shifang-attachment"))) == Data("DropShelf/1".utf8) else { continue }
            try? fm.removeItem(at: dir)
        }
    }
}

/// 后台编码图片只需要附件目录，不接触暂存记录和撤销历史。
struct AttachmentWriter: Sendable {
    let attachments: URL
    func newAttachmentDirectory() throws -> URL {
        let directory = attachments.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data("DropShelf/1".utf8).write(to: directory.appendingPathComponent(".shifang-attachment"), options: .atomic)
        return directory
    }

    func writeAttachment(_ data: Data, named name: String, kind: ShelfItem.Kind, content: String? = nil) throws -> ShelfItem {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw ShelfError.invalidContent }
        let file = try newAttachmentDirectory().appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        return ShelfItem(kind: kind, path: file.path, content: content)
    }

}
