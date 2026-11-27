import Foundation

public struct WeeklyQuotaValuation: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case collecting, ready, paused, unstable }
    public enum Confidence: String, Codable, Sendable { case low, medium, high }
    public let status: Status
    public let confidence: Confidence
    public let reason: String?
    public let estimatedUSD: Double?
    public let lowerUSD: Double?
    public let upperUSD: Double?
    public let sampleCount: Int
    public let effectiveIntervalCount: Int
    public let rejectedIntervalCount: Int
    public let observationSpanSeconds: Double
    public let effectiveUsedPercent: Int
    public let sampleStartIso: String?
    public let sampleEndIso: String?
    public let lastQuotaSampleAtIso: String?
    public let creditAssumptionsPresent: Bool
    public let method: String
}

struct WeeklyCostBucket: Codable, Sendable {
    var costUSD = 0.0
    var pricedTokens: Int64? = nil
    var unpricedTokens: Int64 = 0
    var assumedAPITokens: Int64 = 0
    var uncertainCreditTokens: Int64 = 0
    var incompleteBreakdownTokens: Int64? = nil
    var exemptTokens: Int64? = nil

    mutating func add(usage: TokenUsage, model: String?, requestInput: Int64?, tier: String?,
                      billingClass: AutoReviewBillingClass = .regular) {
        if billingClass == .freeSafetyCheck {
            exemptTokens = (exemptTokens ?? 0) + usage.totalTokens
            return
        }
        let resolved = PricingCatalog.current.resolved(for: model)
        if let value = resolved.estimateAPI(usage: usage, requestInputTokens: requestInput) {
            costUSD += value
            pricedTokens = (pricedTokens ?? 0) + usage.totalTokens
        } else {
            unpricedTokens += usage.totalTokens
            if !usage.hasCompleteBreakdown, usage.totalTokens > 0 {
                incompleteBreakdownTokens = (incompleteBreakdownTokens ?? 0) + usage.totalTokens
            }
        }
        if requestInput == nil, resolved.apiNeedsContext { assumedAPITokens += usage.totalTokens }
        if tier == nil || (requestInput == nil && resolved.creditNeedsContext)
            || resolved.estimateCredits(usage: usage, requestInputTokens: requestInput, serviceTier: tier) == nil {
            uncertainCreditTokens += usage.totalTokens
        }
    }

    mutating func merge(_ other: WeeklyCostBucket) {
        costUSD += other.costUSD
        if let value = other.pricedTokens { pricedTokens = (pricedTokens ?? 0) + value }
        unpricedTokens += other.unpricedTokens
        assumedAPITokens += other.assumedAPITokens
        uncertainCreditTokens += other.uncertainCreditTokens
        if let value = other.exemptTokens { exemptTokens = (exemptTokens ?? 0) + value }
        if let incomplete = other.incompleteBreakdownTokens {
            incompleteBreakdownTokens = (incompleteBreakdownTokens ?? 0) + incomplete
        }
    }
}

struct WeeklyQuotaSample: Codable, Equatable {
    let timestamp: Date
    let usedPercent: Int
}

struct WeeklyQuotaHistory: Codable {
    var samples: [WeeklyQuotaSample] = []
    var restartReason: String?

    mutating func observe(usedPercent: Int, at timestamp: Date, now: Date) {
        guard (0...100).contains(usedPercent), timestamp <= now.addingTimeInterval(5),
              now.timeIntervalSince(timestamp) <= WeeklyQuotaEstimator.freshness else { return }
        if let last = samples.last {
            guard timestamp > last.timestamp else { return }
            if usedPercent < last.usedPercent {
                samples = []
                restartReason = "quotaRegression"
            } else if timestamp.timeIntervalSince(last.timestamp) < 60, usedPercent == last.usedPercent {
                return
            }
        }
        samples.append(WeeklyQuotaSample(timestamp: timestamp, usedPercent: usedPercent))
        samples.removeAll { $0.timestamp < now.addingTimeInterval(-WeeklyQuotaEstimator.historyDuration) }
        if samples.count > 1500 { samples.removeFirst(samples.count - 1500) }
    }
}

enum WeeklyQuotaEstimator {
    static let historyDuration: TimeInterval = 48 * 60 * 60
    static let alignmentAllowance: TimeInterval = 60
    static let bucketDuration: TimeInterval = 60
    static let freshness: TimeInterval = 5 * 60
    static let minimumInterval: TimeInterval = 15 * 60
    static let minimumIntervalDelta = 3
    static let minimumTotalSignal = 5
    static let minimumCoveragePercent = 80.0
    static let minimumIntervalsForRobustFilter = 2

    static func minute(_ timestamp: Date) -> Int { Int(floor(timestamp.timeIntervalSince1970 / bucketDuration)) }

    private struct Interval {
        let start: Date
        let end: Date
        let delta: Int
        let cost: Double
        let lower: Double
        let upper: Double
        let creditAssumptions: Bool
        let impliedUSD: Double
    }

    static func evaluate(
        history: WeeklyQuotaHistory,
        buckets: [Int: WeeklyCostBucket],
        coverageStart: Date,
        quotaSampleAt: Date?,
        scanIncomplete: Bool,
        now: Date,
        observedAggregate: UsageCostEstimate? = nil,
        observationStart: Date? = nil,
        aggregateUsedDeltaPercent: Int = 0,
        currentUsedPercent: Int? = nil
    ) -> WeeklyQuotaValuation {
        let earliest = max(coverageStart, now.addingTimeInterval(-historyDuration))
        let samples = history.samples.filter {
            $0.timestamp >= earliest && $0.timestamp <= now.addingTimeInterval(5)
        }
        var accepted: [Interval] = []
        var rejected = 0
        var pendingCreditAssumptions = false
        func result(
            _ status: WeeklyQuotaValuation.Status,
            _ reason: String?,
            confidence: WeeklyQuotaValuation.Confidence = .low,
            estimate: Double? = nil,
            lower: Double? = nil,
            upper: Double? = nil,
            spanOverride: TimeInterval? = nil,
            usedPercentOverride: Int? = nil,
            startOverride: Date? = nil,
            endOverride: Date? = nil
        ) -> WeeklyQuotaValuation {
            let start = startOverride ?? accepted.first?.start ?? samples.first?.timestamp
            let end = endOverride ?? accepted.last?.end ?? samples.last?.timestamp
            let span = spanOverride ?? start.flatMap { s in end.map { max(0, $0.timeIntervalSince(s)) } } ?? 0
            let effectiveUsed = usedPercentOverride ?? accepted.reduce(0) { $0 + $1.delta }
            return WeeklyQuotaValuation(
                status: status,
                confidence: confidence,
                reason: reason,
                estimatedUSD: estimate,
                lowerUSD: lower,
                upperUSD: upper,
                sampleCount: samples.count,
                effectiveIntervalCount: accepted.count,
                rejectedIntervalCount: rejected,
                observationSpanSeconds: span,
                effectiveUsedPercent: effectiveUsed,
                sampleStartIso: start.map(SharedFormatters.iso8601String),
                sampleEndIso: end.map(SharedFormatters.iso8601String),
                lastQuotaSampleAtIso: history.samples.last.map { SharedFormatters.iso8601String(from: $0.timestamp) },
                creditAssumptionsPresent: pendingCreditAssumptions || accepted.contains { $0.creditAssumptions },
                method: "local-api-intervals-v1"
            )
        }

        if scanIncomplete { return result(.paused, "incompleteScan") }
        guard let quotaSampleAt else { return result(.paused, "quotaTimestampUnavailable") }
        guard quotaSampleAt <= now.addingTimeInterval(5), now.timeIntervalSince(quotaSampleAt) <= freshness else {
            return result(.paused, "staleQuota")
        }
        if let last = history.samples.last, quotaSampleAt < last.timestamp { return result(.paused, "supersededSample") }
        let latestUsed = currentUsedPercent ?? history.samples.last?.usedPercent

        // Sum minute buckets whose midpoint falls inside [start, end] for an unbiased interval
        // estimate, while computing a modest +/-60s boundary band for informational range tooltips.
        func measure(from start: Date, to end: Date) -> (
            nominal: Double, lower: Double, upper: Double,
            creditAssumptions: Bool, coveragePercent: Double, failure: String?
        ) {
            var nominal = 0.0, lower = 0.0, upper = 0.0
            var priced: Int64 = 0, unpriced: Int64 = 0, incomplete: Int64 = 0
            var hasExplicitPriced = false
            var credit = false
            for (minute, bucket) in buckets {
                let begin = Date(timeIntervalSince1970: Double(minute) * bucketDuration)
                let finish = begin.addingTimeInterval(bucketDuration)
                guard finish > start.addingTimeInterval(-alignmentAllowance), begin < end else { continue }
                upper += bucket.costUSD
                if begin >= start, begin < end {
                    nominal += bucket.costUSD
                    if let p = bucket.pricedTokens {
                        priced += p
                        hasExplicitPriced = true
                    }
                    unpriced += bucket.unpricedTokens
                    credit = credit || bucket.uncertainCreditTokens > 0
                }
                if finish > start, begin < end {
                    incomplete += bucket.incompleteBreakdownTokens ?? 0
                }
                if begin >= start, finish <= end {
                    lower += bucket.costUSD
                }
            }
            let coverage: Double
            if hasExplicitPriced {
                let denom = priced + unpriced
                coverage = denom > 0 ? Double(priced) / Double(denom) * 100 : 100
            } else if unpriced > 0 {
                coverage = nominal > 0 ? 0 : 0
            } else {
                coverage = 100
            }
            let failure: String?
            if incomplete > 0 {
                failure = "incompleteTokenBreakdown"
            } else if unpriced > 0 && coverage < minimumCoveragePercent {
                failure = "unpricedUsage"
            } else {
                failure = nil
            }
            return (nominal, min(lower, nominal), max(upper, nominal), credit, coverage, failure)
        }

        // Exclude samples already pinned at 100% from forming new intervals because capped quota
        // cannot reflect further consumption accurately, while retaining pre-100% intervals.
        let nonExhaustedSamples = samples.filter { $0.usedPercent < 100 }
        var candidates: [Interval] = []
        var lastIntervalFailure: String?
        var pendingFailure: String?

        if let first = nonExhaustedSamples.first {
            var anchor = first
            for sample in nonExhaustedSamples.dropFirst() {
                let delta = sample.usedPercent - anchor.usedPercent
                guard sample.timestamp.timeIntervalSince(anchor.timestamp) >= minimumInterval,
                      delta >= minimumIntervalDelta else { continue }
                let m = measure(from: anchor.timestamp, to: sample.timestamp)
                if let failure = m.failure {
                    rejected += 1
                    lastIntervalFailure = failure
                } else if m.nominal <= 0 {
                    rejected += 1
                    lastIntervalFailure = "noLocalUsage"
                } else {
                    let implied = m.nominal * 100.0 / Double(delta)
                    let lowBase = m.lower > 0 ? m.lower : m.nominal * 0.85
                    let low = lowBase * 100.0 / Double(delta + 1)
                    let high = m.upper * 100.0 / Double(max(1, delta - 1))
                    candidates.append(Interval(
                        start: anchor.timestamp,
                        end: sample.timestamp,
                        delta: delta,
                        cost: m.nominal,
                        lower: min(low, implied),
                        upper: max(high, implied),
                        creditAssumptions: m.creditAssumptions,
                        impliedUSD: implied
                    ))
                    lastIntervalFailure = nil
                }
                anchor = sample
            }
            if let latest = samples.last, latest.timestamp > anchor.timestamp {
                let pending = measure(from: anchor.timestamp, to: latest.timestamp)
                pendingFailure = pending.failure
                pendingCreditAssumptions = pending.creditAssumptions
            }
        }

        // Filter extreme outliers (e.g., cross-device intervals or atypical bursts) when we have
        // enough intervals, then take a delta-weighted average blended with the median.
        accepted = candidates
        if candidates.count >= 3 {
            let med = median(candidates.map(\.impliedUSD))
            let filtered = candidates.filter { $0.impliedUSD >= med * 0.35 && $0.impliedUSD <= med * 2.8 }
            if !filtered.isEmpty {
                rejected += candidates.count - filtered.count
                accepted = filtered
            }
        }

        let effectiveDelta = accepted.reduce(0) { $0 + $1.delta }
        if accepted.count >= minimumIntervalsForRobustFilter && effectiveDelta >= minimumTotalSignal {
            let totalCost = accepted.reduce(0.0) { $0 + $1.cost }
            let weightedMean = totalCost * 100.0 / Double(effectiveDelta)
            let med = median(accepted.map(\.impliedUSD))
            let estimate = accepted.count >= 3 ? (weightedMean * 0.65 + med * 0.35) : weightedMean
            let lower = min(estimate, accepted.map(\.lower).min() ?? estimate)
            let upper = max(estimate, accepted.map(\.upper).max() ?? estimate)
            let deviation = median(accepted.map { abs($0.impliedUSD - med) }) / max(med, 0.0001)
            let span = accepted.last!.end.timeIntervalSince(accepted.first!.start)
            if estimate.isFinite, estimate > 0 {
                let confidence: WeeklyQuotaValuation.Confidence
                if accepted.count >= 4 && span >= 3 * 60 * 60 && effectiveDelta >= 20
                    && deviation <= 0.25 && !pendingCreditAssumptions && !accepted.contains(where: { $0.creditAssumptions }) {
                    confidence = .high
                } else if accepted.count >= 2 && effectiveDelta >= 10 {
                    confidence = .medium
                } else {
                    confidence = .low
                }
                return result(.ready, nil, confidence: confidence, estimate: estimate, lower: lower, upper: upper)
            }
        }

        // Fallback to whole-observation aggregate when we have meaningful cumulative quota delta
        // (>= 5%) and >= 80% priced local coverage — gives a sensible single number without waiting
        // for multiple uninterrupted intervals.
        if let observed = observedAggregate,
           aggregateUsedDeltaPercent >= minimumTotalSignal,
           (latestUsed ?? 0) < 100,
           observed.coveragePercent >= minimumCoveragePercent,
           let observedCost = observed.estimatedCostUSD,
           observedCost > 0,
           observedCost.isFinite {
            let estimate = observedCost * 100.0 / Double(aggregateUsedDeltaPercent)
            let lower = observedCost * 100.0 / Double(aggregateUsedDeltaPercent + 1)
            let upper = observedCost * 100.0 / Double(max(1, aggregateUsedDeltaPercent - 1))
            let start = observationStart ?? samples.first?.timestamp
            let end = samples.last?.timestamp ?? quotaSampleAt
            let span = start.map { max(0, end.timeIntervalSince($0)) } ?? 0
            let confidence: WeeklyQuotaValuation.Confidence = aggregateUsedDeltaPercent >= 20 ? .medium : .low
            return result(
                .ready,
                nil,
                confidence: confidence,
                estimate: estimate,
                lower: min(lower, estimate),
                upper: max(upper, estimate),
                spanOverride: span,
                usedPercentOverride: aggregateUsedDeltaPercent,
                startOverride: start,
                endOverride: end
            )
        }

        // No estimate could be produced yet — surface the clearest reason.
        if latestUsed == 100 { return result(.paused, "quotaExhausted") }
        if let failure = pendingFailure ?? lastIntervalFailure { return result(.paused, failure) }
        if let observed = observedAggregate, aggregateUsedDeltaPercent >= minimumTotalSignal {
            if observed.unpricedTokens > 0 && observed.coveragePercent < minimumCoveragePercent {
                return result(.paused, "unpricedUsage")
            }
            if (observed.estimatedCostUSD ?? 0) <= 0 {
                return result(.paused, "noLocalUsage")
            }
        }
        guard let first = samples.first else { return result(.collecting, "aligningSamples") }
        let span = samples.last?.timestamp.timeIntervalSince(first.timestamp) ?? 0
        let signal = max(aggregateUsedDeltaPercent, (samples.last?.usedPercent ?? first.usedPercent) - first.usedPercent)
        let reason = history.restartReason
            ?? (signal < minimumTotalSignal ? "insufficientSignal"
                : span < minimumInterval ? "insufficientDuration" : "insufficientSamples")
        return result(.collecting, reason)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
