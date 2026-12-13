import Foundation
import Darwin

enum ShelfStorage {
    static func location() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        return support.appendingPathComponent("local.shifang.DropShelf", isDirectory: true)
    }
}

/// 数据目录的独占锁跟随存储对象的生命周期。即使进程被强制终止，系统也会释放文件锁。
final class ShelfLease {
    private let handle: FileHandle

    init(directory: URL) throws {
        let url = directory.appendingPathComponent(".shelf-owner")
        let descriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            try? file.close()
            if code == EAGAIN || code == EWOULDBLOCK { throw ShelfError.inUse }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        handle = file
    }

    deinit { try? handle.close() }
}
