import Foundation
@main
enum Bench {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Shelf-bench-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let urls = try (0..<1000).map { i -> URL in
            let url = root.appendingPathComponent("文件 \(i).txt")
            try Data("sample".utf8).write(to: url)
            return url
        }
        for n in [10,100,1000] {
            let dir = root.appendingPathComponent("Data-\(n)")
            let store = try ShelfStore(root: dir)
            let start = Date()
            let items = urls.prefix(n).map(ShelfItem.reference)
            let a = Date()
            let ids = try store.add(items, stack: true)
            let b = Date()
            let loaded = try ShelfStore(root: dir)
            let c = Date()
            try loaded.split(ids)
            let d = Date()
            func ms(_ end: Date, _ begin: Date) -> String { String(format: "%.1f", end.timeIntervalSince(begin)*1000) }
            print("\(n) files, bookmarks \(ms(a,start)) ms, save \(ms(b,a)) ms, read \(ms(c,b)) ms, ungroup \(ms(d,c)) ms")
        }
    }
}
