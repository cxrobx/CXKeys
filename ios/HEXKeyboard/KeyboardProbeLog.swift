import Foundation
import os

final class KeyboardProbeLog: @unchecked Sendable {
    static let shared = KeyboardProbeLog()

    #if DEBUG
    private let logger = Logger(subsystem: "com.cx.cxkeys.keyboard", category: "capture-probe")
    private let lock = NSLock()
    private let url = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup)?
        .appendingPathComponent(TypingLogStore.diagnosticLogFileName)
    #endif

    /// Past this size the log keeps only its newest `trimmedBytes`, so it never grows
    /// without limit in the App Group.
    static let maximumBytes: UInt64 = 512 * 1024
    static let trimmedBytes = 256 * 1024

    func write(_ message: @autoclosure () -> String) {
        #if DEBUG
        let resolved = message()
        logger.notice("\(resolved, privacy: .public)")
        guard let url else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(resolved)\n"
        lock.withLock {
            if let handle = try? FileHandle(forWritingTo: url) {
                let size = handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
                if size + UInt64(line.utf8.count) > Self.maximumBytes {
                    Self.trim(url)
                }
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
        #endif
    }

    /// Keeps the newest `trimmedBytes`, from the first whole line in them.
    static func trim(_ url: URL, keeping bytes: Int = trimmedBytes) {
        guard let data = try? Data(contentsOf: url), data.count > bytes else { return }
        var tail = data.suffix(bytes)
        if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) {
            tail = tail[tail.index(after: newline)...]
        }
        try? Data(tail).write(to: url, options: .atomic)
    }

    static func memory() -> String {
        #if DEBUG
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let footprint = result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
        let peak = result == KERN_SUCCESS ? Double(info.ledger_phys_footprint_peak) / 1_048_576 : -1
        let available = Double(os_proc_available_memory()) / 1_048_576
        return String(format: "[footprint %.1f MB, peak %.1f MB, headroom %.1f MB]", footprint, peak, available)
        #else
        return ""
        #endif
    }
}

/// When in-keyboard dictation's microphone started, stalled and stopped, kept in every build so
/// a dictation that hangs on a phone can be explained afterwards (`KeyboardProbeLog` is only in
/// debug builds). Times and stages only: never what was said, a device's name or the field.
/// It stays in the App Group, at most `KeyboardCaptureTrace.maximumBytes`.
nonisolated final class KeyboardCaptureTrace: @unchecked Sendable {
    static let shared = KeyboardCaptureTrace(
        url: FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup)?
            .appendingPathComponent("keyboard-capture-timing.log")
    )
    static let maximumBytes = 64 * 1024

    private let url: URL?
    private let queue = DispatchQueue(label: "com.cx.cxkeys.capture-trace", qos: .utility)

    init(url: URL?) { self.url = url }

    func write(_ message: String) {
        guard let url else { return }
        let at = Date()
        queue.async {
            let line = Data("\(at.formatted(.iso8601.time(includingFractionalSeconds: true))) \(message)\n".utf8)
            guard let handle = try? FileHandle(forWritingTo: url) else {
                try? line.write(to: url)
                return
            }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: line)
            try? handle.close()
            if size + UInt64(line.count) > UInt64(Self.maximumBytes) {
                KeyboardProbeLog.trim(url, keeping: Self.maximumBytes / 2)
            }
        }
    }
}
