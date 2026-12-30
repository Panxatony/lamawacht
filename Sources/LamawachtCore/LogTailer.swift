import Foundation

/// Follows the Ollama log. Detects rotation and truncation and reads only new bytes.
public actor LogTailer {
    public struct Update: Sendable {
        public let entries: [RequestEntry]
        public let isGenerating: Bool
        public let progress: [RequestProgress]
    }

    public static let defaultPath = "/opt/homebrew/var/log/ollama.log"
    /// How far to read back on start.
    private static let initialWindow: UInt64 = 1 << 20
    private static let chunkSize = 1 << 18

    private let path: String
    private var parser = LogParser()
    private var handle: FileHandle?
    private var inode: UInt64 = 0
    private var offset: UInt64 = 0

    public init(path: String = LogTailer.defaultPath) {
        self.path = path
    }

    /// Reads everything since the last call. `nil` if the log is not readable.
    public func poll() -> Update? {
        var info = stat()
        guard stat(path, &info) == 0 else {
            close()
            return nil
        }
        let size = UInt64(max(0, info.st_size))

        if handle == nil || info.st_ino != inode {
            let isFirstOpen = inode == 0
            close()
            guard let opened = FileHandle(forReadingAtPath: path) else { return nil }
            handle = opened
            inode = info.st_ino
            offset = isFirstOpen && size > Self.initialWindow ? size - Self.initialWindow : 0
            parser.discardPartialLine()
            parser.resetActivity()
        } else if size < offset {
            offset = 0
            parser.discardPartialLine()
            parser.resetActivity()
        }

        var entries: [RequestEntry] = []
        if size > offset, let handle {
            do {
                try handle.seek(toOffset: offset)
                while offset < size, let data = try handle.read(upToCount: Self.chunkSize), !data.isEmpty {
                    offset += UInt64(data.count)
                    entries += parser.consume(data)
                }
            } catch {
                close()
                return nil
            }
        }
        return Update(entries: entries, isGenerating: parser.isGenerating, progress: parser.progress)
    }

    /// Nothing can be computing without a loaded model (e.g. after the runner crashed).
    public func resetActivity() {
        parser.resetActivity()
    }

    private func close() {
        try? handle?.close()
        handle = nil
    }
}
