import Testing
@testable import SwiftDeterminism

/// A generator that returns exactly the words it is given, so the rejection branch of a bounded
/// draw can be reached on purpose instead of waiting for a seed that happens to hit it.
private struct ScriptedGenerator: RandomNumberGenerator {
    private var words: [UInt64]
    private(set) var drawn = 0

    init(_ words: [UInt64]) { self.words = words }

    mutating func next() -> UInt64 {
        let word = words[drawn]
        drawn += 1
        return word
    }
}

/// The draws are specified here, not delegated to the standard library, because
/// `Int.random(in:using:)` and `Double.random(in:using:)` do not document how they turn a
/// generator's words into a value. Every literal below was computed by an independent
/// implementation of SplitMix64, xoshiro256** and FNV-1a written from their definitions and
/// importing no random module; none was copied from this package's output.
@Suite("Specified draws — bounded integer")
struct BoundedDrawTests {

    @Test("Xoshiro256StarStar seed 42, bound 10, is the pinned stream")
    func xoshiroBoundTen() {
        var rng = Xoshiro256StarStar(seed: 42)
        let values: [UInt64] = (0..<8).map { _ in rng.uniform(below: UInt64(10)) }
        #expect(values == [2, 2, 9, 3, 6, 4, 4, 7])
    }

    @Test("SplitMix64 seed 42, bound 10, is the pinned stream")
    func splitMixBoundTen() {
        var rng = SplitMix64(seed: 42)
        let values: [UInt64] = (0..<8).map { _ in rng.uniform(below: UInt64(10)) }
        #expect(values == [3, 1, 8, 4, 0, 2, 5, 8])
    }

    @Test("A bound that is not a power of two, pinned on both generators")
    func oddBound() {
        var xo = Xoshiro256StarStar(seed: 42)
        let fromXo: [UInt64] = (0..<5).map { _ in xo.uniform(below: UInt64(1_000_003)) }
        #expect(fromXo == [188_482, 382_586, 173_206, 314_354, 42_763])
        var sm = SplitMix64(seed: 42)
        let fromSm: [UInt64] = (0..<5).map { _ in sm.uniform(below: UInt64(1_000_003)) }
        #expect(fromSm == [791_898, 164_266, 771_887, 217_601, 918_603])
    }

    /// The stream a consumer of this package already committed: seed 20261209 under the label
    /// "exp" is `DeterministicContext.fixed(seed:).makeGenerator(for:)`. Its first word, modulo
    /// 10, is the first draw, which anyone can check by hand: 0xA853507CD2D86567 ends in 5.
    @Test("Reproduces the draws a downstream sweep committed, for the same seed and label")
    func matchesCommittedConsumerStream() {
        var raw = DeterministicContext.fixed(seed: 20_261_209).makeGenerator(for: "exp")
        let words: [UInt64] = [raw.next(), raw.next(), raw.next()]
        #expect(words == [0xA853_507C_D2D8_6567, 0x003B_709B_DA38_669D, 0x067C_6BC1_19B6_3555])

        var rng = DeterministicContext.fixed(seed: 20_261_209).makeGenerator(for: "exp")
        let digits: [UInt64] = (0..<8).map { _ in rng.uniform(below: UInt64(10)) }
        #expect(digits == [5, 9, 5, 1, 1, 6, 3, 1])
        let firstWord: UInt64 = 0xA853_507C_D2D8_6567
        let byHand: UInt64 = firstWord % 10
        #expect(digits[0] == byHand)

        // The same consumer draws an integer in 1...220 as 1 + below(220).
        var gamma = DeterministicContext.fixed(seed: 7).makeGenerator(for: "gamma")
        let integers: [Int] = (0..<4).map { _ in 1 + gamma.uniform(below: 220) }
        #expect(integers == [150, 199, 202, 93])
    }

    @Test("A word below 2^64 mod bound is discarded and the next word is used")
    func rejectionBranch() {
        // bound 10: threshold is 2^64 mod 10 = 6.
        var below = ScriptedGenerator([5, 0, 6, 99])
        let value: UInt64 = below.uniform(below: UInt64(10))
        // 5 and 0 are rejected; 6 is the first accepted word (at the threshold), and 6 % 10 = 6.
        #expect(value == 6)
        #expect(below.drawn == 3)
    }

    @Test("A word just below the threshold is rejected and one at it is accepted")
    func thresholdEdge() {
        // bound 2^63 + 5: 2^64 mod bound = 2^64 - bound = 2^63 - 5.
        let bound: UInt64 = (1 << 63) + 5
        let threshold: UInt64 = (1 << 63) - 5
        var rejected = ScriptedGenerator([threshold - 1, threshold])
        let value: UInt64 = rejected.uniform(below: bound)
        #expect(rejected.drawn == 2)
        #expect(value == threshold)   // threshold < bound, so the remainder is the word itself

        var accepted = ScriptedGenerator([threshold])
        let direct: UInt64 = accepted.uniform(below: bound)
        #expect(accepted.drawn == 1)
        #expect(direct == threshold)
    }

    @Test("A bound above 2^63 accepts the largest word and stays below the bound")
    func boundAboveHalfRange() {
        let bound: UInt64 = (1 << 63) + 5
        var rng = ScriptedGenerator([UInt64.max])
        let value: UInt64 = rng.uniform(below: bound)
        let expected: UInt64 = (1 << 63) - 6      // (2^64 - 1) - bound
        #expect(value == expected)
        var xo = Xoshiro256StarStar(seed: 42)
        let pinned: [UInt64] = (0..<4).map { _ in xo.uniform(below: bound) }
        #expect(pinned == [3_321_214_725_393_783_196, 7_834_202_072_327_348_380,
                           9_072_180_941_210_541_663, 4_975_814_793_210_974_771])
        #expect(pinned.allSatisfy { $0 < bound })
    }

    @Test("A bound of 1 is always 0 and still consumes one word")
    func boundOne() {
        var rng = ScriptedGenerator([UInt64.max, 12_345])
        let first: UInt64 = rng.uniform(below: UInt64(1))
        let second: UInt64 = rng.uniform(below: UInt64(1))
        #expect(first == 0)
        #expect(second == 0)
        #expect(rng.drawn == 2)
    }

    @Test("A power-of-two bound never rejects and takes the low bits")
    func powerOfTwoBound() {
        var rng = ScriptedGenerator([0, UInt64.max, 0x1234_5678_9ABC_DEF5])
        let values: [UInt64] = (0..<3).map { _ in rng.uniform(below: UInt64(8)) }
        #expect(values == [0, 7, 5])
        #expect(rng.drawn == 3)
    }

    @Test("The Int overload agrees with the UInt64 one")
    func intOverload() {
        var unsigned = Xoshiro256StarStar(seed: 42)
        var signed = Xoshiro256StarStar(seed: 42)
        for _ in 0..<50 {
            let expected: UInt64 = unsigned.uniform(below: UInt64(1_000_003))
            let actual: Int = signed.uniform(below: 1_000_003)
            #expect(UInt64(actual) == expected)
        }
        var edge = ScriptedGenerator([UInt64.max])
        let top: Int = edge.uniform(below: Int.max)
        #expect(top >= 0 && top < Int.max)
    }

    @Test("Every draw is below the bound")
    func alwaysBelow() {
        var rng = SplitMix64(seed: 2026)
        for bound in [1, 2, 3, 7, 10, 255, 1_000, 65_537] as [UInt64] {
            for _ in 0..<200 {
                let value: UInt64 = rng.uniform(below: bound)
                #expect(value < bound)
            }
        }
    }

    /// Uniformity is checked with a bound derived from the sample size, not a chosen one: with
    /// n draws over k buckets each count is Binomial(n, 1/k), standard deviation
    /// sqrt(n (1/k) (1 - 1/k)), so six standard deviations is a failure probability near 2e-9
    /// per bucket and the stream is fixed by its seed in any case.
    @Test("Draws over ten buckets are uniform within six standard deviations")
    func uniformity() {
        var rng = Xoshiro256StarStar(seed: 99)
        let draws = 100_000
        var counts = [Int](repeating: 0, count: 10)
        for _ in 0..<draws {
            let bucket: Int = rng.uniform(below: 10)
            counts[bucket] += 1
        }
        let mean: Double = Double(draws) / 10.0
        let variance: Double = Double(draws) * 0.1 * 0.9
        let limit: Double = 6.0 * variance.squareRoot()
        for count in counts {
            let deviation: Double = abs(Double(count) - mean)
            #expect(deviation < limit)
        }
    }
}

/// The bit patterns of some doubles. A reproducibility claim is a claim about bits, so streams are
/// compared as bit patterns, not with `==`, which would call a NaN unequal to itself.
private func bits(_ values: [Double]) -> [UInt64] {
    values.map { $0.bitPattern }
}

@Suite("Specified draws — unit interval")
struct UnitIntervalTests {

    @Test("Xoshiro256StarStar seed 42 is the pinned stream")
    func xoshiroPinned() {
        var rng = Xoshiro256StarStar(seed: 42)
        let values: [Double] = (0..<4).map { _ in rng.unitInterval() }
        let expected: [Double] = [0.08386297105988216, 0.3789802506626686,
                                  0.6800434110281394, 0.9246929453253876]
        #expect(bits(values) == bits(expected))
    }

    @Test("SplitMix64 seed 42 is the pinned stream")
    func splitMixPinned() {
        var rng = SplitMix64(seed: 42)
        let values: [Double] = (0..<4).map { _ in rng.unitInterval() }
        let expected: [Double] = [0.7415648787718233, 0.1599103928769201,
                                  0.27860113025513866, 0.34419071652363753]
        #expect(bits(values) == bits(expected))
    }

    @Test("The value is the top 53 bits of the word times 2^-53")
    func constructionIsTheTopFiftyThreeBits() {
        // 0xBDD732262FEB6E95 >> 11 = 6679422623415661, the first SplitMix64 word for seed 42.
        let word: UInt64 = 0xBDD7_3226_2FEB_6E95
        var rng = ScriptedGenerator([word])
        let value: Double = rng.unitInterval()
        let numerator: UInt64 = 6_679_422_623_415_661
        #expect(word >> 11 == numerator)
        let expected: Double = Double(numerator) * 0x1p-53
        #expect(value.bitPattern == expected.bitPattern)
    }

    @Test("The low eleven bits of the word are ignored")
    func lowBitsIgnored() {
        var rng = ScriptedGenerator([0x8000_0000_0000_0000, 0x8000_0000_0000_07FF])
        let first: Double = rng.unitInterval()
        let second: Double = rng.unitInterval()
        let half: Double = 0.5
        #expect(first.bitPattern == half.bitPattern)
        #expect(second.bitPattern == half.bitPattern)
    }

    @Test("A zero word is 0 and an all-ones word is the largest value below 1")
    func extremes() {
        var rng = ScriptedGenerator([0, UInt64.max])
        let low: Double = rng.unitInterval()
        let high: Double = rng.unitInterval()
        let zero: Double = 0
        let largest: Double = 1.0 - 0x1p-53
        #expect(low.bitPattern == zero.bitPattern)
        #expect(high.bitPattern == largest.bitPattern)
        #expect(high < 1)
        let numerator: UInt64 = (1 << 53) - 1
        let fromInteger: Double = Double(numerator) / 9_007_199_254_740_992.0
        #expect(high.bitPattern == fromInteger.bitPattern)
    }

    @Test("Every draw is in [0, 1)")
    func alwaysInRange() {
        var rng = SplitMix64(seed: 5)
        for _ in 0..<10_000 {
            let value: Double = rng.unitInterval()
            #expect(value >= 0 && value < 1)
        }
    }

    /// Mean of n uniform draws has standard deviation sqrt(1/12)/sqrt(n); the bound is six of them.
    @Test("The mean of 100,000 draws is within six standard errors of 1/2")
    func meanIsHalf() {
        var rng = Xoshiro256StarStar(seed: 99)
        let draws = 100_000
        var sum: Double = 0
        for _ in 0..<draws { sum += rng.unitInterval() }
        let mean: Double = sum / Double(draws)
        let standardError: Double = (1.0 / 12.0).squareRoot() / Double(draws).squareRoot()
        let deviation: Double = abs(mean - 0.5)
        #expect(deviation < 6.0 * standardError)
    }
}
