import Foundation
import XCTest
@testable import CodexRateLimitsCore

// Release examples are hand-calculated expectations, never generated from the
// bundled document. See docs/pricing.md for sources, review gaps and arithmetic.
final class PricingReleaseTests: XCTestCase {
    func testCacheWriteReleaseExamplesCoverEveryRetainedAPIModel() throws {
        // 100K input tokens, all written once: older models pay ordinary input,
        // while the separately reviewed newer rows retain their write premium.
        let examples: [(String, Double)] = [
            ("gpt-6.2-astra", 1.0), ("gpt-6.2-sol", 0.25),
            ("gpt-6-astra", 1.25), ("gpt-6.1-sol", 0.25), ("gpt-6-sol", 0.25),
            ("gpt-6-luna", 0.0125), ("gpt-5.6-sol", 0.5), ("gpt-5.6-terra", 0.25),
            ("gpt-5.6-luna", 0.025), ("gpt-5.6-cyber", 1.5625),
            ("gpt-5.5", 0.5), ("gpt-5.4", 0.25), ("gpt-5.4-mini", 0.075),
            ("gpt-5.3-codex", 0.175), ("gpt-5.3-chat-latest", 0.175),
            ("gpt-5.2-codex", 0.175), ("gpt-5.2-chat-latest", 0.175), ("gpt-5.2", 0.175),
            ("gpt-5.1-codex-max", 0.125), ("gpt-5.1-codex-mini", 0.025),
            ("gpt-5.1-codex", 0.125), ("gpt-5-codex", 0.125), ("gpt-5", 0.125)
        ]
        XCTAssertEqual(Set(examples.map { $0.0 }), Set(PricingCatalog.builtin.document.api.models.keys))
        let usage = TokenUsage(inputTokens: 100_000, cacheWriteInputTokens: 100_000, totalTokens: 100_000)
        try PricingCatalog.$current.withValue(PricingCatalog.builtin) {
            for (model, expected) in examples {
                XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: usage, model: model,
                    requestInputTokens: 100_000)), expected, accuracy: 1e-12, model)
            }
        }
    }

    func testLegacyCacheWritesMixedWithReadsAndOutputUseOrdinaryInputAtContextBoundary() throws {
        // At 100K: 40K ordinary + 20K written + 40K cached + 5K output.
        // Reasoning is already included in output, and writes are not additive.
        let cases: [(Int64, Double, Double)] = [
            (100_000, 0.47, 0.235), (272_000, 1.33, 0.665), (272_001, 2.58501, 1.292505)
        ]
        for (input, gpt55, gpt54) in cases {
            for (model, expected) in [("gpt-5.5", gpt55), ("gpt-5.4", gpt54)] {
                for writes: Int64 in [0, 20_000] {
                    let usage = TokenUsage(inputTokens: input, cachedInputTokens: 40_000,
                        cacheWriteInputTokens: writes, outputTokens: 5_000, reasoningOutputTokens: 4_000,
                        totalTokens: input + 5_000)
                    XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: usage, model: model,
                        requestInputTokens: input)), expected, accuracy: 1e-12, "\(model), \(input), \(writes)")
                }
            }
        }
        for (model, expected) in [("gpt-5.5", 0.05), ("gpt-5.4", 0.025)] {
            let read = TokenUsage(inputTokens: 100_000, cachedInputTokens: 100_000, totalTokens: 100_000)
            XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: read, model: model,
                requestInputTokens: 100_000)), expected, accuracy: 1e-12)
        }
    }

    func testLegacyCacheWriteCorrectionPreservesExplicitCoverageAndCreditUncertainty() throws {
        let writes = TokenUsage(inputTokens: 100_000, cacheWriteInputTokens: 100_000, totalTokens: 100_000)
        for (model, expected) in [(" GPT-5.5 ", 0.5), ("gpt-5.4", 0.25), ("gpt-5.4-2026-03-05", 0.25)] {
            XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: writes, model: model,
                requestInputTokens: 100_000)), expected, accuracy: 1e-12)
            XCTAssertNil(CodexCreditEstimator.estimate(usage: writes, model: model,
                requestInputTokens: 100_000, serviceTier: "standard"))
            XCTAssertEqual(CodexCreditEstimator.unpricedReason(usage: writes, model: model,
                requestInputTokens: 100_000, serviceTier: "standard"), "unverifiedCacheWrite")
        }
        for unknown in ["gpt-5.5-pro", "gpt-5.4-experimental", "gpt-5.5-latest"] {
            XCTAssertNil(TokenCostEstimator.estimateUSD(usage: writes, model: unknown, requestInputTokens: 100_000))
        }
        var custom = PricingCatalog.builtin.document
        custom.api.models["gpt-5.5"]?.cacheWriteInput = 6.25
        custom.api.aliases["private-write-contract"] = "gpt-5.5"
        let configured = PricingCatalog.snapshot(try PricingCatalog.decode(JSONEncoder().encode(custom)),
            source: "custom", path: nil, error: nil)
        PricingCatalog.$current.withValue(configured) {
            XCTAssertEqual(TokenCostEstimator.estimateUSD(usage: writes, model: "private-write-contract",
                requestInputTokens: 100_000), 0.625, "Explicit custom rates must not be silently corrected")
        }
    }

    func testStandardReleaseExamplesCoverEveryRetainedModel() throws {
        let examples: [(String, Double, Double?)] = [
            ("gpt-6.2-astra", 0.392, 9.8),
            ("gpt-6.2-sol", 0.098, 2.45),
            ("gpt-6-astra", 0.53, 13.25),
            ("gpt-6.1-sol", 0.098, 2.45),
            ("gpt-6-sol", 0.106, 2.65),
            ("gpt-6-luna", 0.0053, 0.1325),
            ("gpt-5.6-sol", 0.212, 5.3),
            ("gpt-5.6-terra", 0.116, 2.9),
            ("gpt-5.6-luna", 0.0116, 0.29),
            ("gpt-5.6-cyber", 0.725, 18.125),
            ("gpt-5.5", 0.29, 7.25),
            ("gpt-5.4", 0.145, 3.625),
            ("gpt-5.4-mini", 0.0435, 1.09),
            ("gpt-5.3-codex", 0.119, 2.975),
            ("gpt-5.3-chat-latest", 0.119, nil),
            ("gpt-5.2-codex", 0.119, nil),
            ("gpt-5.2-chat-latest", 0.119, nil),
            ("gpt-5.2", 0.119, 2.975),
            ("gpt-5.1-codex-max", 0.085, nil),
            ("gpt-5.1-codex-mini", 0.017, nil),
            ("gpt-5.1-codex", 0.085, nil),
            ("gpt-5-codex", 0.085, nil),
            ("gpt-5", 0.085, nil)
        ]
        let builtin = PricingCatalog.builtin
        XCTAssertEqual(Set(examples.map { $0.0 }), Set(builtin.document.api.models.keys))
        XCTAssertEqual(Set(examples.filter { $0.2 != nil }.map { $0.0 }), Set(builtin.document.credits.models.keys))
        let usage = TokenUsage(inputTokens: 100_000, cachedInputTokens: 80_000,
                               outputTokens: 5_000, totalTokens: 105_000)
        try PricingCatalog.$current.withValue(builtin) {
            for (model, api, credits) in examples {
                XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: usage, model: model,
                    requestInputTokens: 100_000)), api, accuracy: 1e-12, model)
                let actual = CodexCreditEstimator.estimate(usage: usage, model: model,
                    requestInputTokens: 100_000, serviceTier: "standard")
                if let credits { XCTAssertEqual(try XCTUnwrap(actual), credits, accuracy: 1e-12, model) }
                else { XCTAssertNil(actual, model) }
            }
        }
    }

    func testPurchasedCreditModesUseIndependentAmountsAndExplicitCoverage() throws {
        let examples: [(String, Double)] = [
            ("gpt-6.2-astra", 19.6), ("gpt-6.2-sol", 4.9),
            ("gpt-6-astra", 26.5), ("gpt-6.1-sol", 4.9), ("gpt-6-sol", 5.3),
            ("gpt-6-luna", 0.265), ("gpt-5.6-sol", 10.6), ("gpt-5.6-terra", 5.8),
            ("gpt-5.6-luna", 0.58), ("gpt-5.5", 14.5), ("gpt-5.4", 7.25)
        ]
        let usage = TokenUsage(inputTokens: 100_000, cachedInputTokens: 80_000,
                               outputTokens: 5_000, totalTokens: 105_000)
        try PricingCatalog.$current.withValue(PricingCatalog.builtin) {
            for (model, expected) in examples {
                for mode in ["fast", "priority"] {
                    XCTAssertEqual(try XCTUnwrap(CodexCreditEstimator.estimate(usage: usage, model: model,
                        requestInputTokens: 100_000, serviceTier: mode)), expected, accuracy: 1e-12, model)
                }
            }
            XCTAssertEqual(try XCTUnwrap(CodexCreditEstimator.estimate(usage: usage, model: "gpt-6-astra",
                requestInputTokens: 100_000, serviceTier: "ultrafast")), 79.5, accuracy: 1e-12)
            for (model, rate) in PricingCatalog.builtin.document.credits.models {
                let ultrafast = ["gpt-6-astra", "gpt-6.2-astra", "gpt-6.2-sol"].contains(model)
                let modes = ultrafast ? ["standard", "default", "fast", "priority", "ultrafast"]
                    : examples.contains { $0.0 == model } ? ["standard", "default", "fast", "priority"] : ["standard", "default"]
                XCTAssertEqual(Set(rate.serviceTiers?.keys.map { $0 } ?? []), Set(modes), model)
            }
        }
    }

    func testGPT62APIContextBoundaryAndPurchasedCreditCoverage() throws {
        for (input, astra, sol) in [(Int64(272_000), 1.808, 0.452), (272_001, 3.516016, 0.879004)] {
            let writes = TokenUsage(inputTokens: input, cachedInputTokens: 80_000,
                cacheWriteInputTokens: 20_000, outputTokens: 5_000, totalTokens: input + 5_000)
            for (model, expected) in [("gpt-6.2-astra", astra), ("gpt-6.2-sol", sol)] {
                XCTAssertEqual(try XCTUnwrap(TokenCostEstimator.estimateUSD(usage: writes, model: model,
                    requestInputTokens: input)), expected, accuracy: 1e-12, model)
                XCTAssertNil(CodexCreditEstimator.estimate(usage: writes, model: model,
                    requestInputTokens: input, serviceTier: "standard"))
                XCTAssertEqual(CodexCreditEstimator.unpricedReason(usage: writes, model: model,
                    requestInputTokens: input, serviceTier: "standard"), "unverifiedCacheWrite")
            }
        }
        let noWrites = TokenUsage(inputTokens: 300_000, cachedInputTokens: 80_000,
            outputTokens: 5_000, totalTokens: 305_000)
        for (model, expected) in [("gpt-6.2-astra", 49.8), ("gpt-6.2-sol", 12.45)] {
            XCTAssertEqual(try XCTUnwrap(CodexCreditEstimator.estimate(usage: noWrites, model: model,
                requestInputTokens: 300_000, serviceTier: "standard")), expected, accuracy: 1e-12, model)
        }
        for card in [PricingCatalog.builtin.document.api, PricingCatalog.builtin.document.credits] {
            XCTAssertEqual(card.canonical(" GPT-6.2-ASTRA "), "gpt-6.2-astra")
            XCTAssertEqual(card.canonical("GPT-6.2-SOL"), "gpt-6.2-sol")
            for unlisted in ["gpt-6.2", "gpt-6.2-astra-2026-11-18", "gpt-6.2-sol-latest"] {
                XCTAssertNil(card.canonical(unlisted), unlisted)
            }
        }
    }

    func testGPT62UltrafastPromotionEndsAtPacificMidnight() throws {
        let document = PricingCatalog.builtin.document
        let cutoff = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-03-01T08:00:00Z"))
        func snapshot(at time: Date) -> PricingSnapshot {
            PricingCatalog.snapshot(document, source: "builtin", path: nil, error: nil, now: time)
        }
        let promotional = snapshot(at: cutoff.addingTimeInterval(-1))
        let regular = snapshot(at: cutoff)
        XCTAssertEqual(promotional.apiSignatures, regular.apiSignatures)
        XCTAssertNotEqual(promotional.metadata.fingerprint, regular.metadata.fingerprint)
        XCTAssertEqual(Set(regular.creditSignatures.keys.filter {
            promotional.creditSignatures[$0] != regular.creditSignatures[$0]
        }), ["gpt-6.2-astra", "gpt-6.2-sol"])

        let usage = TokenUsage(inputTokens: 100_000, cachedInputTokens: 80_000,
            outputTokens: 5_000, totalTokens: 105_000)
        for (pricing, astra, sol) in [(promotional, 29.4, 7.35), (regular, 58.8, 14.7)] {
            try PricingCatalog.$current.withValue(pricing) {
                for (model, expected) in [("gpt-6.2-astra", astra), ("gpt-6.2-sol", sol)] {
                    XCTAssertEqual(try XCTUnwrap(CodexCreditEstimator.estimate(usage: usage, model: model,
                        requestInputTokens: 100_000, serviceTier: "ultrafast")), expected, accuracy: 1e-12, model)
                }
            }
        }
    }
}
