/// Draws whose mapping from a generator's words to a value is part of this package's contract.
///
/// The standard library's `Int.random(in:using:)` and `Double.random(in:using:)` accept any
/// `RandomNumberGenerator`, but neither documents how it turns the generator's 64-bit words into
/// a value, so the same seed is not promised to give the same draw on another toolchain. The
/// generators here are pinned to published references; these two draws extend the same promise
/// one step further, to the values built from their output.
///
/// Both are extensions on `RandomNumberGenerator`, so they work with ``SplitMix64``,
/// ``Xoshiro256StarStar``, or any other conforming generator, and the draw is a function of that
/// generator's words and of nothing else. Like the generators, the sequence they produce is the
/// API: changing which word a draw consumes, or how it is reduced, is a breaking change.
///
/// ## Example
///
/// ```swift
/// var rng = Xoshiro256StarStar(seed: 42)
/// let digit: UInt64 = rng.uniform(below: 10)   // identical on every platform and toolchain
/// let u: Double = rng.unitInterval()           // in [0, 1), identical everywhere
/// ```
extension RandomNumberGenerator {

    /// An integer uniform on `0..<bound`, by rejection sampling on raw 64-bit words.
    ///
    /// The algorithm is fixed, and is the reason this exists:
    ///
    /// 1. Let `threshold = 2^64 mod bound`.
    /// 2. Draw a word `x` from `next()`. If `x < threshold`, discard it and draw again.
    /// 3. Return `x % bound`.
    ///
    /// The words that survive step 2 number a whole multiple of `bound`, so each result is equally
    /// likely: there is no modulo bias. A word is rejected with probability under one half whatever
    /// the bound, so the loop takes fewer than two draws on average, and a power-of-two bound
    /// (including 1) has `threshold == 0` and never rejects. Exactly one word is consumed per
    /// accepted draw, even for a bound of 1, so the position in the stream does not depend on the
    /// bound's value except through rejections.
    ///
    /// - Parameter bound: The exclusive upper limit. Must be greater than zero.
    /// - Returns: A value in `0..<bound`.
    ///
    /// - Precondition: `bound > 0`. An empty range has no value to return, and a plausible
    ///   substitute such as 0 would be silently out of range; this traps, as the standard library
    ///   does for an empty range.
    public mutating func uniform(below bound: UInt64) -> UInt64 {
        precondition(bound > 0, "uniform(below:) needs a positive bound; 0..<0 is empty")
        // 2^64 mod bound, computed without overflow as (2^64 - bound) mod bound.
        let threshold: UInt64 = (0 &- bound) % bound
        var word: UInt64 = next()
        while word < threshold {
            word = next()
        }
        return word % bound
    }

    /// An integer uniform on `0..<bound`, by the same rejection rule as ``uniform(below:)-(UInt64)``.
    ///
    /// The result equals the `UInt64` draw for the same bound, so the two overloads consume the
    /// same words and give the same values.
    ///
    /// - Parameter bound: The exclusive upper limit. Must be greater than zero.
    /// - Returns: A value in `0..<bound`.
    ///
    /// - Precondition: `bound > 0`. Zero and negative bounds describe an empty range and trap
    ///   rather than return an out-of-range value.
    public mutating func uniform(below bound: Int) -> Int {
        precondition(bound > 0, "uniform(below:) needs a positive bound; 0..<\(bound) is empty")
        let drawn: UInt64 = uniform(below: UInt64(bound))
        return Int(drawn)
    }

    /// A `Double` uniform on `[0, 1)`, built from the top 53 bits of one 64-bit word.
    ///
    /// The construction is fixed: draw one word `x` from `next()` and return
    /// `Double(x >> 11) * 2^-53`. Fifty-three bits is the width of a `Double`'s significand, so
    /// every result is exactly representable and the multiplication by a power of two is exact.
    /// The results are the multiples of 2^-53 in `[0, 1)`: a zero word gives `0`, an all-ones
    /// word gives `1 - 2^-53`, and `1` itself is never returned. The low 11 bits of the word are
    /// discarded, as they are the weakest bits of some generators. Exactly one word is consumed.
    ///
    /// - Returns: A value in `[0, 1)`.
    public mutating func unitInterval() -> Double {
        let significand: UInt64 = next() >> 11
        return Double(significand) * 0x1p-53
    }
}
