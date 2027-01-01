// Everything the `AVAudioSourceNode` render block touches, in one value type kept in memory that is
// allocated once (ADR 0016, platter-dsp.md section 8: "keep the kernel in an UnsafeMutablePointer
// and capture ring and mailbox once").
//
// REAL-TIME RULES for this file: no allocation, no locks, no Objective-C messaging, no reference
// counting, no existentials, no print. Class instances are held as `Unmanaged` and used only inside
// `_withUnsafeGuaranteedRef` (their owner, `AudioGraph`, outlives every callback). The Release
// codegen check (ADR 0020 C2, ADR 0023) found that `unowned(unsafe)` still emitted a retain/release
// pair around each use, and that `UnsafeMutableAudioBufferListPointer` is not inlined (metadata
// accessor, `_read` coroutine): both are gone from this file.

import AudioToolbox
import Darwin
import SonanceCore
import SonanceDSP
import Synchronization

struct RenderState {
    var kernel: ScratchKernel
    let ring: Unmanaged<ScratchCommandRing>
    let mailbox: Unmanaged<PlatterStateMailbox>
    let exchange: Unmanaged<FeedExchange>
    /// Takes the finished sound out of the callback while a capture is on (ADR 0070).
    let capture: Unmanaged<CaptureRing>
    let controls: Unmanaged<EngineControls>
    /// The two latency histograms of `controls`, held directly so that the callback does not load
    /// a class reference out of another class (no retain/release).
    let drainLatency: Unmanaged<LatencyHistogram>
    let presentLatency: Unmanaged<LatencyHistogram>
    /// Byte offset of `AudioBufferList.mBuffers`, computed once on the main thread (no key path on
    /// the audio thread).
    let buffersOffset: Int
    let addressing: SlotAddressing
    /// `VariableRateReader.reach`, copied at init so that the callback never touches a static.
    let reach: Int
    let outputSampleRate: Double
    /// Seconds per `mach_absolute_time` tick, measured once on the main thread.
    let secondsPerTick: Double
    /// Equalizer, "Analogico" and limiter, between the kernel and the gate (ADR 0040, 0067).
    var output: OutputStage
    /// The crossfade: what is armed and how the current track was entered (ADR 0040).
    var deck: CrossfadeDeck
    /// `kernel.landings` as the deck knows it.
    var landingsSeen: UInt64
    /// The table the last callback ended with (the one it acknowledged).
    var tableGeneration: UInt64
    /// Gate ramp per frame (about 20 ms from closed to open).
    let gateStep: Float
    /// Current gate gain; exactly 1 or 0 at rest, so that the open gate is bit-transparent.
    var gate: Float

    init(
        sampleRate: Double, ring: ScratchCommandRing, mailbox: PlatterStateMailbox, exchange: FeedExchange,
        controls: EngineControls, equalizer: EqualizerExchange, equalizerTable: EqualizerTable,
        analog: AnalogSwitch, capture: CaptureRing, secondsPerTick: Double, carrying previous: PlatterConfig? = nil,
        kernelConfig: ScratchKernelConfig = ScratchKernelConfig()
    ) {
        // A rebuild for a new rate keeps the deck settings (pitch, RPM, slip, motor and release
        // times) the previous render state had applied; only the rates change.
        var platter = previous ?? PlatterConfig()
        platter.outputSampleRate = sampleRate
        platter.sourceSampleRate = sampleRate
        kernel = ScratchKernel(platter: PlatterModel(config: platter), config: kernelConfig)
        self.ring = Unmanaged.passUnretained(ring)
        self.mailbox = Unmanaged.passUnretained(mailbox)
        self.exchange = Unmanaged.passUnretained(exchange)
        self.capture = Unmanaged.passUnretained(capture)
        self.controls = Unmanaged.passUnretained(controls)
        drainLatency = Unmanaged.passUnretained(controls.drainLatency)
        presentLatency = Unmanaged.passUnretained(controls.presentLatency)
        buffersOffset = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers) ?? 8
        addressing = exchange.pool.addressing
        reach = VariableRateReader.reach
        outputSampleRate = sampleRate
        self.secondsPerTick = secondsPerTick
        output = OutputStage(exchange: equalizer, table: equalizerTable, analog: analog, sampleRate: sampleRate)
        deck = CrossfadeDeck()
        landingsSeen = 0
        tableGeneration = 0
        gateStep = Float(1 / (0.02 * sampleRate))
        gate = 0
    }

    /// Main thread: frees what this value allocated. Once, before it is deinitialized, with no callback running.
    func releaseMemory() {
        output.destroy()
    }

    /// The render callback. `bufferList` is non-interleaved Float32, one buffer per channel.
    /// `hostTime` is the buffer's `mHostTime`; `hostTimeValid` is false when the timestamp does not
    /// carry one (offline manual rendering), and then no `present` latency is recorded.
    mutating func render(
        frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>, hostTime: UInt64,
        hostTimeValid: Bool
    ) {
        let startTicks = mach_absolute_time()
        // `AudioBufferList` by pointer arithmetic (see the file header).
        let bufferCount = Int(bufferList.pointee.mNumberBuffers)
        let buffers = (UnsafeMutableRawPointer(bufferList) + buffersOffset).assumingMemoryBound(to: AudioBuffer.self)
        guard bufferCount > 0, let leftRaw = buffers[0].mData else { return }
        let left = leftRaw.assumingMemoryBound(to: Float.self)
        var right: UnsafeMutablePointer<Float>?
        if bufferCount > 1, let rightRaw = buffers[1].mData {
            right = rightRaw.assumingMemoryBound(to: Float.self)
        }
        var frames = frameCount
        let declared = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
        if declared > 0 && declared < frames { frames = declared }

        // 1. The table the feeder published last (acquire pairs with its releasing store).
        let (generation, table) = exchange._withUnsafeGuaranteedRef { exchange in
            let generation = exchange.published.load(ordering: .acquiring)
            return (generation, exchange.table(generation))
        }

        // 2. Commands from the main thread act on the first frame of this callback.
        //    The touch-batch markers it consumed are the ADR 0007 latency samples (step 8).
        ring._withUnsafeGuaranteedRef { kernel.drain($0) }
        noteLandings()  // a load sets the position at once
        let touchBatches = kernel.drainedTouchBatches.total
        // Scratch window: the record is not plainly coupled to the motor (hand, release, flick).
        var scratchWindow = touchBatches > 0 || kernel.platter.mode != .coupled
        // Acquire pairs with the releasing stores of `EngineControls.setGate`; the snap is read
        // (and consumed) before the target so a snap always comes with its own target.
        let (snap, gateTarget): (UInt8, Float) = controls._withUnsafeGuaranteedRef { controls in
            let snap = controls.gateSnap.exchange(GateSnap.none.rawValue, ordering: .acquiring)
            return (snap, controls.gateOpen.load(ordering: .acquiring) ? 1 : 0)
        }
        if snap == GateSnap.toTarget.rawValue {
            gate = gateTarget
        } else if snap == GateSnap.fromSilence.rawValue {
            gate = 0
        }

        // 3. Render, crossing track boundaries at the exact frame (platter-dsp.md section 11). With the crossfade
        //    off and no fade behind the current track, this loop is the whole story; otherwise
        //    `renderCrossfading` does the same with two voices, equalizer and limiter included.
        let crossfade: Double = exchange._withUnsafeGuaranteedRef { $0.crossfadeSeconds }
        let fading: Bool = crossfade > 0 || deck.isEngaged
        var usedGeneration: UInt64 = generation
        var done = 0
        if fading {
            usedGeneration = renderCrossfading(
                left: left, right: right, frames: frames, seconds: crossfade, generation: generation, table: table)
            done = frames
        }
        var passes = 0
        while done < frames {
            passes += 1
            let plan = table.plan(
                timeline: kernel.platter.timeline, position: kernel.platter.playhead,
                addressing: addressing, reach: reach)
            let remaining = frames - done
            let leftPart = UnsafeMutableBufferPointer(start: left + done, count: remaining)
            var rightPart: UnsafeMutableBufferPointer<Float>?
            if let right { rightPart = UnsafeMutableBufferPointer(start: right + done, count: remaining) }
            // A pathological queue (tracks shorter than a few frames) cannot loop forever.
            let bounded = passes <= 8
            let rendered = kernel.render(
                window: plan.window, left: leftPart, right: rightPart, frameCount: remaining,
                lowerBoundary: bounded ? plan.lowerBoundary : -Double.infinity,
                upperBoundary: bounded ? plan.upperBoundary : Double.infinity)
            done += rendered
            noteLandings()
            if done >= frames || passes > 16 { break }
            // A jump into another timeline completed: the next pass picks its window. (Its
            // coordinates must not be compared with this plan's boundaries.)
            if kernel.platter.timeline != plan.entry.id { continue }
            let position = kernel.platter.playhead
            if position >= plan.upperBoundary {
                kernel.rebase(
                    origin: Double(plan.entry.frameCount), timeline: plan.next.id,
                    sourceSampleRate: plan.next.sampleRate)
                deck.crossedGaplessly(forward: true)
            } else if position < plan.lowerBoundary {
                // p (current) -> previousFrames + p * k, with k = previousRate / currentRate.
                let k = plan.previous.sampleRate / plan.entry.sampleRate
                kernel.rebase(
                    origin: -Double(plan.previous.frameCount) / k, timeline: plan.previous.id,
                    sourceSampleRate: plan.previous.sampleRate)
                deck.crossedGaplessly(forward: false)
            }
        }
        while done < frames {
            left[done] = 0
            if let right { right[done] = 0 }
            done += 1
        }

        // 4. Equalizer, "Analogico", limiter (ADR 0040, 0067). EQ flat, no "Analogico" and no fade running: the samples are
        //    not touched.
        if !fading {
            output.process(
                left: left, right: right, frameCount: frames, crossfadeOn: false, rate: kernel.platter.rate)
        }
        let limiter = output.takeLimiterActivity()

        // 5. Output gate (anti-click fade on start / stop, SPEC 8). At rest it is exactly 1 (no-op,
        //    bit-transparent) or exactly 0.
        if gate != gateTarget {
            var i = 0
            while i < frames {
                if gate < gateTarget {
                    gate = min(gateTarget, gate + gateStep)
                } else {
                    gate = max(gateTarget, gate - gateStep)
                }
                left[i] *= gate
                if let right { right[i] *= gate }
                i += 1
            }
        } else if gate == 0 {
            var i = 0
            while i < frames {
                left[i] = 0
                if let right { right[i] = 0 }
                i += 1
            }
        }

        // 5b. The finished sound, for whoever listens elsewhere (ADR 0070): copied, then silenced here if asked to. Off: one
        //     atomic load.
        let captureTime: UInt64 = hostTimeValid ? hostTime : 0
        capture._withUnsafeGuaranteedRef {
            $0.capture(left: left, right: right, frameCount: frames, hostTime: captureTime)
        }

        if kernel.platter.mode != .coupled { scratchWindow = true }

        // 6. Publish the platter state and release the table.
        // The snapshot is the state after the last frame of this quantum: it applies to the next
        // frame, which reaches the output one buffer after `hostTime` (the time of this buffer's
        // first frame). ADR 0007 latency measurements depend on this.
        let snapshot = kernel.snapshot
        let starved = kernel.starvedFrames
        let needed: CrossfadeLink = deck.neededLink
        let fades: CrossfadeCounts = deck.takeCounts()
        tableGeneration = usedGeneration
        let publishTime = Double(hostTime) * secondsPerTick + Double(frames) / outputSampleRate
        mailbox._withUnsafeGuaranteedRef { $0.publish(snapshot, hostTime: publishTime, starvedFrames: starved) }
        exchange._withUnsafeGuaranteedRef { exchange in
            exchange.noteFade(needed)
            exchange.acknowledged.store(usedGeneration, ordering: .releasing)
        }

        // 7. Diagnostics (S0.2 device criterion).
        let elapsed = mach_absolute_time() &- startTicks
        let late = Double(elapsed) * secondsPerTick > Double(frames) / outputSampleRate
        controls._withUnsafeGuaranteedRef { controls in
            _ = controls.callbacks.wrappingAdd(1, ordering: .relaxed)
            controls.lastFrames.store(UInt64(frames), ordering: .relaxed)
            if elapsed > controls.maximumTicks.load(ordering: .relaxed) {
                controls.maximumTicks.store(elapsed, ordering: .relaxed)
                controls.framesAtMaximum.store(UInt64(frames), ordering: .relaxed)
            }
            if late { _ = controls.lateCallbacks.wrappingAdd(1, ordering: .relaxed) }
            if limiter.limitedFrames > 0 {
                _ = controls.limitedFrames.wrappingAdd(UInt64(limiter.limitedFrames), ordering: .relaxed)
            }
            if limiter.minimumGain < Double(bitPattern: controls.minimumLimiterGainBits.load(ordering: .relaxed)) {
                controls.minimumLimiterGainBits.store(limiter.minimumGain.bitPattern, ordering: .relaxed)
            }
            if fades.completed > 0 { _ = controls.fadesCompleted.wrappingAdd(fades.completed, ordering: .relaxed) }
            if fades.skipped > 0 { _ = controls.fadesSkipped.wrappingAdd(fades.skipped, ordering: .relaxed) }
            if fades.abandoned > 0 { _ = controls.fadesAbandoned.wrappingAdd(fades.abandoned, ordering: .relaxed) }
        }

        // 8. S0.3a: one latency sample per delivered touch batch (ADR 0007), i.e. per marker drained
        //    by this callback, and the scratch-path cost. Up to 8 markers are stored per drain (the
        //    oldest, largest latencies); the rest are counted. `UITouch.timestamp` is seconds of
        //    system uptime, the clock of `mach_absolute_time` (NOT CONFIRMED by Apple text:
        //    `negativeCount == 0` and a few-ms `drain` confirm it).
        if touchBatches > 0 {
            let overflow = kernel.drainedTouchBatches.overflow
            controls._withUnsafeGuaranteedRef { controls in
                _ = controls.touchBatches.wrappingAdd(UInt64(touchBatches), ordering: .relaxed)
                if overflow > 0 {
                    _ = controls.touchBatchOverflow.wrappingAdd(UInt64(overflow), ordering: .relaxed)
                }
            }
            let drainTime = Double(startTicks) * secondsPerTick
            let presentTime = Double(hostTime) * secondsPerTick
            let stored = kernel.drainedTouchBatches.count
            var index = 0
            while index < stored {
                let timestamp = kernel.drainedTouchBatches[index]
                drainLatency._withUnsafeGuaranteedRef { $0.record(drainTime - timestamp) }
                if hostTimeValid { presentLatency._withUnsafeGuaranteedRef { $0.record(presentTime - timestamp) } }
                index += 1
            }
        }
        if scratchWindow {
            controls._withUnsafeGuaranteedRef { controls in
                _ = controls.scratchCallbacks.wrappingAdd(1, ordering: .relaxed)
                if elapsed > controls.scratchMaximumTicks.load(ordering: .relaxed) {
                    controls.scratchMaximumTicks.store(elapsed, ordering: .relaxed)
                    controls.scratchFramesAtMaximum.store(UInt64(frames), ordering: .relaxed)
                }
            }
        }
    }
}

/// Lets the render block capture the state pointer under Swift 6 strict concurrency. The pointee is
/// touched only by the render thread (and by the main thread while the engine is stopped).
struct RenderStatePointer: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<RenderState>
}

/// The render entry point under a fixed symbol name, so that the Release codegen check
/// (`tools/ci/Test-RenderCodegen.ps1`, ADR 0023) finds it in the device binary and walks every call
/// it reaches. `@inline(never)` keeps it a real function; the render block calls only this.
@inline(never) @_silgen_name("sonance_render_entry")
func sonanceRenderEntry(
    _ state: UnsafeMutablePointer<RenderState>, frameCount: Int,
    bufferList: UnsafeMutablePointer<AudioBufferList>, hostTime: UInt64, hostTimeValid: Bool
) {
    // REAL-TIME: forwards to `RenderState.render`; no retain/release/alloc (checked in CI).
    state.pointee.render(
        frameCount: frameCount, bufferList: bufferList, hostTime: hostTime, hostTimeValid: hostTimeValid)
}

/// Seconds per `mach_absolute_time` tick (main thread, once).
func hostSecondsPerTick() -> Double {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    guard timebase.denom != 0 else { return 1e-9 }
    return Double(timebase.numer) / Double(timebase.denom) * 1e-9
}
