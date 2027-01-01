# The link to the television (ADR 0070)

The phone plays; the television repeats. One TCP connection on the home network carries the finished sound one way and a few numbers
back. This is version 1, the one of the trial (slice 11.2): it is enough to measure, and it is meant to grow into the product's link
without breaking.

## Finding each other
- The television listens on TCP port **47800** and announces the service `_sonance-tv._tcp` (`NsdManager`), name "Sonance TV".
- The phone looks for that service (`NWBrowser`) and connects out (`NWConnection`, TCP, no delay). Info.plist:
  `NSLocalNetworkUsageDescription`, `NSBonjourServices` = `_sonance-tv._tcp`. No entitlement.
- If the announcement is not seen, the television shows its address and the phone takes it typed in.
- One phone at a time: a new connection replaces the old one.

## Frames
Every message is a header of 8 bytes and a payload. All numbers are little-endian.

| Offset | Size | Field |
|---|---|---|
| 0 | 2 | magic `53 4E` ("SN") |
| 2 | 1 | type |
| 3 | 1 | flags, 0 |
| 4 | 4 | length of the payload in bytes, at most 4 194 304 |

A wrong magic or a longer payload closes the connection. An unknown type is skipped by its length.

## Messages
| Type | Name | Way | Payload |
|---|---|---|---|
| 1 | hello | phone → TV | version u16 (1) · sample rate u32 · channels u8 (2) · format u8 (1 = signed 16 bit, interleaved) |
| 2 | welcome | TV → phone | version u16 · Android API level u16 · target buffer in ms u16 · u16 zero · the model's name, UTF-8 |
| 3 | audio | phone → TV | first frame u64 · samples (the rest; a multiple of 4 bytes) |
| 4 | state | phone → TV | frame u64 · angle f32 (degrees, 0 up to 360) · turn f32 (degrees a second, 0 when still) · flags u8 (bit 0 = playing) · 3 zero bytes |
| 5 | art | phone → TV | a PNG, square: the record as the phone drew it |
| 6 | ping | phone → TV | id u32 · the phone's clock u64 (ns) |
| 7 | pong | TV → phone | id u32 · the phone's clock as received u64 · the television's clock u64 (ns, monotonic) |
| 8 | stats | TV → phone | the television's clock u64 · played frame u64 · buffered frames u32 · underruns u32 · dropped frames u32 · inserted frames u32 · frames a second x 10 u16 · u16 zero |
| 9 | key | TV → phone | 1 = play or pause, 2 = next, 3 = previous |

- **A stream** starts with `hello` and counts its frames from 0. A second `hello` on the same connection starts a new stream (the sample
  rate changed): the television forgets what it holds.
- **audio:** `first frame` is the index of the first frame of the message. A gap between messages is silence that was never sent (the
  phone was paused); frames the phone had to throw away are a gap too.
- **state** is true at `frame`: the television applies it when that frame sounds, and until the next one it turns the record on at `turn`.
  About 20 a second while the music plays, one when it stops.
- **stats**, once a second: `played frame` is the frame of the stream at the loudspeaker at `the television's clock`, as the system
  reports it (`AudioTrack.getTimestamp`), or all ones when it is not known. `underruns` counts the times the sound ran out while the last
  `state` said "playing".
- **ping / pong**, once a second, give the distance between the two clocks: the television's clock at the phone's time `t` is
  `t + (pong's television clock - (sent + received) / 2)`.

## The delay
What matters is how much later than the phone the television sounds. The phone knows at which of its own times each frame would have
reached its own output; the television says which frame is at its loudspeaker and when, on its clock; the pings turn one clock into the
other. The difference is the delay, and the phone writes it in its log with the television's numbers. What the television does after
its HDMI output (its own picture and sound processing) is not in the number: that part is judged by ear.

## The television's side of the sound
The received samples wait in a ring; playback starts when the ring holds the target (150 ms to begin with) and the system's track is fed
from it. The two clocks drift apart by a few frames a second: when the ring stays above or below the target for long, the television
drops or repeats a few frames at a time and counts them.

## Test vectors
The same bytes are checked by the Swift tests (`TVLinkTests`) and by the Kotlin ones (`WireTest`).

| Message | Fields | Bytes |
|---|---|---|
| hello | version 1, 48 000 Hz, 2 channels, format 1 | `534e010008000000010080bb00000201` |
| welcome | version 1, API 25, 150 ms, "AFTMM" | `534e02000d00000001001900960000004146544d4d` |
| audio | first frame 96 000; samples 0, -1, 32767, -32768 | `534e03001000000000770100000000000000ffffff7f0080` |
| state | frame 96 000, angle 123.5, turn 200, playing | `534e04001400000000770100000000000000f7420000484301000000` |
| ping | id 7, clock 1 234 567 890 123 | `534e06000c00000007000000cb04fb711f010000` |
| pong | id 7, phone 1 234 567 890 123, television 987 654 321 000 | `534e07001400000007000000cb04fb711f01000068f3c8f4e5000000` |
| stats | clock 987 654 321 000, played 91 200, buffered 7 200, underruns 0, dropped 48, inserted 96, 59.8 frames a second | `534e08002400000068f3c8f4e50000004064010000000000201c000000000000300000006000000056020000` |
| key | next | `534e09000100000002` |
