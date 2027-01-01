import Darwin
import Foundation
@testable import SonanceAudio
import SonanceCore
import SonanceDSP
import Synchronization
import XCTest

/// Decoded audio nobody uses goes back to the system (slice 9.0): who may give a slot back and when, what the system
/// then counts, and that a slot works again afterwards.
final class PCMSlotMemoryTests: XCTestCase {
    private let frames = 2_646_000  // 60 s at 44.1 kHz, as on the device

    private func window(_ slot: Int, entry: UInt64 = 1, frames: Int = 1_000) -> WindowDescriptor {
        WindowDescriptor(
            entry: entry, slot: slot, startFrame: 0, frameCount: frames, channels: 2, headGuard: 0, tailGuard: 0)
    }

    private func fill(_ pool: PCMSlotPool, slot: Int, frames: Int, level: Float) {
        pool.take(slot: slot, frames: frames, channels: 2)
        for channel in 0..<2 {
            pool.core(slot: slot, channel: channel).update(repeating: level + Float(channel), count: frames)
        }
    }

    private func holds(_ pool: PCMSlotPool, slot: Int, frames: Int, level: Float) -> Bool {
        for channel in 0..<2 {
            let core: UnsafeMutablePointer<Float> = pool.core(slot: slot, channel: channel)
            for k in 0..<frames where core[k] != level + Float(channel) { return false }
        }
        return true
    }

    /// What the system charges to this process, as the app's Diagnostics read it.
    private func footprint() throws -> Int {
        var info = task_vm_info_data_t()
        let size: Int = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(size)
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: size) { raw in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), raw, &count)
            }
        }
        try XCTSkipIf(result != KERN_SUCCESS, "no memory figures here")
        return Int(info.phys_footprint)
    }

    // MARK: The rule

    func testOnlySlotsTheAcknowledgedTableDoesNotNameAreGivenBack() {
        let pool = PCMSlotPool(slotCount: 3, capacity: 8_192, guardFrames: 16)
        let exchange = FeedExchange(pool: pool)
        fill(pool, slot: 0, frames: 1_000, level: 1)
        fill(pool, slot: 1, frames: 1_000, level: 2)
        exchange.publish(windows: [window(0)], entries: [])
        XCTAssertEqual(exchange.giveBackUnusedSlots(), 0, "not acknowledged yet: a callback may use an older table")
        XCTAssertTrue(pool.holdsMemory(slot: 1))

        exchange.acknowledged.store(1, ordering: .releasing)
        XCTAssertEqual(exchange.giveBackUnusedSlots(), 1)
        XCTAssertTrue(pool.holdsMemory(slot: 0))
        XCTAssertFalse(pool.holdsMemory(slot: 1))
        XCTAssertTrue(holds(pool, slot: 0, frames: 1_000, level: 1), "the slot in use is untouched")
        XCTAssertEqual(exchange.giveBackUnusedSlots(), 0, "nothing left to give back")
    }

    /// The render thread may stay on the table of before for a few callbacks (a fade letting go of a lost track).
    func testASlotOfTheOlderTableStaysUntilTheNewerOneIsAcknowledged() {
        let pool = PCMSlotPool(slotCount: 3, capacity: 8_192, guardFrames: 16)
        let exchange = FeedExchange(pool: pool)
        fill(pool, slot: 0, frames: 1_000, level: 1)
        exchange.publish(windows: [window(0)], entries: [])
        exchange.acknowledged.store(1, ordering: .releasing)
        fill(pool, slot: 1, frames: 1_000, level: 5)
        exchange.publish(windows: [window(1, entry: 2)], entries: [])

        exchange.acknowledged.store(1, ordering: .releasing)  // the callback went on with the older table
        XCTAssertEqual(exchange.giveBackUnusedSlots(), 0)
        XCTAssertTrue(holds(pool, slot: 0, frames: 1_000, level: 1))

        exchange.acknowledged.store(2, ordering: .releasing)
        XCTAssertEqual(exchange.giveBackUnusedSlots(), 1)
        XCTAssertFalse(pool.holdsMemory(slot: 0))
        XCTAssertTrue(holds(pool, slot: 1, frames: 1_000, level: 5))
    }

    // MARK: The memory

    func testSlotsShareNoPage() {
        let page = Int(getpagesize())
        for capacity in [8_192, 192_000, 2_880_000] {
            let pool = PCMSlotPool(slotCount: 3, capacity: capacity, guardFrames: 16)
            XCTAssertGreaterThanOrEqual(pool.stride, capacity + 32)
            for slot in 0..<3 {
                let start = UInt(bitPattern: pool.core(slot: slot, channel: 0) - 16)
                XCTAssertEqual(start % UInt(page), 0, "slot \(slot) of \(capacity) frames")
            }
        }
    }

    /// The reason for the whole thing: the figure of SPEC 12 goes down, and up again when the slot is used again.
    func testGivingASlotBackLowersTheFootprintAndTheSlotWorksAgain() throws {
        let pool = PCMSlotPool(slotCount: 3, capacity: 2_880_000, guardFrames: 16)
        let bytes: Int = frames * 2 * MemoryLayout<Float>.stride
        fill(pool, slot: 0, frames: frames, level: 1)
        let before: Int = try footprint()
        fill(pool, slot: 1, frames: frames, level: 3)
        let full: Int = try footprint()
        XCTAssertGreaterThan(full - before, bytes * 8 / 10, "a written slot is in memory")

        XCTAssertTrue(pool.giveBack(slot: 1))
        let given: Int = try footprint()
        XCTAssertGreaterThan(full - given, bytes * 8 / 10, "a slot given back is not")
        XCTAssertTrue(holds(pool, slot: 0, frames: frames, level: 1), "its neighbour is whole")

        fill(pool, slot: 1, frames: frames, level: 7)
        XCTAssertTrue(holds(pool, slot: 1, frames: frames, level: 7))
        XCTAssertGreaterThan(try footprint() - given, bytes * 8 / 10, "counted again")
        XCTAssertGreaterThanOrEqual(pool.bytesHeld, 2 * bytes)
    }

    func testAShorterWindowDoesNotKeepTheRestOfALongerOne() {
        let pool = PCMSlotPool(slotCount: 2, capacity: 192_000, guardFrames: 16)
        fill(pool, slot: 0, frames: 192_000, level: 1)
        let long: Int = pool.bytesHeld
        fill(pool, slot: 0, frames: 19_200, level: 2)
        XCTAssertLessThan(pool.bytesHeld, long / 9)
        XCTAssertTrue(holds(pool, slot: 0, frames: 19_200, level: 2))
    }
}

/// The same through the engine: what a whole track, a change and a jump keep in memory.
@MainActor
final class PlaybackEngineMemoryTests: XCTestCase {
    private let rate = 48_000.0
    /// One 4 s window with its guard frames.
    private var oneWindow: Int { (Int(4 * rate) + 32) * 2 * MemoryLayout<Float>.stride }

    private func makeEngine() throws -> PlaybackEngine {
        var configuration = PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false)
        configuration.windowSeconds = 4
        configuration.behindSeconds = 1
        configuration.refillAheadSeconds = 1.5
        configuration.refillBehindSeconds = 0.5
        configuration.keepPreviousSeconds = 1
        configuration.slotCapacityFrames = Int(4 * rate)
        return try PlaybackEngine(configuration: configuration)
    }

    private func makeTracks(_ directory: FixtureDirectory, seconds: [Double]) throws -> (urls: [URL], samples: [[Float]]) {
        var urls: [URL] = []
        var samples: [[Float]] = [[], []]
        for (index, length) in seconds.enumerated() {
            let url: URL = directory.file("memory\(index).caf")
            let count = Int(length * rate)
            let left: [Float] = Fixtures.noise(count: count, seed: UInt64(70 + index), amplitude: 0.25)
            let right: [Float] = Fixtures.noise(count: count, seed: UInt64(80 + index), amplitude: 0.25)
            try Fixtures.writePCM([left, right], sampleRate: rate, to: url)
            samples[0] += left
            samples[1] += right
            urls.append(url)
        }
        return (urls, samples)
    }

    func testATrackAndItsChangeNeverKeepThreeWindows() throws {
        let directory = try FixtureDirectory()
        let (urls, expected) = try makeTracks(directory, seconds: [10, 10])
        let engine = try makeEngine()
        try engine.load(urls, playing: true)
        try engine.start()
        var output: [[Float]] = [[], []]
        var highest = 0
        var blocksWithOneWindow = 0
        var blocks = 0
        while output[0].count < expected[0].count {
            let block: [[Float]] = try engine.renderOffline(frameCount: min(4_096, expected[0].count - output[0].count))
            output[0] += block[0]
            output[1] += block[1]
            highest = max(highest, engine.decodedAudioBytes)
            blocks += 1
            if engine.decodedAudioBytes <= oneWindow { blocksWithOneWindow += 1 }
        }
        XCTAssertLessThanOrEqual(highest, 2 * oneWindow)
        XCTAssertGreaterThan(blocksWithOneWindow, blocks / 2, "between two refills one window is enough")
        assertBitExact(output[0][...], expected[0][...], "left")
        assertBitExact(output[1][...], expected[1][...], "right")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// Jumps, a fade and a scratch back over a change use slots that were given back before.
    func testJumpsAFadeAndAScratchBackAfterGivingBackFindTheirAudio() throws {
        let directory = try FixtureDirectory()
        let (urls, _) = try makeTracks(directory, seconds: [12, 12, 12])
        let engine = try makeEngine()
        engine.setCrossfade(seconds: 1)
        try engine.load(urls, playing: true)
        try engine.start()
        func render(_ seconds: Double) throws {
            for _ in 0..<Int((seconds * rate / 800).rounded()) { _ = try engine.renderOffline(frameCount: 800) }
        }
        try render(1)
        for seconds in [8.0, 2.0, 6.0, 0.5] {
            engine.seek(toSeconds: seconds)
            try render(1)
        }
        engine.skip(to: 1)
        try render(1)
        engine.seek(toSeconds: 10.5)
        try render(2)  // through the fade into the third track
        XCTAssertEqual(engine.currentIndex, 2)
        // One turn back is 1.8 s of audio: over the change again.
        engine.controller.begin(angle: 0, timestamp: 1_000)
        for touch in 1...60 {
            engine.controller.move(deltaAngle: -2 * Double.pi / 60, timestamp: 1_000 + Double(touch) / 60)
            _ = try engine.renderOffline(frameCount: 800)
        }
        engine.controller.end(angularVelocity: 0, timestamp: 1_001)
        try render(1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        engine.seek(toSeconds: 5)  // far from any change and any fade
        try render(1)
        XCTAssertLessThanOrEqual(engine.decodedAudioBytes, oneWindow, "one window again")
    }
}
