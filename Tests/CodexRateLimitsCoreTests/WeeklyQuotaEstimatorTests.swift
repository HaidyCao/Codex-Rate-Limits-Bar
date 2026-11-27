import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class WeeklyQuotaEstimatorTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2026-09-11T00:00:00Z")!
    private func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute) * 60) }

    private func fixture(minutes: Int = 180, hourlySteps: Bool = true) -> (WeeklyQuotaHistory, [Int: WeeklyCostBucket]) {
        var history = WeeklyQuotaHistory()
        for minute in stride(from: 0, through: minutes, by: 5) {
            let used = 10 + (hourlySteps ? minute / 60 * 10 : minute / 6)
            history.observe(usedPercent: used, at: at(minute), now: at(minute))
        }
        let buckets = Dictionary(uniqueKeysWithValues: (-3..<minutes).map { minute in
            (WeeklyQuotaEstimator.minute(at(minute)), WeeklyCostBucket(costUSD: 1.0 / 6, pricedTokens: 1_000))
        })
        return (history, buckets)
    }

    private func evaluate(
        _ history: WeeklyQuotaHistory,
        _ buckets: [Int: WeeklyCostBucket],
        now: Date? = nil,
        incomplete: Bool = false,
        sampleAt: Date? = nil,
        observedAggregate: UsageCostEstimate? = nil,
        aggregateUsedDeltaPercent: Int = 0,
        currentUsedPercent: Int? = nil
    ) -> WeeklyQuotaValuation {
        WeeklyQuotaEstimator.evaluate(
            history: history,
            buckets: buckets,
            coverageStart: at(-60),
            quotaSampleAt: sampleAt ?? history.samples.last?.timestamp,
            scanIncomplete: incomplete,
            now: now ?? history.samples.last?.timestamp ?? start,
            observedAggregate: observedAggregate,
            observationStart: history.samples.first?.timestamp,
            aggregateUsedDeltaPercent: aggregateUsedDeltaPercent,
            currentUsedPercent: currentUsedPercent
        )
    }

    func testShortSamplesAndSmallSignalsNeverProduceAValue() {
        let (history, buckets) = fixture(minutes: 15, hourlySteps: false)
        let short = evaluate(history, buckets)
        XCTAssertEqual(short.status, .collecting)
        XCTAssertNil(short.estimatedUSD)
        XCTAssertEqual(short.confidence, .low)
        var flat = WeeklyQuotaHistory()
        for minute in stride(from: 0, through: 120, by: 5) {
            flat.observe(usedPercent: 10 + minute / 60, at: at(minute), now: at(minute))
        }
        XCTAssertEqual(evaluate(flat, buckets).reason, "insufficientSignal")
        XCTAssertNil(evaluate(flat, buckets).estimatedUSD)
    }

    func testIndependentStableIntervalsProduceABoundedEstimate() throws {
        let (history, buckets) = fixture(minutes: 180, hourlySteps: true)
        let result = evaluate(history, buckets)
        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.effectiveIntervalCount, 3)
        XCTAssertEqual(result.observationSpanSeconds, 180 * 60)
        XCTAssertEqual(result.effectiveUsedPercent, 30)
        XCTAssertEqual(try XCTUnwrap(result.estimatedUSD), 100, accuracy: 0.00001)
        XCTAssertLessThan(try XCTUnwrap(result.lowerUSD), 100)
        XCTAssertGreaterThan(try XCTUnwrap(result.upperUSD), 100)
    }

    func testLongStableEvidenceCanBecomeHighConfidenceAndCreditAssumptionsCapIt() {
        let (history, original) = fixture(minutes: 240, hourlySteps: true)
        XCTAssertEqual(evaluate(history, original).confidence, .high)
        var assumed = original
        assumed[WeeklyQuotaEstimator.minute(at(230))]?.uncertainCreditTokens = 100
        let result = evaluate(history, assumed)
        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertTrue(result.creditAssumptionsPresent)
    }

    func testRepeatedOldQuotaReadsDoNotCreateSamplesAndEventuallyExpire() {
        var (history, buckets) = fixture(minutes: 180, hourlySteps: true)
        let originalCount = history.samples.count
        for _ in 0..<100 { history.observe(usedPercent: 40, at: at(180), now: at(182)) }
        XCTAssertEqual(history.samples.count, originalCount)
        XCTAssertEqual(evaluate(history, buckets, now: at(182)).effectiveIntervalCount, 3)
        XCTAssertEqual(evaluate(history, buckets, now: at(186)).reason, "staleQuota")
        XCTAssertNil(evaluate(history, buckets, now: at(186)).estimatedUSD)
        XCTAssertEqual(evaluate(history, buckets, sampleAt: at(175)).reason, "supersededSample")
    }

    func testSamplingGapRetainsHistoryWhileRegressionAndOutOfOrderResetOrIgnore() throws {
        var (history, buckets) = fixture(minutes: 180, hourlySteps: true)
        // Out-of-order older timestamp is ignored.
        history.observe(usedPercent: 5, at: at(80), now: at(180))
        XCTAssertEqual(history.samples.last?.usedPercent, 40)

        // A 2-hour sleep gap within the same window must NOT discard accumulated samples.
        for minute in 180..<300 {
            buckets[WeeklyQuotaEstimator.minute(at(minute))] = WeeklyCostBucket(costUSD: 1.0 / 6, pricedTokens: 1_000)
        }
        history.observe(usedPercent: 60, at: at(300), now: at(300))
        XCTAssertGreaterThan(history.samples.count, 5)
        let afterGap = evaluate(history, buckets)
        XCTAssertEqual(afterGap.status, .ready)
        XCTAssertEqual(try XCTUnwrap(afterGap.estimatedUSD), 100, accuracy: 0.00001)

        // True quota regression (e.g., reset credit redeemed) resets history.
        history.observe(usedPercent: 20, at: at(305), now: at(305))
        XCTAssertEqual(history.samples.count, 1)
        XCTAssertEqual(evaluate(history, buckets).reason, "quotaRegression")
    }

    func testAggregateFallbackProducesSensibleEstimateWithoutMultipleIntervals() throws {
        var history = WeeklyQuotaHistory()
        history.observe(usedPercent: 10, at: at(0), now: at(0))
        history.observe(usedPercent: 30, at: at(120), now: at(120))
        let observed = UsageCostEstimate(
            estimatedCostUSD: 120,
            coveragePercent: 95,
            pricedTokens: 95_000,
            unpricedTokens: 5_000,
            models: []
        )
        let result = evaluate(
            history,
            [:],
            now: at(120),
            sampleAt: at(120),
            observedAggregate: observed,
            aggregateUsedDeltaPercent: 20,
            currentUsedPercent: 30
        )
        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(try XCTUnwrap(result.estimatedUSD), 600, accuracy: 0.0001)
    }

    func testLowPriceCoverageAndIncompleteScanPauseWhileHighCoverageRetainsEstimate() throws {
        let (history, original) = fixture(minutes: 180, hourlySteps: true)
        XCTAssertEqual(evaluate(history, original, incomplete: true).reason, "incompleteScan")
        XCTAssertNil(evaluate(history, original, incomplete: true).estimatedUSD)

        // A tiny unpriced share (~1%) in an otherwise priced interval does not block the estimate.
        var tinyUnpriced = original
        tinyUnpriced[WeeklyQuotaEstimator.minute(at(179))]?.unpricedTokens = 100
        let stillReady = evaluate(history, tinyUnpriced)
        XCTAssertEqual(stillReady.status, .ready)
        XCTAssertEqual(try XCTUnwrap(stillReady.estimatedUSD), 100, accuracy: 0.01)

        // Substantial unpriced usage (> 20% of tokens) pauses cleanly.
        var mostlyUnpriced = original
        for minute in 0..<180 {
            mostlyUnpriced[WeeklyQuotaEstimator.minute(at(minute))]?.unpricedTokens = 5_000
        }
        let paused = evaluate(history, mostlyUnpriced)
        XCTAssertEqual(paused.status, .paused)
        XCTAssertEqual(paused.reason, "unpricedUsage")
        XCTAssertNil(paused.estimatedUSD)
    }

    func testBadIntervalsAreExcludedAndCleanEvidenceCanRecover() {
        let (history, original) = fixture(minutes: 240, hourlySteps: true)
        var buckets = original
        for minute in 0..<60 {
            buckets[WeeklyQuotaEstimator.minute(at(minute))]?.unpricedTokens = 5_000
        }
        let result = evaluate(history, buckets)
        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(result.effectiveIntervalCount, 3)
        XCTAssertEqual(result.rejectedIntervalCount, 1)
    }

    func testIncompleteBreakdownsPauseWhenDominantAndCleanIntervalsRecover() throws {
        let (history, original) = fixture(minutes: 240, hourlySteps: true)
        var broken = original
        var invalid = WeeklyCostBucket()
        invalid.add(usage: TokenUsage(totalTokens: 500_000), model: "gpt-5.6-sol", requestInput: 1, tier: "standard")
        for minute in 0..<240 {
            broken[WeeklyQuotaEstimator.minute(at(minute))]?.merge(invalid)
        }
        let result = evaluate(history, broken)
        XCTAssertEqual(result.reason, "incompleteTokenBreakdown")
        XCTAssertNil(result.estimatedUSD)
        let estimate = WeeklyQuotaCostEstimate(
            windowStartIso: "", windowEndIso: "", observationStartIso: "",
            baselineUsedPercent: 10, usedPercent: 50, usedDeltaPercent: 40, observedCostUSD: nil,
            estimatedQuotaUSD: nil, coveragePercent: 0, pricedTokens: 0, unpricedTokens: 1, valuation: result
        )
        XCTAssertTrue(AppText.weeklyQuotaEstimatedCost(estimate).contains(AppText.incompleteTokenBreakdown))
        XCTAssertTrue(AppText.weeklyValuationDetails(result).contains(AppText.incompleteTokenBreakdown))
        let persisted = try JSONDecoder().decode([Int: WeeklyCostBucket].self, from: JSONEncoder().encode(broken))
        XCTAssertEqual(evaluate(history, persisted).reason, result.reason)

        // One broken interval among 4 still lets the 3 clean intervals produce a ready estimate.
        var oneBad = original
        oneBad[WeeklyQuotaEstimator.minute(at(15))]?.merge(invalid)
        let recovered = evaluate(history, oneBad)
        XCTAssertEqual(recovered.status, .ready)
        XCTAssertEqual(recovered.effectiveIntervalCount, 3)
    }

    func testLegacyUnpricedMinuteBucketsRemainConservative() throws {
        let legacy = Data(#"{"costUSD":0,"unpricedTokens":1,"assumedAPITokens":0,"uncertainCreditTokens":0}"#.utf8)
        let bucket = try JSONDecoder().decode(WeeklyCostBucket.self, from: legacy)
        let (history, _) = fixture(minutes: 180, hourlySteps: true)
        let buckets = Dictionary(uniqueKeysWithValues: (0..<180).map { (WeeklyQuotaEstimator.minute(at($0)), bucket) })
        XCTAssertEqual(evaluate(history, buckets).reason, "unpricedUsage")
        XCTAssertNil(evaluate(history, buckets).estimatedUSD)
    }

    func testExtremeOutlierIntervalIsFilteredOutAndEmptyUsagePauses() throws {
        let (history, original) = fixture(minutes: 240, hourlySteps: true)
        var buckets = original
        // Make interval 4 an extreme 20x outlier; the other 3 intervals (~$100) should reject it cleanly.
        for minute in 180..<240 {
            buckets[WeeklyQuotaEstimator.minute(at(minute))]?.costUSD = 3.5
        }
        let filtered = evaluate(history, buckets)
        XCTAssertEqual(filtered.status, .ready)
        XCTAssertEqual(filtered.rejectedIntervalCount, 1)
        XCTAssertEqual(try XCTUnwrap(filtered.estimatedUSD), 100, accuracy: 0.01)
        XCTAssertEqual(evaluate(history, [:]).reason, "noLocalUsage")
    }

    func testQuotaStepsAccumulateCostAndFutureUsageDoesNotChangeEarlierIntervals() throws {
        let (history, original) = fixture(minutes: 180, hourlySteps: true)
        var buckets = original
        let before = evaluate(history, buckets)
        XCTAssertEqual(before.status, .ready)
        XCTAssertEqual(try XCTUnwrap(before.estimatedUSD), 100, accuracy: 0.00001)
        for minute in 180..<190 {
            buckets[WeeklyQuotaEstimator.minute(at(minute))] = WeeklyCostBucket(costUSD: 10_000, pricedTokens: 1_000)
        }
        let after = evaluate(history, buckets)
        XCTAssertEqual(after.estimatedUSD, before.estimatedUSD)
    }

    func testConfidenceDoesNotPretendThatLocalCoverageMeasuresOtherDevices() {
        let (history, buckets) = fixture(minutes: 180, hourlySteps: true)
        let unknownTime = WeeklyQuotaEstimator.evaluate(
            history: history, buckets: buckets, coverageStart: at(-60),
            quotaSampleAt: nil, scanIncomplete: false, now: at(180)
        )
        XCTAssertEqual(unknownTime.reason, "quotaTimestampUnavailable")
        var exhaustedOnly = WeeklyQuotaHistory()
        exhaustedOnly.observe(usedPercent: 100, at: at(10), now: at(10))
        XCTAssertEqual(evaluate(exhaustedOnly, buckets, currentUsedPercent: 100).reason, "quotaExhausted")
    }

    func testMinuteCostRepricingRecalculatesEstimateWithoutDuplicatingQuotaSamples() throws {
        let (history, original) = fixture(minutes: 180, hourlySteps: true)
        let before = evaluate(history, original)
        let repriced = original.mapValues { WeeklyCostBucket(costUSD: $0.costUSD * 2, pricedTokens: $0.pricedTokens) }
        let after = evaluate(history, repriced)
        XCTAssertEqual(try XCTUnwrap(after.estimatedUSD), try XCTUnwrap(before.estimatedUSD) * 2, accuracy: 0.00001)
        XCTAssertEqual(after.sampleCount, before.sampleCount)
        XCTAssertEqual(after.sampleStartIso, before.sampleStartIso)
    }

    func testDisplayedRangeAndRoundedSingleEstimateFormatting() {
        XCTAssertEqual(AppText.weeklyValueRange(lower: 78.123, upper: 133.456), "$70–$140")
        XCTAssertEqual(AppText.weeklyValueRange(lower: 1.866, upper: 3.2), "$1.8–$3.2")
        XCTAssertEqual(AppText.weeklyValueRange(lower: 0.0001, upper: 0.0003), "<$0.01")

        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(0.004), "<$0.01")
        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(0.43), "$0.40")
        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(12.4), "$12")
        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(47.2), "$45")
        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(603.4), "$600")
        XCTAssertEqual(AppText.roundedWeeklyEstimateUSD(1240), "$1,250")
    }
}
