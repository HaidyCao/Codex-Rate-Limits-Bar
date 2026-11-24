import Foundation

/// Replay copied sessions before aggregating them. Daily and weekly histories
/// have separate source sets; neither can donate or remove the other's usage.
final class UsageCopyLedger {
    static let currentVersion = 2

    struct EventKey: Hashable, Comparable {
        let session: String?
        let activeSession: String?
        let timestampSeconds: Double?
        let usage: TokenUsage
        let model: String?
        let tier: String?
        let requestInput: Int64?
        let imported: Bool

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.session != rhs.session { return compareOptional(lhs.session, rhs.session) }
            if lhs.activeSession != rhs.activeSession { return compareOptional(lhs.activeSession, rhs.activeSession) }
            if lhs.timestampSeconds != rhs.timestampSeconds { return compareOptional(lhs.timestampSeconds, rhs.timestampSeconds) }
            if lhs.usage != rhs.usage { return compareUsage(lhs.usage, rhs.usage) }
            if lhs.model != rhs.model { return compareOptional(lhs.model, rhs.model) }
            if lhs.tier != rhs.tier { return compareOptional(lhs.tier, rhs.tier) }
            if lhs.requestInput != rhs.requestInput { return compareOptional(lhs.requestInput, rhs.requestInput) }
            return !lhs.imported && rhs.imported
        }

        private static func compareOptional<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool {
            switch (lhs, rhs) {
            case (nil, _?): return true
            case (_?, nil): return false
            case let (a?, b?): return a < b
            case (nil, nil): return false
            }
        }

        private static func compareUsage(_ lhs: TokenUsage, _ rhs: TokenUsage) -> Bool {
            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens < rhs.totalTokens }
            if lhs.inputTokens != rhs.inputTokens { return lhs.inputTokens < rhs.inputTokens }
            if lhs.cachedInputTokens != rhs.cachedInputTokens { return lhs.cachedInputTokens < rhs.cachedInputTokens }
            if lhs.cacheWriteInputTokens != rhs.cacheWriteInputTokens { return lhs.cacheWriteInputTokens < rhs.cacheWriteInputTokens }
            if lhs.outputTokens != rhs.outputTokens { return lhs.outputTokens < rhs.outputTokens }
            if lhs.reasoningOutputTokens != rhs.reasoningOutputTokens { return lhs.reasoningOutputTokens < rhs.reasoningOutputTokens }
            let leftRank = lhs.breakdownUnavailable.map { $0 ? 2 : 1 } ?? 0
            let rightRank = rhs.breakdownUnavailable.map { $0 ? 2 : 1 } ?? 0
            return leftRank < rightRank
        }
    }

    struct Contribution {
        let usage: TokenUsage
        let model: String?
        let tier: String?
        let requestInput: Int64?
        let timestamp: String?
        let sampledAt: Date
        let dailyOwner: String?
        let weeklyOwner: String?
        let billingClass: AutoReviewBillingClass
    }
    private struct Sample {
        let usage: TokenUsage
        let timestamp: Date
        let timestampText: String?
        let model: String?
        let tier: String?
        let requestInput: Int64?
        var billingClass: AutoReviewBillingClass
    }
    private struct OwnedUsage {
        var usage: TokenUsage
        let path: String

        mutating func narrow(to other: TokenUsage) {
            guard other.totalTokens <= usage.totalTokens else { return }
            let unavailable = usage.breakdownUnavailable == true || other.breakdownUnavailable == true
            if other.totalTokens < usage.totalTokens {
                usage = other
            } else {
                // Equally narrow but contradictory component histories cannot
                // certify a price. Retain only their common component counts.
                var previous = usage, candidate = other
                previous.breakdownUnavailable = nil; candidate.breakdownUnavailable = nil
                if previous != candidate {
                    usage = TokenUsage(inputTokens: min(usage.inputTokens, other.inputTokens),
                        cachedInputTokens: min(usage.cachedInputTokens, other.cachedInputTokens),
                        cacheWriteInputTokens: min(usage.cacheWriteInputTokens, other.cacheWriteInputTokens),
                        outputTokens: min(usage.outputTokens, other.outputTokens),
                        reasoningOutputTokens: min(usage.reasoningOutputTokens, other.reasoningOutputTokens),
                        totalTokens: usage.totalTokens, breakdownUnavailable: true)
                }
            }
            if unavailable { usage.breakdownUnavailable = true }
        }
    }
    private struct Trace {
        let path: String
        var keys: [Int] = []
        var positions: [Int: Int] = [:]
    }
    private struct Position {
        let trace: Int
        let index: Int
    }

    private final class History {
        var samples: [Int: Sample] = [:]
        var values: [Int: OwnedUsage] = [:]
        var traces: [Trace] = []
        var currentTraces: [String: Int] = [:]
        var hasConflict = false

        func observe(key: Int, sample: Sample, delta: TokenUsage?, path: String, continuing: Bool, include: Bool) {
            if var existing = samples[key] {
                // Source metadata is not part of a token event's identity.
                // Conflicting copies must neither double count nor upgrade
                // an unverified call into a free safety check.
                if existing.billingClass != sample.billingClass { existing.billingClass = .unverifiedSafetyCheck }
                samples[key] = existing
            } else { samples[key] = sample }
            if !continuing || currentTraces[path] == nil {
                currentTraces[path] = traces.count
                traces.append(Trace(path: path))
            }
            let index = currentTraces[path]!
            if traces[index].positions[key] == nil {
                traces[index].positions[key] = traces[index].keys.count
                traces[index].keys.append(key)
            }
            guard include, let delta else { return }
            if values[key] != nil { values[key]?.narrow(to: delta) }
            else { values[key] = OwnedUsage(usage: delta, path: path) }
        }

        func resolve(weekly: Bool, keysByID: [EventKey]) throws -> [Contribution] {
            guard !values.isEmpty else { return [] }
            // Identical physical copies need only one trace for alignment.
            // Ownership has already been recorded for every eligible source.
            var seen: Set<[Int]> = []
            let unique = traces.filter { seen.insert($0.keys).inserted }
            var occurrences: [Int: [Position]] = [:]
            occurrences.reserveCapacity(samples.count)
            for (trace, value) in unique.enumerated() {
                try RefreshWork.check()
                for (index, key) in value.keys.enumerated() {
                    occurrences[key, default: []].append(Position(trace: trace, index: index))
                }
            }
            for key in occurrences.keys.sorted(by: { keysByID[$0] < keysByID[$1] }) {
                let positions = occurrences[key]!
                guard positions.count > 1 else { continue }
                try RefreshWork.check()
                let firstPath = unique[positions[0].trace].path
                guard positions.contains(where: { unique[$0.trace].path != firstPath }) else { continue }
                let firstPred: Int? = positions[0].index > 0 ? unique[positions[0].trace].keys[positions[0].index - 1] : nil
                guard positions.contains(where: { position in
                    let pred: Int? = position.index > 0 ? unique[position.trace].keys[position.index - 1] : nil
                    return pred != firstPred
                }) else { continue }

                // The latest common anchor bounds only these converging
                // traces. Other branches beyond that anchor stay independent.
                let shortest = positions.min { $0.index < $1.index }!
                var anchor: Int?
                for index in stride(from: shortest.index - 1, through: 0, by: -1) {
                    try RefreshWork.check()
                    let candidate = unique[shortest.trace].keys[index]
                    if positions.allSatisfy({ position in
                        unique[position.trace].positions[candidate].map { $0 < position.index } == true
                    }) { anchor = candidate; break }
                }
                var merged: Set<Int> = []
                for position in positions {
                    try RefreshWork.check()
                    let trace = unique[position.trace]
                    let start = anchor.flatMap { trace.positions[$0] } ?? 0
                    merged.formUnion(trace.keys[start...position.index])
                }
                let ordered = merged.sorted { lhs, rhs in
                    let a = samples[lhs]!, b = samples[rhs]!
                    if a.usage.totalTokens != b.usage.totalTokens { return a.usage.totalTokens < b.usage.totalTokens }
                    if a.timestamp != b.timestamp { return a.timestamp < b.timestamp }
                    return keysByID[lhs] < keysByID[rhs]
                }
                guard zip(ordered, ordered.dropFirst()).allSatisfy({
                    samples[$0.0]!.timestamp <= samples[$0.1]!.timestamp
                }) else { hasConflict = true; continue }
                for (previous, key) in zip(ordered, ordered.dropFirst()) {
                    guard var value = values[key] else { continue }
                    let refined = LocalUsageLog.positiveDelta(samples[previous]!.usage, samples[key]!.usage, sameSession: true) ?? TokenUsage()
                    value.narrow(to: refined)
                    values[key] = value
                }
            }
            return values.keys.sorted(by: { keysByID[$0] < keysByID[$1] }).map { key in
                let sample = samples[key]!, value = values[key]!
                return Contribution(usage: value.usage, model: sample.model, tier: sample.tier,
                    requestInput: sample.requestInput, timestamp: sample.timestampText,
                    sampledAt: sample.timestamp,
                    dailyOwner: weekly ? nil : value.path, weeklyOwner: weekly ? value.path : nil,
                    billingClass: sample.billingClass)
            }
        }
    }

    private let daily = History()
    private let weekly = History()
    let trackWeekly: Bool
    private var keyToID: [EventKey: Int] = [:]
    private var keysByID: [EventKey] = []
    private var dailyOwners: [Int: String] = [:]
    var path = ""
    var isWeeklySource = false
    var hasDailyConflict: Bool { daily.hasConflict }
    var hasWeeklyConflict: Bool { weekly.hasConflict }

    init(trackWeekly: Bool) { self.trackWeekly = trackWeekly }

    func intern(_ key: EventKey) -> Int {
        if let existing = keyToID[key] { return existing }
        let id = keysByID.count
        keysByID.append(key)
        keyToID[key] = id
        return id
    }

    func observe(key: Int, current: TokenUsage, delta: TokenUsage?, continuing: Bool,
                 model: String?, tier: String?, requestInput: Int64?, timestamp: Date, timestampText: String?,
                 today: Bool, inWeeklyWindow: Bool, billingClass: AutoReviewBillingClass = .regular) {
        let sample = Sample(usage: current, timestamp: timestamp, timestampText: timestampText,
                            model: model, tier: tier, requestInput: requestInput, billingClass: billingClass)
        daily.observe(key: key, sample: sample, delta: delta, path: path, continuing: continuing, include: today)
        if trackWeekly && isWeeklySource {
            weekly.observe(key: key, sample: sample, delta: delta, path: path, continuing: continuing, include: inWeeklyWindow)
        }
    }

    func resolvedContributions() throws -> [Contribution] {
        try daily.resolve(weekly: false, keysByID: keysByID) + weekly.resolve(weekly: true, keysByID: keysByID)
    }

    func claimDaily(_ key: Int) -> Bool {
        if let owner = dailyOwners[key] { return owner == path }
        dailyOwners[key] = path
        return true
    }

    static func eventKey(session: String?, activeSession: String?, timestamp: Date?, usage: TokenUsage,
                         model: String?, tier: String?, requestInput: Int64?, imported: Bool) -> EventKey {
        EventKey(session: session, activeSession: activeSession,
                 timestampSeconds: timestamp?.timeIntervalSince1970, usage: usage,
                 model: model, tier: tier, requestInput: requestInput, imported: imported)
    }
}
