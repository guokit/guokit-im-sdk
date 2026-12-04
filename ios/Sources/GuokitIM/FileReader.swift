// 对应 Dart：flutter/lib/src/file_reader.dart、file_reader_io.dart、file_reader_stub.dart
// 按路径读本地文件。
//
// 与 Dart 的不可直译处：
// - Dart 靠条件导入区分 io 与 Web；iOS 恒能按路径读文件，没有 stub 一支，`canReadFiles` 恒为 true。
// - Dart 的 `File.openRead()` 流改成 `AsyncThrowingStream<Data, Error>`，每块 64KB（与 dart:io 默认块大小相同）；
//   与 Dart 一样惰性打开：文件打不开的错误在第一次取块时抛。
import Foundation

enum ImFileReader {
    /// 当前平台能否按路径读文件。
    static let canReadFiles = true

    /// 每次读多少字节。
    static let chunkSize = 65536

    /// 读整个文件。
    static func readFileBytes(_ path: String) async throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// 文件字节数。
    static func fileLength(_ path: String) async throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        return (attrs[.size] as? NSNumber)?.intValue ?? 0
    }

    /// 打开文件流，边读边传，不整个读进内存。
    static func openFile(_ path: String) -> AsyncThrowingStream<Data, Error> {
        let reader = ChunkReader(path: path, chunkSize: chunkSize)
        return AsyncThrowingStream(unfolding: { try reader.next() })
    }
}

/// 逐块读文件。`AsyncThrowingStream(unfolding:)` 保证 `next` 不会并发调用。
private final class ChunkReader: @unchecked Sendable {
    private let path: String
    private let chunkSize: Int
    private var handle: FileHandle?
    private var done = false

    init(path: String, chunkSize: Int) {
        self.path = path
        self.chunkSize = chunkSize
    }

    deinit { try? handle?.close() }

    func next() throws -> Data? {
        if done { return nil }
        do {
            if handle == nil {
                handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            }
            if let d = try handle!.read(upToCount: chunkSize), !d.isEmpty { return d }
            finish()
            return nil
        } catch {
            finish()
            throw error
        }
    }

    private func finish() {
        done = true
        try? handle?.close()
        handle = nil
    }
}
