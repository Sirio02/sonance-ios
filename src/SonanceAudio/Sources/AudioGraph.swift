// The AVAudioEngine graph: one AVAudioSourceNode (kernel -> equalizer -> limiter -> gate, all ours) -> main mixer
// (ADR 0016, 0040). Owns the render state memory and stops the engine before freeing it.

import AVFoundation
import SonanceCore
import SonanceDSP

/// Not thread-safe: used from the main actor only (`PlaybackEngine`). The render block reaches the
/// render state through a raw pointer; the shared objects outlive the engine because this object
/// owns them and stops the engine in `deinit` before releasing anything.
final class AudioGraph: @unchecked Sendable {
    let engine = AVAudioEngine()
    let ring = ScratchCommandRing(minimumCapacity: 512)
    let mailbox = PlatterStateMailbox()
    let controls = EngineControls()
    let exchange: FeedExchange
    let secondsPerTick: Double
    private(set) var sampleRate: Double
    private var sourceNode: AVAudioSourceNode?
    private var state: UnsafeMutablePointer<RenderState>?
    /// The latest equalizer tables on their way to the render thread.
    private let equalizer = EqualizerExchange()
    /// "Analogico" (ADR 0067): the one switch of the render states, whatever their rate.
    let analog = AnalogSwitch()
    /// The setting the app asked for last: kept here because its coefficients depend on the sample rate.
    private var equalizerGains: [Float] = []
    private var equalizerPreamp: Float = 0
    private var equalizerTable: EqualizerTable

    init(sampleRate: Double, pool: PCMSlotPool) {
        self.sampleRate = sampleRate
        exchange = FeedExchange(pool: pool)
        secondsPerTick = hostSecondsPerTick()
        equalizerTable = EqualizerTable(gains: [], preamp: 0, sampleRate: sampleRate)  // flat: real bypass
        build(sampleRate: sampleRate)
    }

    deinit {
        engine.stop()
        if let state {
            state.pointee.releaseMemory()
            state.deinitialize(count: 1)
            state.deallocate()
        }
    }

    /// Applies an equalizer setting: the coefficients are computed here and the render thread fades to them over
    /// 20 ms. Never waits, at any call rate; the last setting always wins (`EqualizerExchange`).
    func setEqualizer(gains: [Float], preamp: Float) {
        equalizerGains = gains
        equalizerPreamp = preamp
        let table = EqualizerTable(gains: gains, preamp: preamp, sampleRate: sampleRate)
        guard table != equalizerTable else { return }  // already applied, or already on its way
        equalizerTable = table
        equalizer.publish(table)
    }

    /// The equalizer leaves the signal alone (once the fade to it has ended).
    var isEqualizerBypassed: Bool { equalizerTable.isBypass }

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
            old.pointee.releaseMemory()
            old.deinitialize(count: 1)
            old.deallocate()
            state = nil
        }
        sampleRate = newRate
        // The new state starts on the current setting, computed for the new rate, with no fade; a table still
        // waiting was computed for the old rate.
        equalizerTable = EqualizerTable(gains: equalizerGains, preamp: equalizerPreamp, sampleRate: newRate)
        equalizer.discardPending()
        let newState = UnsafeMutablePointer<RenderState>.allocate(capacity: 1)
        newState.initialize(to: RenderState(
            sampleRate: newRate, ring: ring, mailbox: mailbox, exchange: exchange, controls: controls,
            equalizer: equalizer, equalizerTable: equalizerTable, analog: analog,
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
        // Always mixer bus 0, the one the old node left free.
        engine.connect(node, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: Self.format(newRate))
        sourceNode = node
    }

    /// Non-interleaved stereo Float32.
    static func format(_ sampleRate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
    }
}
