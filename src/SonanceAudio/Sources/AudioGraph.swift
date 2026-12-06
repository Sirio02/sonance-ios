// The AVAudioEngine graph: one AVAudioSourceNode running the kernel -> 10-band EQ -> main mixer
// (ADR 0016). Owns the render state memory and stops the engine before freeing it.

import AVFoundation
import SonanceCore
import SonanceDSP

/// Not thread-safe: used from the main actor only (`PlaybackEngine`). The render block reaches the
/// render state through a raw pointer; the shared objects outlive the engine because this object
/// owns them and stops the engine in `deinit` before releasing anything.
final class AudioGraph: @unchecked Sendable {
    static let bandFrequencies: [Float] = [31.5, 63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    let engine = AVAudioEngine()
    let eq = AVAudioUnitEQ(numberOfBands: 10)
    let ring = ScratchCommandRing(minimumCapacity: 512)
    let mailbox = PlatterStateMailbox()
    let controls = EngineControls()
    let exchange: FeedExchange
    let secondsPerTick: Double
    private(set) var sampleRate: Double
    private var sourceNode: AVAudioSourceNode?
    private var state: UnsafeMutablePointer<RenderState>?

    init(sampleRate: Double, pool: PCMSlotPool) {
        self.sampleRate = sampleRate
        exchange = FeedExchange(pool: pool)
        secondsPerTick = hostSecondsPerTick()
        for (index, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = Self.bandFrequencies[index]
            band.bandwidth = 1.0  // octaves
            band.gain = 0
            band.bypass = false
        }
        eq.globalGain = 0
        eq.bypass = true  // flat: real bypass (SPEC 8 transparent path)
        engine.attach(eq)
        build(sampleRate: sampleRate)
    }

    deinit {
        engine.stop()
        if let state {
            state.deinitialize(count: 1)
            state.deallocate()
        }
    }

    /// (Re)creates the source node and its render state at `sampleRate`. The engine must be stopped.
    func build(sampleRate newRate: Double) {
        if let old = sourceNode {
            engine.disconnectNodeOutput(old)
            engine.detach(old)
            sourceNode = nil
        }
        var carriedPlatter: PlatterConfig?
        var carriedKernel = ScratchKernelConfig()
        if let old = state {
            // The engine is stopped and the old node detached: its block can no longer run, so the
            // main thread may read the old state. Commands still in the ring reach the new state.
            carriedPlatter = old.pointee.kernel.platter.config
            carriedKernel = old.pointee.kernel.config
            old.deinitialize(count: 1)
            old.deallocate()
            state = nil
        }
        sampleRate = newRate
        let newState = UnsafeMutablePointer<RenderState>.allocate(capacity: 1)
        newState.initialize(to: RenderState(
            sampleRate: newRate, ring: ring, mailbox: mailbox, exchange: exchange, controls: controls,
            secondsPerTick: secondsPerTick, carrying: carriedPlatter, kernelConfig: carriedKernel))
        state = newState
        let box = RenderStatePointer(pointer: newState)
        // REAL-TIME: the block captures only the pointer box (a trivial value).
        let node = AVAudioSourceNode(format: Self.format(newRate)) { _, timestamp, frameCount, bufferList -> OSStatus in
            let hostTime = timestamp.pointee.mHostTime
            let hostTimeValid = timestamp.pointee.mFlags.contains(.hostTimeValid) && hostTime != 0
            sonanceRenderEntry(
                box.pointer, frameCount: Int(frameCount), bufferList: bufferList, hostTime: hostTime,
                hostTimeValid: hostTimeValid)
            return noErr
        }
        engine.attach(node)
        engine.disconnectNodeOutput(eq)
        engine.connect(node, to: eq, format: Self.format(newRate))
        engine.connect(eq, to: engine.mainMixerNode, format: Self.format(newRate))
        sourceNode = node
    }

    /// Non-interleaved stereo Float32.
    static func format(_ sampleRate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
    }
}
