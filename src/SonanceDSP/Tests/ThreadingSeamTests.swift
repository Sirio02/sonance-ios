import SonanceCore
import SonanceDSP
import XCTest

// Single-threaded checks of the cross-thread seam (ring, mailbox, controller). Their behaviour under
// real concurrency and their real-time safety are verified on device (see the design doc, "Unverified").

final class ThreadingSeamTests: XCTestCase {
    func testRingIsFirstInFirstOutAndBounded() {
        let ring = ScratchCommandRing(minimumCapacity: 16)
        XCTAssertEqual(ring.capacity, 16)
        XCTAssertNil(ring.pop())
        for i in 0..<16 {
            XCTAssertTrue(ring.push(.setPitch(Double(i))))
        }
        XCTAssertFalse(ring.push(.setPitch(99)), "a full ring refuses, it never overwrites")
        for i in 0..<16 {
            XCTAssertEqual(ring.pop(), .setPitch(Double(i)))
        }
        XCTAssertNil(ring.pop())
    }

    func testRingWrapsAroundManyTimes() {
        let ring = ScratchCommandRing(minimumCapacity: 20)  // rounds up to 32
        XCTAssertEqual(ring.capacity, 32)
        var next = 0.0
        var expected = 0.0
        for round in 0..<1_000 {
            let burst = 1 + round % 31
            for _ in 0..<burst {
                XCTAssertTrue(ring.push(.handMove(deltaTurns: next, timestamp: next * 2)))
                next += 1
            }
            for _ in 0..<burst {
                XCTAssertEqual(ring.pop(), .handMove(deltaTurns: expected, timestamp: expected * 2))
                expected += 1
            }
        }
        XCTAssertNil(ring.pop())
    }

    func testKernelDrainsTheRingInOrder() {
        let ring = ScratchCommandRing()
        let controller = ScratchController(ring: ring)
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 0, motorOn: false))
        controller.prepare(frame: 4_800, motorOn: true)
        controller.setRPM(45)
        controller.begin(angle: 1.2, timestamp: 10)
        controller.move(deltaAngle: 0.05 * 2 * Double.pi, timestamp: 10.016)
        kernel.drain(ring)
        XCTAssertEqual(kernel.platter.config.rpm, 45)
        XCTAssertEqual(kernel.platter.mode, .hand)
        XCTAssertTrue(kernel.platter.motorOn)
        XCTAssertNil(ring.pop())

        // Radians became turns: 0.05 turn clockwise at 45 rpm = 0.05 * 1.333 s of audio forward,
        // measured from where the grab came to rest (4 ms of audio after the touch).
        _ = render(&kernel, window: .empty, frames: 24_000)
        let expected = 4_800 + 0.004 * 48_000 + 0.05 * (60.0 / 45.0) * 48_000
        XCTAssertEqual(kernel.platter.playhead, expected, accuracy: 2)

        controller.end(angularVelocity: 0, timestamp: 11)
        kernel.drain(ring)
        XCTAssertEqual(kernel.platter.mode, .releasing)
        XCTAssertEqual(controller.droppedCommands, 0)
    }

    func testControllerDefersTheEndWhenTheRingIsFull() {
        let ring = ScratchCommandRing(minimumCapacity: 16)
        let controller = ScratchController(ring: ring)
        let turn = 2 * Double.pi
        controller.begin(angle: 0, timestamp: 0)             // 1 slot
        for i in 0..<15 {                                    // 15 slots: ring full
            controller.move(deltaAngle: 0.01 * turn, timestamp: Double(i))
        }
        controller.move(deltaAngle: 0.02 * turn, timestamp: 20)  // refused: carried
        controller.move(deltaAngle: 0.03 * turn, timestamp: 21)  // refused: carried
        controller.end(angularVelocity: turn, timestamp: 22)     // refused: deferred
        XCTAssertEqual(controller.droppedCommands, 3)

        var total = 0.0
        var sawEnd = false
        func drainAll() {
            while let command = ring.pop() {
                switch command {
                case .handMove(let deltaTurns, _): total += deltaTurns
                case .handEnd(let velocity, _):
                    sawEnd = true
                    XCTAssertEqual(velocity, 1, accuracy: 1e-12, "radians per second became turns per second")
                default: break
                }
            }
        }
        drainAll()
        XCTAssertEqual(total, 0.15, accuracy: 1e-12)
        XCTAssertFalse(sawEnd)

        controller.flush()  // the deferred end goes out as soon as there is room
        drainAll()
        XCTAssertTrue(sawEnd)

        // Rotation still undelivered when the gesture ended is dropped with it.
        controller.begin(angle: 0, timestamp: 30)
        controller.move(deltaAngle: 0, timestamp: 30.016)
        drainAll()
        XCTAssertEqual(total, 0.15, accuracy: 1e-12, "a new gesture starts clean")
    }

    func testCarriedRotationIsDeliveredWithinTheSameGesture() {
        let ring = ScratchCommandRing(minimumCapacity: 16)
        let controller = ScratchController(ring: ring)
        let turn = 2 * Double.pi
        for _ in 0..<16 { XCTAssertTrue(ring.push(.setSlip(false))) }  // ring full
        controller.move(deltaAngle: 0.25 * turn, timestamp: 1)
        controller.move(deltaAngle: 0.25 * turn, timestamp: 2)
        while ring.pop() != nil {}
        controller.move(deltaAngle: 0.1 * turn, timestamp: 3)
        guard case .handMove(let deltaTurns, let timestamp)? = ring.pop() else {
            return XCTFail("expected a move")
        }
        XCTAssertEqual(deltaTurns, 0.6, accuracy: 1e-12)
        XCTAssertEqual(timestamp, 3)
    }

    func testMailboxRoundTrip() {
        let mailbox = PlatterStateMailbox()
        XCTAssertEqual(mailbox.read().generation, 0)

        var model = PlatterModel(playheadFrame: 1_234, motorOn: true)
        model.setSlip(true)
        model.handBegin(timestamp: 1)
        model.advance(frames: 100)
        let snapshot = model.snapshot
        mailbox.publish(snapshot, hostTime: 42.5, starvedFrames: 7)

        let state = mailbox.read()
        XCTAssertEqual(state.platter, snapshot)
        XCTAssertEqual(state.platter.mode, .hand)
        XCTAssertTrue(state.platter.ghostActive)
        XCTAssertEqual(state.hostTime, 42.5)
        XCTAssertEqual(state.starvedFrames, 7)
        XCTAssertEqual(state.generation, 1)

        model.handEnd(velocityTurnsPerSecond: 0, timestamp: 2)
        mailbox.publish(model.snapshot, hostTime: 43, starvedFrames: 8)
        let later = mailbox.read()
        XCTAssertEqual(later.platter, model.snapshot)
        XCTAssertEqual(later.platter.mode, .releasing)
        XCTAssertTrue(later.platter.pendingJump)
        XCTAssertEqual(later.generation, 2)
    }
}
