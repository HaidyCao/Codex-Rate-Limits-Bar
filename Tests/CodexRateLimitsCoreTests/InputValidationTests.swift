import Foundation
import XCTest
@testable import CodexRateLimitsCore

final class InputValidationTests: XCTestCase {
    func testMissingOrInconsistentTokenBreakdownRemainsUnpriced() throws {
        for fields in [
            ["total_tokens": 1000],
            ["total_tokens": 1000, "input_tokens": 100],
            ["total_tokens": 1000, "input_tokens": 1000, "cached_input_tokens": 1001],
            ["total_tokens": 1000, "input_tokens": 1000, "cached_input_tokens": 600, "cache_write_input_tokens": 500],
            ["total_tokens": 1000, "cached_input_tokens": Int.max, "cache_write_input_tokens": Int.max],
            ["total_tokens": 1000, "output_tokens": 1000, "reasoning_output_tokens": 1001]
        ] {
            let usage = try XCTUnwrap(TokenUsage.from(fields))
            var costs = TokenCostAccumulator()
            costs.add(usage: usage, model: "gpt-5.6-sol", requestInputTokens: 100, serviceTier: "standard")
            XCTAssertNil(costs.estimate().estimatedCostUSD)
            XCTAssertNil(costs.creditEstimate().estimatedCredits)
            XCTAssertEqual(costs.estimate().unpricedTokens, 1000)
            XCTAssertEqual(costs.creditEstimate().coveragePercent, 0)
            XCTAssertEqual(Set(costs.unpricedUsage().map(\.reason)), ["incompleteTokenBreakdown"])
            var weekly = WeeklyCostBucket()
            weekly.add(usage: usage, model: "gpt-5.6-sol", requestInput: 100, tier: "standard")
            XCTAssertEqual(weekly.unpricedTokens, 1000)
        }
    }

    func testOmittedZeroComponentsAndConfirmedZeroRemainPriceable() throws {
        for fields in [["total_tokens": 0], ["input_tokens": 1000, "total_tokens": 1000],
                       ["output_tokens": 1000, "total_tokens": 1000]] {
            let usage = try XCTUnwrap(TokenUsage.from(fields))
            XCTAssertNotNil(TokenCostEstimator.estimateUSD(usage: usage, model: "gpt-5.6-sol"))
        }
    }

    func testIncompleteCumulativeSamplesCannotProduceApparentlyPricedDelta() throws {
        let previous = try XCTUnwrap(TokenUsage.from(["total_tokens": 1000]))
        let current = try XCTUnwrap(TokenUsage.from(["total_tokens": 1500, "input_tokens": 500]))
        let delta = try XCTUnwrap(LocalUsageLog.positiveDelta(previous, current, sameSession: true))
        XCTAssertEqual(delta.totalTokens, 500)
        let restored = try JSONDecoder().decode(TokenUsage.self, from: JSONEncoder().encode(delta))
        XCTAssertNil(TokenCostEstimator.estimateUSD(usage: restored, model: "gpt-5.6-sol"))
    }

    func testMissingAndInvalidPercentAreUnavailableWhileZeroIsFull() {
        for value: Any in [NSNull(), true, -1, 101, 12.5, "unknown"] {
            let payload = quota(["usedPercent": value, "windowDurationMins": 10080])
            XCTAssertNil(payload.selectedRateLimit?.weeklyWindow)
            XCTAssertEqual(payload.display?.primaryLabel, "W --")
            XCTAssertEqual(RefreshOutcome.official(payload)[.quota]?.phase, .unavailable)
        }
        XCTAssertNil(quota(["windowDurationMins": 10080]).selectedRateLimit?.weeklyWindow)
        let zero = quota(["usedPercent": 0, "windowDurationMins": 10080])
        XCTAssertEqual(zero.selectedRateLimit?.weeklyWindow?.remainingPercent, 100)
        XCTAssertEqual(RefreshOutcome.official(zero)[.quota]?.phase, .success)
    }

    func testInvalidResetCountDoesNotBecomeZero() {
        for value: Any in [-1, true, 1.5, "invalid"] {
            let result = OfficialResponseNormalizer.normalizeResetCreditsResponse(["availableCount": value, "credits": []])
            XCTAssertNil(result.availableCount)
        }
        XCTAssertEqual(OfficialResponseNormalizer.normalizeResetCreditsResponse(["credits": []]).availableCount, 0)
    }

    func testIntegerConversionRejectsOverflowNonFiniteFractionsAndBooleans() throws {
        let json = try JSONSerialization.jsonObject(with: Data("[1e100,-1e100,1.5,true,9223372036854775808]".utf8)) as! [Any]
        for value in json + [Double.infinity, Double.nan, NSNull()] { XCTAssertNil(intValue(value)) }
        XCTAssertEqual(intValue(Int.max), Int.max)
        XCTAssertEqual(intValue(String(Int.min)), Int.min)
        XCTAssertEqual(intValue(42.0), 42)
        XCTAssertEqual(intValue("10080"), 10080)
        for value in json {
            XCTAssertNil(quota(["usedPercent": value, "windowDurationMins": 10080]).selectedRateLimit?.weeklyWindow)
        }
    }

    func testMalformedDatesAreDroppedWithoutLosingAValidPercentage() {
        for value: Any in [1e100, -1, true, Int.max, "NaN"] {
            let payload = quota(["usedPercent": 30, "windowDurationMins": 10080, "resetsAt": value])
            XCTAssertEqual(payload.selectedRateLimit?.weeklyWindow?.remainingPercent, 70)
            XCTAssertNil(payload.selectedRateLimit?.weeklyWindow?.resetDate)
            let reset = OfficialResponseNormalizer.normalizeResetCreditsResponse(["credits": [["status": "available", "expiresAt": value]]])
            XCTAssertNil(reset.credits.first?.expiresAtIso)
            XCTAssertNil(reset.credits.first?.neverExpires)
        }
        for value: Any in [0, -1, true, 1.5, 1e100, Int.max] {
            let payload = quota(["usedPercent": 30, "windowDurationMins": value])
            XCTAssertNil(payload.selectedRateLimit?.primary?.windowDurationMins)
            XCTAssertNil(payload.selectedRateLimit?.weeklyWindow)
        }
        for value in [1_800_000_000, 1_800_000_000_000] {
            let reset = OfficialResponseNormalizer.normalizeResetCreditsResponse(["credits": [["expiresAt": value]]])
            XCTAssertEqual(parseIsoDate(reset.credits.first?.expiresAtIso)?.timeIntervalSince1970, 1_800_000_000)
        }
    }

    func testInvalidBalancesAndUnlimitedFlagsDoNotReportSuccess() {
        for value: Any in [true, -1, "NaN", "Infinity", Double.infinity] {
            let payload = OfficialResponseNormalizer.normalizeRateLimitResponse(["rateLimits": [
                "credits": ["balance": value, "unlimited": 2]]])
            XCTAssertNil(payload.selectedRateLimit?.credits?.balance)
            XCTAssertEqual(RefreshOutcome.official(payload)[.credits]?.phase, .unavailable)
        }
        let zero = OfficialResponseNormalizer.normalizeRateLimitResponse(["rateLimits": ["credits": ["balance": "0"]]])
        XCTAssertEqual(RefreshOutcome.official(zero)[.credits]?.phase, .success)
        let unlimited = OfficialResponseNormalizer.normalizeRateLimitResponse(["rateLimits": ["credits": ["unlimited": true]]])
        XCTAssertEqual(RefreshOutcome.official(unlimited)[.credits]?.phase, .success)
    }

    func testJSONValuePreservesZeroAndOneNumbersSeparatelyFromBooleans() throws {
        let rawJSON = Data(#"{"zero":0,"one":1,"zeroFloat":0.0,"oneFloat":1.0,"yes":true,"no":false,"list":[0,1,true,false,null,"1"]}"#.utf8)
        let parsed = try JSONSerialization.jsonObject(with: rawJSON)
        let converted = JSONValue.from(parsed)
        let expected: JSONValue = .object([
            "zero": .number(0),
            "one": .number(1),
            "zeroFloat": .number(0),
            "oneFloat": .number(1),
            "yes": .bool(true),
            "no": .bool(false),
            "list": .array([.number(0), .number(1), .bool(true), .bool(false), .null, .string("1")]),
        ])
        XCTAssertEqual(converted, expected)

        // Native Swift values must keep the same distinction as Foundation NSNumber values.
        XCTAssertEqual(JSONValue.from(0), .number(0))
        XCTAssertEqual(JSONValue.from(1), .number(1))
        XCTAssertEqual(JSONValue.from(Int64(0)), .number(0))
        XCTAssertEqual(JSONValue.from(Int64(1)), .number(1))
        XCTAssertEqual(JSONValue.from(0.0), .number(0))
        XCTAssertEqual(JSONValue.from(1.0), .number(1))
        XCTAssertEqual(JSONValue.from(true), .bool(true))
        XCTAssertEqual(JSONValue.from(false), .bool(false))

        let encoded = try JSONEncoder().encode(converted)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: encoded)
        XCTAssertEqual(decoded, expected)
    }

    func testFastRFC3339ParserMatchesFoundationISO8601AcrossFormatsAndRejectsInvalidDates() throws {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        let validSamples = [
            "1970-01-01T00:00:00Z",
            "2000-02-29T23:59:59Z",
            "2026-10-07T11:00:00Z",
            "2026-10-07T11:00:00.125Z",
            "2026-11-19T08:30:45.123+08:00",
            "2027-03-01T00:00:00-08:00",
            "2026-11-24T16:15:30+0530",
        ]
        for sample in validSamples {
            let expected = try XCTUnwrap(fractional.date(from: sample) ?? plain.date(from: sample), sample)
            guard case .parsed(let fast) = SharedFormatters.parseRFC3339Fast(sample) else {
                XCTFail("Expected fast path to parse \(sample)")
                continue
            }
            XCTAssertEqual(fast.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 1e-6, sample)
            XCTAssertEqual(try XCTUnwrap(SharedFormatters.parseISO8601(sample)).timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 1e-6, sample)
        }

        // Sub-millisecond fractional precision is preserved cleanly.
        let microSample = "2026-11-19T08:30:45.123456+08:00"
        let base = try XCTUnwrap(plain.date(from: "2026-11-19T08:30:45+08:00"))
        XCTAssertEqual(try XCTUnwrap(SharedFormatters.parseISO8601(microSample)).timeIntervalSince1970,
                       base.timeIntervalSince1970 + 0.123456, accuracy: 1e-6)

        for invalid in ["2026-02-30T00:00:00Z", "2026-13-01T00:00:00Z", "2026-10-07T24:00:00Z",
                        "2026-10-07T11:00:00.Z", "2026-10-07", "not-a-date"] {
            if case .parsed = SharedFormatters.parseRFC3339Fast(invalid) {
                XCTFail("Fast path must not parse \(invalid)")
            }
            XCTAssertNil(SharedFormatters.parseISO8601(invalid), invalid)
        }
    }

    private func quota(_ window: [String: Any]) -> RateLimitPayload {
        OfficialResponseNormalizer.normalizeRateLimitResponse(["rateLimits": ["limitId": "codex", "primary": window]])
    }
}
