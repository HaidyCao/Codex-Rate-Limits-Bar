import CryptoKit
import Foundation

public struct PricingCardMetadata: Codable, Equatable, Sendable {
    public let version: String
    public let verifiedAt: String
    public let sources: [String]
    public let conditions: [String]
}

public struct UsagePricingMetadata: Codable, Equatable, Sendable {
    public let source: String
    public let configurationPath: String?
    public let configurationError: String?
    public let fingerprint: String
    public let basis: String
    public let api: PricingCardMetadata
    public let credits: PricingCardMetadata
    public var previousFingerprint: String? = nil
    public var previousAPIVersion: String? = nil
    public var previousCreditsVersion: String? = nil
    public var changedAtIso: String? = nil
}

public struct UnpricedUsage: Codable, Sendable {
    public let kind: String
    public let model: String
    public let serviceTier: String?
    public let reason: String
    public let totalTokens: Int64
    public let percent: Double
}

struct PricingRate: Codable, Sendable {
    struct ContextTier: Codable, Sendable {
        var threshold: Int64
        var inputMultiplier: Double
        var outputMultiplier: Double
    }
    struct ServiceTierPromotion: Codable, Sendable {
        var multiplier: Double
        var endsAt: String
    }
    var input: Double
    var cachedInput: Double
    var cacheWriteInput: Double
    var output: Double
    var datedSnapshots: Bool
    var contextTier: ContextTier?
    var maximumInputTokens: Int64?
    var serviceTiers: [String: Double]?
    // Absent in original v1 cards: preserve their explicit cache-write rate.
    // Only credits may opt out when the published accounting is unresolved.
    var cacheWriteInputUnverified: Bool? = nil
    var serviceTierPromotions: [String: ServiceTierPromotion]? = nil

    var needsContext: Bool { contextTier != nil || maximumInputTokens != nil }

    func estimate(_ usage: TokenUsage, requestInput: Int64?, multiplier: Double = 1) -> Double? {
        guard usage.hasCompleteBreakdown else { return nil }
        if let maximumInputTokens, let requestInput, requestInput > maximumInputTokens { return nil }
        let long = contextTier.map { (requestInput ?? 0) > $0.threshold } == true
        let inputCost = Double(usage.uncachedInputTokens) * input
            + Double(usage.cachedInputTokens) * cachedInput + Double(usage.cacheWriteInputTokens) * cacheWriteInput
        let value = (inputCost * (long ? contextTier!.inputMultiplier : 1)
            + Double(usage.outputTokens) * output * (long ? contextTier!.outputMultiplier : 1)) * multiplier / 1_000_000
        return value.isFinite ? value : nil
    }
}

struct PricingCard: Codable, Sendable {
    var version: String
    var verifiedAt: String
    var sources: [String]
    var conditions: [String]
    var models: [String: PricingRate]
    var aliases: [String: String]

    var metadata: PricingCardMetadata {
        PricingCardMetadata(version: version, verifiedAt: verifiedAt, sources: sources, conditions: conditions)
    }

    func canonical(_ model: String?) -> String? {
        guard let raw = model else { return nil }
        if models[raw] != nil { return raw }
        if let target = aliases[raw] { return target }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if normalized != raw {
            if models[normalized] != nil { return normalized }
            if let target = aliases[normalized] { return target }
        }
        guard let base = Self.stripDatedSnapshotSuffix(normalized) else { return nil }
        let target = aliases[base] ?? base
        return models[target]?.datedSnapshots == true ? target : nil
    }

    private static func stripDatedSnapshotSuffix(_ raw: String) -> String? {
        let utf8 = raw.utf8
        guard utf8.count > 11 else { return nil }
        let start = utf8.index(utf8.endIndex, offsetBy: -11)
        func byte(_ offset: Int) -> UInt8 { utf8[utf8.index(start, offsetBy: offset)] }
        func isDigit(_ value: UInt8) -> Bool { value >= 0x30 && value <= 0x39 }
        guard byte(0) == 0x2D,
              isDigit(byte(1)), isDigit(byte(2)), isDigit(byte(3)), isDigit(byte(4)),
              byte(5) == 0x2D,
              isDigit(byte(6)), isDigit(byte(7)),
              byte(8) == 0x2D,
              isDigit(byte(9)), isDigit(byte(10))
        else { return nil }
        return String(raw[..<start])
    }

    func rate(_ model: String?) -> PricingRate? { canonical(model).flatMap { models[$0] } }

}

struct PricingDocument: Codable, Sendable {
    var schemaVersion: Int
    var api: PricingCard
    var credits: PricingCard
}

struct PricingSnapshot: Sendable {
    struct ResolvedModel: Sendable {
        static let unpricedSignature = "pricing-v4|unpriced|unpriced"
        static let unpriced = ResolvedModel(
            apiCanonical: nil,
            apiRate: nil,
            creditCanonical: nil,
            creditRate: nil,
            signature: unpricedSignature,
            isAutoReview: false
        )

        let apiCanonical: String?
        let apiRate: PricingRate?
        let creditCanonical: String?
        let creditRate: PricingRate?
        let signature: String
        let isAutoReview: Bool

        var apiNeedsContext: Bool { apiRate?.needsContext == true }
        var creditNeedsContext: Bool { creditRate?.needsContext == true }

        func estimateAPI(usage: TokenUsage, requestInputTokens: Int64?) -> Double? {
            apiRate?.estimate(usage, requestInput: requestInputTokens)
        }

        func estimateCredits(usage: TokenUsage, requestInputTokens: Int64?, serviceTier: String?) -> Double? {
            guard let rate = creditRate,
                  let multiplier = Self.serviceTierMultiplier(rate: rate, serviceTier: serviceTier)
            else { return nil }
            guard rate.cacheWriteInputUnverified != true || usage.cacheWriteInputTokens == 0 else { return nil }
            return rate.estimate(usage, requestInput: requestInputTokens, multiplier: multiplier)
        }

        func creditUnpricedReason(usage: TokenUsage, requestInputTokens: Int64?, serviceTier: String?) -> String {
            guard usage.hasCompleteBreakdown else { return "incompleteTokenBreakdown" }
            guard let rate = creditRate else { return "unknownModel" }
            if Self.serviceTierMultiplier(rate: rate, serviceTier: serviceTier) == nil { return "unknownServiceTier" }
            if rate.cacheWriteInputUnverified == true && usage.cacheWriteInputTokens > 0 { return "unverifiedCacheWrite" }
            return "unsupportedContext"
        }

        private static func serviceTierMultiplier(rate: PricingRate, serviceTier: String?) -> Double? {
            guard let tiers = rate.serviceTiers else { return nil }
            guard let serviceTier else { return tiers["standard"] }
            if let direct = tiers[serviceTier] { return direct }
            return tiers[serviceTier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        }
    }

    let document: PricingDocument
    let effectiveCreditRates: [String: PricingRate]
    let metadata: UsagePricingMetadata
    let apiSignatures: [String: String]
    let creditSignatures: [String: String]
    let resolvedModels: [String: ResolvedModel]

    func creditRate(_ model: String?) -> PricingRate? {
        resolved(for: model).creditRate
    }

    func resolved(for model: String?) -> ResolvedModel {
        guard let model else { return .unpriced }
        if let cached = resolvedModels[model] { return cached }
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return .unpriced }
        if let cached = resolvedModels[normalized] { return cached }
        return Self.resolveUncached(
            normalizedModel: normalized,
            document: document,
            effectiveCreditRates: effectiveCreditRates,
            apiSignatures: apiSignatures,
            creditSignatures: creditSignatures
        )
    }

    static func resolveUncached(
        normalizedModel: String,
        document: PricingDocument,
        effectiveCreditRates: [String: PricingRate],
        apiSignatures: [String: String],
        creditSignatures: [String: String]
    ) -> ResolvedModel {
        let apiCanonical = document.api.canonical(normalizedModel)
        let creditCanonical = document.credits.canonical(normalizedModel)
        let isAutoReview = normalizedModel == AutoReviewBillingPolicy.model
        if apiCanonical == nil && creditCanonical == nil && !isAutoReview {
            return .unpriced
        }
        let apiSig = apiCanonical.flatMap { apiSignatures[$0] } ?? "unpriced"
        let creditSig = creditCanonical.flatMap { creditSignatures[$0] } ?? "unpriced"
        let exemption = isAutoReview ? "|\(AutoReviewBillingPolicy.identifier)" : ""
        return ResolvedModel(
            apiCanonical: apiCanonical,
            apiRate: apiCanonical.flatMap { document.api.models[$0] },
            creditCanonical: creditCanonical,
            creditRate: creditCanonical.flatMap { effectiveCreditRates[$0] },
            signature: "pricing-v4|\(apiSig)|\(creditSig)\(exemption)",
            isAutoReview: isAutoReview
        )
    }
}

private final class BuiltinSnapshotCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: (snapshot: PricingSnapshot, validUntil: Date)?

    func snapshot(at now: Date, build: () -> (PricingSnapshot, Date)) -> PricingSnapshot {
        lock.lock()
        if let cached, now < cached.validUntil {
            lock.unlock()
            return cached.snapshot
        }
        lock.unlock()
        let fresh = build()
        lock.lock()
        cached = fresh
        lock.unlock()
        return fresh.0
    }
}

enum PricingCatalog {
    static let maximumBytes = 1_048_576
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Codex Rate Limits Bar/pricing.json")

    private static let builtinDocument: PricingDocument = {
        do {
            let installed = Bundle.main.resourceURL.map { $0.appendingPathComponent("CodexRateLimitsBar_CodexRateLimitsCore.bundle") }
                .flatMap { Bundle(url: $0)?.url(forResource: "pricing", withExtension: "json") }
            guard let url = installed ?? Bundle.module.url(forResource: "pricing", withExtension: "json") else {
                throw RuntimeError("Bundled pricing.json is missing")
            }
            return try decode(Data(contentsOf: url))
        } catch { fatalError("Invalid bundled pricing: \(error)") }
    }()

    private static let builtinDocumentFingerprint: String = digest(builtinDocument)
    private static let builtinAPISignatures: [String: String] = Dictionary(
        uniqueKeysWithValues: builtinDocument.api.models.map { ($0.key, $0.key + "/" + digest($0.value)) }
    )
    private static let builtinPromotionCutoffs: [Date] = {
        var cutoffs: Set<Date> = []
        for rate in builtinDocument.credits.models.values {
            for promotion in (rate.serviceTierPromotions ?? [:]).values {
                if let end = SharedFormatters.parseISO8601(promotion.endsAt) {
                    cutoffs.insert(end)
                }
            }
        }
        return cutoffs.sorted()
    }()
    private static let builtinCache = BuiltinSnapshotCache()

    static var builtin: PricingSnapshot {
        let now = Date()
        return builtinCache.snapshot(at: now) {
            let nextCutoff = builtinPromotionCutoffs.first { $0 > now } ?? .distantFuture
            let built = snapshot(
                builtinDocument,
                source: "builtin",
                path: nil,
                error: nil,
                now: now,
                precomputedDocumentFingerprint: builtinDocumentFingerprint,
                precomputedAPISignatures: builtinAPISignatures
            )
            return (built, nextCutoff)
        }
    }

    // Pin one immutable document throughout a scan, including replay and
    // aggregation. Parallel callers cannot change another scan's price rules.
    @TaskLocal static var current: PricingSnapshot = builtin

    static func load(environment: [String: String] = ProcessInfo.processInfo.environment) -> PricingSnapshot {
        let explicit = environment["CODEX_PRICING_FILE"]
        let url = explicit.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? defaultURL
        do {
            let document = try read(url)
            return snapshot(document, source: "custom", path: url.path, error: nil)
        } catch {
            let missing = (error as NSError).domain == NSCocoaErrorDomain
                && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains((error as NSError).code)
            if explicit == nil && missing { return builtin }
            return snapshot(
                builtinDocument,
                source: "builtin",
                path: url.path,
                error: "Custom pricing rejected; using built-in rates. \(error.localizedDescription)",
                precomputedDocumentFingerprint: builtinDocumentFingerprint,
                precomputedAPISignatures: builtinAPISignatures
            )
        }
    }

    static func read(_ url: URL) throws -> PricingDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        return try decode(data)
    }

    static func snapshot(
        _ document: PricingDocument,
        source: String,
        path: String?,
        error: String?,
        now: Date = Date(),
        precomputedDocumentFingerprint: String? = nil,
        precomputedAPISignatures: [String: String]? = nil
    ) -> PricingSnapshot {
        // Freeze effective rates for the whole scan. Keep the authored card for export and health checks.
        var activePromotions: [String: [String: Double]] = [:]
        let effectiveCreditRates = document.credits.models.mapValues { rate in
            var effective = rate
            for (tier, promotion) in rate.serviceTierPromotions ?? [:] {
                if let end = SharedFormatters.parseISO8601(promotion.endsAt), now < end {
                    effective.serviceTiers?[tier] = promotion.multiplier
                }
            }
            effective.serviceTierPromotions = nil
            return effective
        }
        for (model, rate) in effectiveCreditRates where rate.serviceTiers != document.credits.models[model]?.serviceTiers {
            activePromotions[model] = rate.serviceTiers
        }
        let documentFingerprint = precomputedDocumentFingerprint ?? digest(document)
        let fingerprint = activePromotions.isEmpty ? documentFingerprint : digest([documentFingerprint, digest(activePromotions)])
        let apiSignatures = precomputedAPISignatures ?? Dictionary(
            uniqueKeysWithValues: document.api.models.map { ($0.key, $0.key + "/" + digest($0.value)) }
        )
        let creditSignatures = Dictionary(
            uniqueKeysWithValues: effectiveCreditRates.map { ($0.key, $0.key + "/" + digest($0.value)) }
        )
        var knownNames = Set<String>()
        knownNames.formUnion(document.api.models.keys)
        knownNames.formUnion(document.api.aliases.keys)
        knownNames.formUnion(document.credits.models.keys)
        knownNames.formUnion(document.credits.aliases.keys)
        knownNames.insert(AutoReviewBillingPolicy.model)
        let resolvedModels = Dictionary(uniqueKeysWithValues: knownNames.map { name in
            (name, PricingSnapshot.resolveUncached(
                normalizedModel: name,
                document: document,
                effectiveCreditRates: effectiveCreditRates,
                apiSignatures: apiSignatures,
                creditSignatures: creditSignatures
            ))
        })
        return PricingSnapshot(
            document: document,
            effectiveCreditRates: effectiveCreditRates,
            metadata: UsagePricingMetadata(
                source: source,
                configurationPath: path,
                configurationError: error,
                fingerprint: fingerprint,
                basis: "current-rates",
                api: document.api.metadata,
                credits: document.credits.metadata
            ),
            apiSignatures: apiSignatures,
            creditSignatures: creditSignatures,
            resolvedModels: resolvedModels
        )
    }

    static func digest<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try! encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    static func decode(_ data: Data) throws -> PricingDocument {
        guard data.count <= maximumBytes else { throw RuntimeError("Pricing file exceeds 1 MB") }
        // Reject misspelled settings instead of silently ignoring price rules.
        let object = try JSONSerialization.jsonObject(with: data)
        try rejectDuplicateKeys(data)
        func fields(_ value: Any?, allowed: Set<String>, at path: String) throws -> [String: Any] {
            guard let dictionary = value as? [String: Any] else { throw RuntimeError("\(path) must be an object") }
            let unknown = Set(dictionary.keys).subtracting(allowed)
            guard unknown.isEmpty else { throw RuntimeError("Unknown field at \(path): \(unknown.sorted().joined(separator: ", "))") }
            return dictionary
        }
        let root = try fields(object, allowed: ["schemaVersion", "api", "credits"], at: "pricing")
        for kind in ["api", "credits"] {
            let card = try fields(root[kind], allowed: ["version", "verifiedAt", "sources", "conditions", "models", "aliases"], at: kind)
            guard let models = card["models"] as? [String: Any] else { throw RuntimeError("\(kind).models must be an object") }
            for (model, value) in models {
                let path = "\(kind).models.\(model)"
                let rate = try fields(value, allowed: ["input", "cachedInput", "cacheWriteInput", "output", "datedSnapshots", "contextTier", "maximumInputTokens", "serviceTiers", "cacheWriteInputUnverified", "serviceTierPromotions"], at: path)
                if let tier = rate["contextTier"], !(tier is NSNull) {
                    _ = try fields(tier, allowed: ["threshold", "inputMultiplier", "outputMultiplier"], at: path + ".contextTier")
                }
                if let promotions = rate["serviceTierPromotions"] as? [String: Any] {
                    for (tier, promotion) in promotions {
                        _ = try fields(promotion, allowed: ["multiplier", "endsAt"], at: path + ".serviceTierPromotions." + tier)
                    }
                }
            }
        }
        let document: PricingDocument
        do { document = try JSONDecoder().decode(PricingDocument.self, from: data) }
        catch { throw RuntimeError("Invalid pricing value: \(error)") }
        guard document.schemaVersion == 1 else { throw RuntimeError("Unsupported pricing schemaVersion: \(document.schemaVersion)") }
        for (kind, card) in [("api", document.api), ("credits", document.credits)] {
            func require(_ condition: Bool, _ message: String) throws {
                if !condition { throw RuntimeError("\(kind): \(message)") }
            }
            func validName(_ name: String) -> Bool {
                !name.isEmpty && name.count <= 200 && name == name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            }
            let formatter = ISO8601DateFormatter()
            let date = formatter.date(from: card.verifiedAt + "T00:00:00Z")
            try require(card.verifiedAt.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
                && date.map { formatter.string(from: $0).hasPrefix(card.verifiedAt + "T") } == true, "verifiedAt must be a valid YYYY-MM-DD date")
            try require(!card.version.isEmpty && card.version.count <= 100 && !card.version.contains(where: { $0.isNewline }), "invalid version")
            try require(!card.sources.isEmpty && card.sources.allSatisfy { value in
                let url = URL(string: value)
                return ["https", "http"].contains(url?.scheme) && url?.host != nil
            }, "sources must contain HTTP(S) URLs")
            try require(!card.conditions.isEmpty && card.conditions.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, "conditions must describe the rates")
            try require(card.models.count <= 1000 && card.aliases.count <= 1000, "too many models or aliases")
            for (name, rate) in card.models {
                try require(validName(name), "invalid model name: \(name)")
                try require([rate.input, rate.cachedInput, rate.cacheWriteInput, rate.output].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1_000_000_000 }, "invalid rate for \(name)")
                if let maximum = rate.maximumInputTokens { try require(maximum > 0, "invalid context maximum for \(name)") }
                if let tier = rate.contextTier {
                    try require(tier.threshold > 0 && [tier.inputMultiplier, tier.outputMultiplier].allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1000 }, "invalid context tier for \(name)")
                    try require(rate.maximumInputTokens.map { $0 > tier.threshold } ?? true, "context maximum must exceed tier threshold for \(name)")
                }
                if kind == "api" {
                    try require(rate.serviceTiers == nil, "API equivalents use Standard rates; serviceTiers belongs to credits")
                    try require(rate.cacheWriteInputUnverified == nil, "cacheWriteInputUnverified belongs to credits")
                    try require(rate.serviceTierPromotions == nil, "serviceTierPromotions belongs to credits")
                }
                else {
                    try require(rate.serviceTiers?["standard"] == 1, "credits requires serviceTiers.standard = 1 for \(name)")
                    try require(rate.serviceTiers?.allSatisfy { validName($0.key) && $0.value.isFinite && $0.value > 0 && $0.value <= 1000 } == true, "invalid service tier for \(name)")
                    for (tier, promotion) in rate.serviceTierPromotions ?? [:] {
                        let end = formatter.date(from: promotion.endsAt)
                        try require(tier != "standard" && tier != "default" && rate.serviceTiers?[tier] != nil
                            && promotion.multiplier.isFinite && promotion.multiplier > 0 && promotion.multiplier <= 1000
                            && end.map { formatter.string(from: $0) == promotion.endsAt } == true,
                            "invalid service tier promotion for \(name)/\(tier); endsAt must be a UTC timestamp")
                    }
                }
            }
            for (alias, target) in card.aliases {
                try require(validName(alias) && card.models[alias] == nil && card.models[target] != nil,
                            "alias \(alias) must point directly to a model and cannot shadow one")
            }
        }
        return document
    }

    private static func rejectDuplicateKeys(_ data: Data) throws {
        // Foundation accepts duplicate keys. Validate their uniqueness before
        // decoding prices, including keys written with JSON Unicode escapes.
        // JSONSerialization above has already validated the document grammar.
        let bytes = Array(data)
        var scopes: [Set<String>] = []
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x7B: scopes.append([])
            case 0x7D: scopes.removeLast()
            case 0x22:
                let start = index
                index += 1
                while index < bytes.count {
                    if bytes[index] == 0x5C { index += 2; continue }
                    if bytes[index] == 0x22 { break }
                    index += 1
                }
                var next = index + 1
                while next < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[next]) { next += 1 }
                if next < bytes.count, bytes[next] == 0x3A, !scopes.isEmpty {
                    let key = try JSONDecoder().decode(String.self, from: Data(bytes[start...index]))
                    let scope = scopes.count - 1
                    guard scopes[scope].insert(key).inserted else { throw RuntimeError("Duplicate pricing key: \(key)") }
                }
            default: break
            }
            index += 1
        }
    }
}
