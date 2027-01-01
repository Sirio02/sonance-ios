import SonanceCore
import SonanceFixtures
import XCTest

/// Fails once per field that differs between `actual` and `expected` (gain tolerance, artwork by bytes).
func assertTags(
    _ actual: TagSet,
    _ expected: TagSet,
    _ label: String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    for field in TagField.allCases {
        XCTAssertTrue(
            field.matches(actual, expected: expected),
            "\(label) field \(field.rawValue)",
            file: file,
            line: line)
    }
}

/// Deterministic xorshift64* generator (same sequence on every platform).
struct TestRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }

    /// Uniform-ish value in `0 ..< bound` (bound > 0).
    mutating func below(_ bound: Int) -> Int {
        guard bound > 0 else { return 0 }
        return Int(next() % UInt64(bound))
    }

    mutating func byte() -> UInt8 {
        UInt8(truncatingIfNeeded: next() >> 32)
    }
}

func asciiBytes(_ text: String) -> [UInt8] {
    Array(text.utf8)
}

func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
    guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
    var start = 0
    while start + needle.count <= haystack.count {
        if haystack[start] == needle[0] {
            var matches = true
            var offset = 1
            while offset < needle.count {
                if haystack[start + offset] != needle[offset] {
                    matches = false
                    break
                }
                offset += 1
            }
            if matches { return start }
        }
        start += 1
    }
    return nil
}

func readU32BE(_ bytes: [UInt8], at index: Int) -> Int? {
    guard index >= 0, index + 4 <= bytes.count else { return nil }
    return (Int(bytes[index]) << 24) | (Int(bytes[index + 1]) << 16) | (Int(bytes[index + 2]) << 8)
        | Int(bytes[index + 3])
}

func readU64BE(_ bytes: [UInt8], at index: Int) -> Int? {
    guard index >= 0, index + 8 <= bytes.count else { return nil }
    var value = 0
    for offset in 0 ..< 8 { value = (value << 8) | Int(bytes[index + offset]) }
    return value
}
