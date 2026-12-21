import AVFAudio
import XCTest
@testable import HEX

/// The warm keepalive's ring and the dictation recorded from it (`KeepaliveRecorder`): a
/// keyboard dictation starts at its tap, not when Hex got the command.
final class KeepaliveRecorderTests: XCTestCase {
    private static let rate: Double = 16_000
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hex-keepalive-recorder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        try super.tearDownWithError()
    }

    private func feed(_ recorder: KeepaliveRecorder, value: Float, seconds: Double) {
        let samples = [Float](repeating: value, count: Int(seconds * Self.rate))
        // In tap-sized pieces, as AVAudioEngine delivers them.
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + 4_096)
            samples[offset..<end].withUnsafeBufferPointer { recorder.consume($0) }
            offset = end
        }
    }

    private func newFile() throws -> KeyboardPCMFile {
        try KeyboardPCMFile(url: directory.appendingPathComponent("\(UUID().uuidString).wav"), inputSampleRate: Self.rate)
    }

    private func samples(in file: KeyboardPCMFile) throws -> [Int16] {
        try file.finish()
        let data = try Data(contentsOf: file.url)
        return data.dropFirst(KeyboardPCMFile.wavHeaderBytes).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }

    func testCaptureStartsWithTheLeadInFromBeforeItThenEverythingAfter() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        feed(recorder, value: 0.1, seconds: 1.0)
        feed(recorder, value: 0.5, seconds: 0.5)
        let file = try newFile()
        recorder.begin(file: file, leadIn: 0.25, maxDuration: 60) {}
        feed(recorder, value: -0.5, seconds: 0.1)
        XCTAssertTrue(recorder.isRecording)
        XCTAssertEqual(recorder.recordedSeconds, 0.35, accuracy: 0.001)
        XCTAssertTrue(recorder.end(file))

        let written = try samples(in: file)
        XCTAssertEqual(written.count, 5_600)
        XCTAssertTrue(written.prefix(4_000).allSatisfy { $0 == Int16(0.5 * 32_767) })
        XCTAssertTrue(written.suffix(1_600).allSatisfy { $0 == Int16(-0.5 * 32_768) })
    }

    func testLeadInIsCappedAtWhatTheRingHolds() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        feed(recorder, value: 0.2, seconds: 0.1)
        let file = try newFile()
        recorder.begin(file: file, leadIn: 0.8, maxDuration: 60) {}
        recorder.end(file)
        XCTAssertEqual(try samples(in: file).count, 1_600)

        // The ring never holds more than its second.
        let long = KeepaliveRecorder(sampleRate: Self.rate)
        feed(long, value: 0.2, seconds: 3)
        let longFile = try newFile()
        long.begin(file: longFile, leadIn: 5, maxDuration: 60) {}
        long.end(longFile)
        XCTAssertEqual(try samples(in: longFile).count, Int(KeepaliveRecorder.ringSeconds * Self.rate))
    }

    func testMaxDurationStopsWritingAndReportsOnce() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        let file = try newFile()
        let calls = LockedCounter()
        recorder.begin(file: file, leadIn: 0, maxDuration: 0.5) { calls.increment() }
        feed(recorder, value: 0.3, seconds: 2)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(recorder.recordedSeconds, 0.5, accuracy: 0.001)
        recorder.end(file)
        XCTAssertEqual(try samples(in: file).count, 8_000)
    }

    func testANewCaptureNeverRepeatsTheLastOnesAudio() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        feed(recorder, value: 0.4, seconds: 1)
        let first = try newFile()
        recorder.begin(file: first, leadIn: 0, maxDuration: 60) {}
        feed(recorder, value: 0.4, seconds: 0.5)
        recorder.end(first)

        let second = try newFile()
        recorder.begin(file: second, leadIn: 1, maxDuration: 60) {}
        recorder.end(second)
        XCTAssertEqual(try samples(in: second).count, 0)
    }

    func testEndingSomeoneElsesFileLeavesTheCaptureRunning() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        let file = try newFile()
        let stale = try newFile()
        recorder.begin(file: file, leadIn: 0, maxDuration: 60) {}
        XCTAssertFalse(recorder.end(stale))
        XCTAssertTrue(recorder.isRecording)
        XCTAssertTrue(recorder.end(file))
        XCTAssertFalse(recorder.isRecording)
        stale.cancel()
    }

    func testDrainWaitsForTheTapsLastBufferThenStopsWriting() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        let file = try newFile()
        recorder.begin(file: file, leadIn: 0, maxDuration: 60) {}
        feed(recorder, value: 0.2, seconds: 0.1)
        // The engine's next buffer arrives on its own thread while the stop waits.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
            [Float](repeating: 0.6, count: 1_024).withUnsafeBufferPointer { recorder.consume($0) }
        }
        let started = Date()
        recorder.drain(file, timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertFalse(recorder.isRecording)
        feed(recorder, value: -0.9, seconds: 0.1)
        XCTAssertFalse(recorder.end(file))
        let written = try samples(in: file)
        XCTAssertEqual(written.count, 1_600 + 1_024)
        XCTAssertTrue(written.suffix(1_024).allSatisfy { $0 == Int16(0.6 * 32_767) })
    }

    func testDrainGivesUpWhenNoBufferComes() throws {
        let recorder = KeepaliveRecorder(sampleRate: Self.rate)
        let file = try newFile()
        recorder.begin(file: file, leadIn: 0, maxDuration: 60) {}
        let started = Date()
        recorder.drain(file, timeout: 0.05)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertTrue(recorder.end(file))
        // Draining a file that isn't being written returns at once.
        let stale = try newFile()
        let again = Date()
        recorder.drain(stale, timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(again), 0.5)
        stale.cancel()
    }

    @MainActor
    func testKeyboardLeadInReachesBackToJustBeforeTheTap() {
        XCTAssertEqual(DictationController.captureLeadIn(sentAt: 100, now: 100.1), 0.35, accuracy: 0.0001)
        XCTAssertEqual(DictationController.captureLeadIn(sentAt: 100, now: 109), KeepaliveRecorder.ringSeconds)
        // A keyboard clock a little ahead of Hex's still keeps the touch's own time.
        XCTAssertEqual(DictationController.captureLeadIn(sentAt: 100.2, now: 100), DictationController.leadInBeforeTap)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
