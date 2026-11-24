import Foundation

enum CodexCreditEstimator {
    static func needsRequestContext(_ model: String?) -> Bool {
        PricingCatalog.current.resolved(for: model).creditNeedsContext
    }
    static func estimate(usage: TokenUsage, model: String?, requestInputTokens: Int64?, serviceTier: String?) -> Double? {
        PricingCatalog.current.resolved(for: model).estimateCredits(
            usage: usage,
            requestInputTokens: requestInputTokens,
            serviceTier: serviceTier
        )
    }
    static func unpricedReason(usage: TokenUsage, model: String?, requestInputTokens: Int64?, serviceTier: String?) -> String {
        PricingCatalog.current.resolved(for: model).creditUnpricedReason(
            usage: usage,
            requestInputTokens: requestInputTokens,
            serviceTier: serviceTier
        )
    }
}

public enum CreditFormatter {
    public static func string(_ amount: Double?) -> String {
        guard let amount, amount.isFinite else { return "--" }
        if amount > 0 && amount < 0.01 { return "<0.01" }
        return SharedFormatters.creditString(from: EstimateDisplayNumber.number(amount)) ?? "--"
    }
}
