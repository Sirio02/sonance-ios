// The render loop with the crossfade in play (ADR 0040): setting above 0, or a fade behind the current track.
// Same real-time rules as RenderState.swift (the file header there). What a boundary means is `CrossfadeDeck`'s
// business, what can be heard is the kernel's; here they meet the published tables.

import SonanceCore
import SonanceDSP
import Synchronization

extension RenderState {
    /// Tells the deck about jumps completed and loads applied since the last call. True when there were any.
    @discardableResult
    mutating func noteLandings() -> Bool {
        // REAL-TIME: one comparison.
        let landings: UInt64 = kernel.landings
        if landings == landingsSeen { return false }
        landingsSeen = landings
        deck.landed(&kernel)
        return true
    }

    /// Renders `frames` frames, equalizer and limiter included, and returns the generation of the table it ended
    /// with: the one to acknowledge.
    ///
    /// A fade whose other track is not in the new table any more (the queue changed) goes on with the table the last
    /// callback acknowledged, which is still whole: the feeder writes neither it nor the slots it names until the new
    /// one is acknowledged. The voice fades out in `declickFrames`, then the new table is used. So the render thread
    /// never reads a slot that the table in use does not name, and nothing is cut.
    mutating func renderCrossfading(
        left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frames: Int, seconds: Double,
        generation: UInt64, table: FeedTable
    ) -> UInt64 {
        // REAL-TIME: value types, pointer arithmetic and atomics; at most `maximumPasses` passes.
        let maximumPasses = 96
        let boundedPasses = 64
        // What a window must hold beyond the zone for the kernel's edge fade to stay out of it.
        let margin: Int = Int(kernel.config.edgeFadeFrames) + reach + 2
        var inUse: FeedTable = table
        var used: UInt64 = generation

        if deck.phase != .idle {
            let last: UInt64 = tableGeneration
            let older: (whole: Bool, table: FeedTable) = exchange._withUnsafeGuaranteedRef { exchange in
                // Not whole only after a forced acknowledgement, that is, the engine was stopped in between (and it
                // starts again from silence).
                let acknowledged: UInt64 = exchange.acknowledged.load(ordering: .relaxed)
                return (acknowledged == last && generation &- last <= 1, exchange.table(last))
            }
            if deck.isArmed && !table.supports(deck.link, timeline: kernel.platter.timeline, margin: margin) {
                deck.abandon(audible: older.whole)
            }
            if deck.phase == .releasing {
                if older.whole {
                    inUse = older.table
                    used = last
                } else {
                    deck.cancelRelease()
                }
            }
        }

        var done = 0
        var passes = 0
        while done < frames && passes < maximumPasses {
            passes += 1
            let timeline: UInt64 = kernel.platter.timeline
            let before: Double = kernel.platter.playhead
            let plan: RenderPlan = inUse.plan(
                timeline: timeline, position: before, addressing: addressing, reach: reach,
                crossesBack: deck.arrival != .byHand || seconds <= 0)
            let upcoming: CrossfadeLink? = inUse.fade(from: plan.entry, to: plan.next, seconds: seconds)
            // The limiter needs 50 ms to come in: the distance the motor covers in that time.
            let lead: Double = 0.05 * max(1, kernel.platter.config.pitch)
            var stretch: CrossfadeStretch = deck.stretch(
                position: before, jumping: kernel.platter.pendingJump, upcoming: upcoming, leadSeconds: lead,
                lower: plan.lowerBoundary, upper: plan.upperBoundary)
            if passes > boundedPasses {
                // A pathological queue or motion: the rest in one go. The gains still follow the position.
                stretch.lower = -Double.infinity
                stretch.upper = Double.infinity
            }

            let remaining: Int = frames - done
            let leftStart: UnsafeMutablePointer<Float> = left + done
            let leftPart = UnsafeMutableBufferPointer<Float>(start: leftStart, count: remaining)
            var rightStart: UnsafeMutablePointer<Float>?
            var rightPart: UnsafeMutableBufferPointer<Float>?
            if let right {
                rightStart = right + done
                rightPart = UnsafeMutableBufferPointer<Float>(start: right + done, count: remaining)
            }
            let rendered: Int
            if deck.phase == .idle {
                rendered = kernel.render(
                    window: plan.window, left: leftPart, right: rightPart, frameCount: remaining,
                    lowerBoundary: stretch.lower, upperBoundary: stretch.upper)
            } else {
                let link: CrossfadeLink = deck.link
                let platterIsIncoming: Bool = timeline == link.incoming
                let window: PCMWindow = inUse.voiceWindow(
                    link, incoming: !platterIsIncoming, margin: margin, addressing: addressing)
                let voice = CrossfadeVoice(
                    window: window, geometry: link.geometry, platterIsIncoming: platterIsIncoming,
                    isReleasing: deck.phase == .releasing)
                rendered = kernel.render(
                    window: plan.window, partner: voice, left: leftPart, right: rightPart, frameCount: remaining,
                    lowerBoundary: stretch.lower, upperBoundary: stretch.upper)
            }
            if rendered > 0 {
                output.process(
                    left: leftStart, right: rightStart, frameCount: rendered, crossfadeOn: stretch.limiterOn,
                    rate: kernel.platter.rate)
            }
            done += rendered

            if noteLandings() {
                // One voice from here on, wherever the platter is now: the next pass picks its window.
                inUse = table
                used = generation
                continue
            }

            let position: Double = kernel.platter.playhead
            if deck.phase == .idle {
                let forward: Bool = position >= plan.upperBoundary
                if forward || position < plan.lowerBoundary {
                    if done >= frames { break }  // the next callback crosses, with its own table
                    crossGaplessly(plan, forward: forward)
                    continue
                }
            }

            let entrance: CrossfadeEntrance = deck.advance(&kernel, from: before, upcoming: upcoming)
            if deck.phase == .idle && used != generation {
                inUse = table
                used = generation
            }
            if entrance == .none { continue }
            var wanted: CrossfadeLink = deck.arrivalLink
            if entrance == .start, let upcoming { wanted = upcoming }
            if inUse.supports(wanted, timeline: kernel.platter.timeline, margin: margin) {
                deck.arm(wanted, at: entrance, &kernel)
            } else if entrance == .start {
                deck.skip()
            }
        }

        while done < frames {
            left[done] = 0
            if let right { right[done] = 0 }
            done += 1
        }
        return used
    }

    /// The gapless boundary (platter-dsp.md section 11), as in `render`.
    private mutating func crossGaplessly(_ plan: RenderPlan, forward: Bool) {
        // REAL-TIME: one `rebase`.
        if forward {
            kernel.rebase(
                origin: Double(plan.entry.frameCount), timeline: plan.next.id, sourceSampleRate: plan.next.sampleRate)
        } else {
            let k: Double = plan.previous.sampleRate / plan.entry.sampleRate
            kernel.rebase(
                origin: -Double(plan.previous.frameCount) / k, timeline: plan.previous.id,
                sourceSampleRate: plan.previous.sampleRate)
        }
        deck.crossedGaplessly(forward: forward)
    }
}
