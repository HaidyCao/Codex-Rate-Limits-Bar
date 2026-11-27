import Foundation

extension AppText {
    public static var resetCreditsTitle: String {
        localized(en: "Reset credits", zhHans: "重置券", zhHant: "重置券", ja: "リセット券", ko: "초기화권")
    }

    public static var resetCreditsCategory: String {
        localized(
            en: "Codex rate-limit resets",
            zhHans: "Codex 速率限制重置",
            zhHant: "Codex 速率限制重置",
            ja: "Codex レート制限リセット",
            ko: "Codex 속도 제한 초기화"
        )
    }

    public static var noResetCredits: String {
        localized(
            en: "No reset credits to show",
            zhHans: "暂无可显示的重置券",
            zhHant: "暫無可顯示的重置券",
            ja: "表示できるリセット券はありません",
            ko: "표시할 초기화권이 없습니다"
        )
    }

    public static var resetCreditsUnavailable: String {
        localized(
            en: "Reset credits unavailable",
            zhHans: "暂时无法读取重置券",
            zhHant: "暫時無法讀取重置券",
            ja: "リセット券を読み込めません",
            ko: "초기화권을 읽을 수 없습니다"
        )
    }

    public static var resetCreditDetailsUnavailable: String {
        localized(
            en: "Available count confirmed; details not provided.",
            zhHans: "可用数量已确认，暂未提供明细",
            zhHant: "可用數量已確認，暫未提供明細",
            ja: "利用可能数は確認済みです。詳細は未提供です。",
            ko: "사용 가능 횟수는 확인되었으나 상세 정보가 없습니다."
        )
    }

    public static func availableCount(_ count: Int?) -> String {
        let value = count.map(String.init) ?? "--"
        return localized(
            en: "Available: \(value)",
            zhHans: "可用次数：\(value)",
            zhHant: "可用次數：\(value)",
            ja: "利用可能：\(value)",
            ko: "사용 가능: \(value)"
        )
    }

    public static var neverExpires: String {
        localized(en: "Never expires", zhHans: "永不过期", zhHant: "永不過期", ja: "無期限", ko: "만료 없음")
    }

    public static func resetCreditDetail(index: Int, status: String?, expiresAt: String?, neverExpires: Bool = false) -> String {
        if neverExpires && (expiresAt == nil || expiresAt == Self.neverExpires || expiresAt == notSet) {
            return "\(index). \(status ?? unknown) · \(Self.neverExpires)"
        }
        let expiration = expiresAt ?? notSet
        return localized(
            en: "\(index). \(status ?? unknown) · Expires \(expiration)",
            zhHans: "\(index). \(status ?? unknown) · 到期 \(expiration)",
            zhHant: "\(index). \(status ?? unknown) · 到期 \(expiration)",
            ja: "\(index). \(status ?? unknown) · 期限 \(expiration)",
            ko: "\(index). \(status ?? unknown) · 만료 \(expiration)"
        )
    }

    public static func resetCreditTypeLabel(_ value: String?) -> String {
        switch value {
        case "codex_rate_limits", "codexRateLimits":
            return resetCreditsCategory
        case let value? where !value.isEmpty:
            return value
        default:
            return unknownCategory
        }
    }

    public static func resetCreditStatusLabel(_ value: String?) -> String {
        switch value {
        case "available":
            return localized(en: "Available", zhHans: "可用", zhHant: "可用", ja: "利用可能", ko: "사용 가능")
        case "redeeming":
            return localized(en: "Redeeming", zhHans: "兑换中", zhHant: "兌換中", ja: "交換中", ko: "사용 중")
        case "redeemed":
            return localized(en: "Redeemed", zhHans: "已兑换", zhHant: "已兌換", ja: "交換済み", ko: "교환됨")
        case "expired":
            return localized(en: "Expired", zhHans: "已过期", zhHant: "已過期", ja: "期限切れ", ko: "만료됨")
        case "used":
            return localized(en: "Used", zhHans: "已使用", zhHant: "已使用", ja: "使用済み", ko: "사용됨")
        case let value? where !value.isEmpty:
            return value
        default:
            return unknown
        }
    }

    public static var quotaForecastLabelPlaceholder: String {
        localized(
            en: "Waiting for quota data",
            zhHans: "正在等待额度数据",
            zhHant: "正在等待額度資料",
            ja: "上限データを待っています",
            ko: "한도 데이터를 기다리는 중"
        )
    }

    public static func rateLimitTooltip(
        weekly: String,
        resetCount: Int?,
        forecast: QuotaForecast? = nil,
        weeklyQuotaCost: WeeklyQuotaCostEstimate? = nil
    ) -> String {
        let forecastSuffix = forecast.map { "\n\(quotaForecastLabel($0))" } ?? ""
        let costSuffix = weeklyQuotaCost.map {
            "\n\(weeklyQuotaEstimatedCost($0))\n\(weeklyValuationDetails($0.valuation))\n\(costEstimateDisclaimer)"
                + (unpricedUsageDetails($0.unpricedUsage).map { "\n" + $0 } ?? "")
                + (autoReviewDetails($0.autoReviewUsage).map { "\n" + $0 } ?? "")
        } ?? ""
        switch language {
        case .simplifiedChinese:
            let suffix = resetCount.map { "，重置券 \($0)" } ?? ""
            return "Codex 1 周 \(weekly)\(suffix)\(forecastSuffix)\(costSuffix)"
        case .traditionalChinese:
            let suffix = resetCount.map { "，重置券 \($0)" } ?? ""
            return "Codex 1 週 \(weekly)\(suffix)\(forecastSuffix)\(costSuffix)"
        case .japanese:
            let suffix = resetCount.map { "、リセット券 \($0)" } ?? ""
            return "Codex 1週間 \(weekly)\(suffix)\(forecastSuffix)\(costSuffix)"
        case .korean:
            let suffix = resetCount.map { ", 초기화권 \($0)" } ?? ""
            return "Codex 1주 \(weekly)\(suffix)\(forecastSuffix)\(costSuffix)"
        case .english:
            let suffix = resetCount.map { ", resets \($0)" } ?? ""
            return "Codex week \(weekly)\(suffix)\(forecastSuffix)\(costSuffix)"
        }
    }

    public static func quotaForecastLabel(_ forecast: QuotaForecast) -> String {
        switch forecast.status {
        case .exhausted:
            return localized(
                en: "Quota exhausted",
                zhHans: "额度已用尽",
                zhHant: "額度已用盡",
                ja: "上限に達しました",
                ko: "한도를 모두 사용했습니다"
            )
        case .insufficientData:
            return localized(
                en: "Learning your usage pace",
                zhHans: "正在积累数据以预测消耗",
                zhHant: "正在累積資料以預測消耗",
                ja: "予測用のデータを収集中",
                ko: "소진 예측 데이터를 수집 중"
            )
        case .atRisk:
            guard let exhaustionAt = forecast.projectedExhaustionAt else {
                return quotaForecastAtRiskFallback
            }
            let date = resetDisplay(exhaustionAt, includeDate: true)
            return localized(
                en: "At this pace, exhausted by \(date)",
                zhHans: "按当前速度，预计 \(date) 耗尽",
                zhHant: "依目前速度，預計 \(date) 用盡",
                ja: "現在のペースでは \(date) に上限到達の見込み",
                ko: "현재 속도라면 \(date) 소진 예상"
            )
        case .onPace:
            guard let projected = forecast.projectedRemainingAtReset else {
                return quotaForecastOnPaceFallback
            }
            let percent = Int(projected.rounded())
            return localized(
                en: "On pace, about \(percent)% left at reset",
                zhHans: "消耗正常，重置时预计剩余 \(percent)%",
                zhHant: "消耗正常，重置時預計剩餘 \(percent)%",
                ja: "順調です。リセット時に \(percent)% 残る見込み",
                ko: "정상 속도, 초기화 시 \(percent)% 남을 예정"
            )
        }
    }

    public static func quotaAlertTitle(_ event: QuotaAlertEvent) -> String {
        switch event.kind {
        case .warning:
            return localized(
                en: "Codex weekly quota: \(event.remainingPercent)% left",
                zhHans: "Codex 周限额剩余 \(event.remainingPercent)%",
                zhHant: "Codex 週限額剩餘 \(event.remainingPercent)%",
                ja: "Codex 週間上限の残り \(event.remainingPercent)%",
                ko: "Codex 주간 한도 \(event.remainingPercent)% 남음"
            )
        case .critical:
            return localized(
                en: "Codex weekly quota is almost exhausted",
                zhHans: "Codex 周限额即将用尽",
                zhHant: "Codex 週限額即將用盡",
                ja: "Codex 週間上限が残りわずかです",
                ko: "Codex 주간 한도가 거의 소진됨"
            )
        case .projectedExhaustion:
            return localized(
                en: "Codex weekly quota may run out early",
                zhHans: "Codex 周限额可能提前用尽",
                zhHant: "Codex 週限額可能提前用盡",
                ja: "Codex 週間上限に早く達する見込みです",
                ko: "Codex 주간 한도가 일찍 소진될 수 있음"
            )
        case .reset:
            return localized(
                en: "Codex weekly quota reset",
                zhHans: "Codex 周限额已重置",
                zhHant: "Codex 週限額已重置",
                ja: "Codex 週間上限がリセットされました",
                ko: "Codex 주간 한도가 초기화됨"
            )
        }
    }

    public static func quotaAlertBody(_ event: QuotaAlertEvent) -> String {
        if let exhaustionAt = event.projectedExhaustionAt, event.kind != .reset {
            let date = resetDisplay(exhaustionAt, includeDate: true)
            return localized(
                en: "\(event.remainingPercent)% remains; recent usage projects exhaustion by \(date).",
                zhHans: "当前剩余 \(event.remainingPercent)%，按近期速度预计 \(date) 耗尽。",
                zhHant: "目前剩餘 \(event.remainingPercent)%，依近期速度預計 \(date) 用盡。",
                ja: "残り \(event.remainingPercent)%です。最近のペースでは \(date) に上限到達の見込みです。",
                ko: "현재 \(event.remainingPercent)% 남음. 최근 속도라면 \(date) 소진 예상입니다."
            )
        }

        let reset = resetDisplay(event.resetAt, includeDate: true)
        switch event.kind {
        case .warning, .critical, .projectedExhaustion:
            return localized(
                en: "\(event.remainingPercent)% remains and resets \(reset).",
                zhHans: "当前剩余 \(event.remainingPercent)%，将在 \(reset) 重置。",
                zhHant: "目前剩餘 \(event.remainingPercent)%，將於 \(reset) 重置。",
                ja: "残り \(event.remainingPercent)%です。\(reset) にリセットされます。",
                ko: "현재 \(event.remainingPercent)% 남음. \(reset)에 초기화됩니다."
            )
        case .reset:
            return localized(
                en: "A new weekly quota window has started.",
                zhHans: "新一轮周限额已经开始。",
                zhHant: "新一輪週限額已經開始。",
                ja: "新しい週間上限期間が始まりました。",
                ko: "새 주간 한도 기간이 시작되었습니다."
            )
        }
    }

    private static var quotaForecastAtRiskFallback: String {
        localized(
            en: "Current pace may exhaust quota early",
            zhHans: "当前消耗速度可能提前用尽额度",
            zhHant: "目前消耗速度可能提前用盡額度",
            ja: "現在のペースでは早く上限に達する見込み",
            ko: "현재 속도라면 한도가 일찍 소진될 수 있음"
        )
    }

    private static var quotaForecastOnPaceFallback: String {
        localized(
            en: "Current usage is on pace",
            zhHans: "当前消耗速度正常",
            zhHant: "目前消耗速度正常",
            ja: "現在の利用ペースは順調です",
            ko: "현재 사용 속도는 정상입니다"
        )
    }

    public static func weeklyQuotaEstimatedCost(_ estimate: WeeklyQuotaCostEstimate?) -> String {
        if let valuation = estimate?.valuation {
            if valuation.status == .ready, let amount = valuation.estimatedUSD ?? estimate?.estimatedQuotaUSD {
                let value = roundedWeeklyEstimateUSD(amount)
                return localized(
                    en: "Local weekly quota estimate about \(value)",
                    zhHans: "本机推算周额度约 \(value)",
                    zhHant: "本機推算週額度約 \(value)",
                    ja: "ローカル推定の週間上限は約 \(value)",
                    ko: "로컬 추정 주간 한도 약 \(value)"
                )
            }
            let reason = weeklyValuationReason(valuation.reason)
            if valuation.status == .collecting {
                return localized(
                    en: "Learning weekly value · \(reason)",
                    zhHans: "周金额观察中 · \(reason)",
                    zhHant: "週金額觀察中 · \(reason)",
                    ja: "週間金額を観測中 · \(reason)",
                    ko: "주간 금액 관측 중 · \(reason)"
                )
            }
            return localized(
                en: "Weekly estimate paused · \(reason)",
                zhHans: "周金额暂停 · \(reason)",
                zhHant: "週金額暫停 · \(reason)",
                ja: "週間金額の推定停止 · \(reason)",
                ko: "주간 금액 추정 중지 · \(reason)"
            )
        }
        if let reason = estimate?.inferencePauseReason {
            let scan = reason == "incompleteScan"
            return localized(
                en: scan ? "Weekly estimate paused · incomplete scan" : "Weekly estimate paused · billing assumptions",
                zhHans: scan ? "周金额暂停推算 · 统计不完整" : "周金额暂停推算 · 计费条件缺失",
                zhHant: scan ? "週金額暫停推算 · 統計不完整" : "週金額暫停推算 · 計費條件缺失",
                ja: scan ? "週間金額の推定を停止 · 不完全な統計" : "週間金額の推定を停止 · 料金情報不足",
                ko: scan ? "주간 금액 추정 중지 · 불완전한 통계" : "주간 금액 추정 중지 · 요율 정보 누락"
            )
        }
        guard let estimate else {
            return localized(
                en: "Weekly quota value unavailable",
                zhHans: "周额度金额不可用",
                zhHant: "週額度金額無法取得",
                ja: "週間上限の推定額を取得できません",
                ko: "주간 한도 추정 금액을 사용할 수 없음"
            )
        }
        guard let amount = estimate.estimatedQuotaUSD else {
            if estimate.unpricedTokens > 0 && estimate.coveragePercent < 80 {
                let coverage = CreditFormatter.string(estimate.coveragePercent)
                return localized(
                    en: "Weekly prices incomplete · \(coverage)% covered",
                    zhHans: "周金额待补价 · 覆盖 \(coverage)%",
                    zhHant: "週金額待補價 · 覆蓋 \(coverage)%",
                    ja: "週間金額の価格不足 · \(coverage)%",
                    ko: "주간 금액 가격 누락 · \(coverage)%"
                )
            }
            return localized(
                en: "Learning weekly quota value",
                zhHans: "正在积累周额度金额样本",
                zhHant: "正在累積週額度金額樣本",
                ja: "週間上限の金額サンプルを収集中",
                ko: "주간 한도 금액 표본 수집 중"
            )
        }
        let value = roundedWeeklyEstimateUSD(amount)
        return localized(
            en: "Local weekly quota estimate about \(value)",
            zhHans: "本机推算周额度约 \(value)",
            zhHant: "本機推算週額度約 \(value)",
            ja: "ローカル推定の週間上限は約 \(value)",
            ko: "로컬 추정 주간 한도 약 \(value)"
        )
    }

    public static func weeklyValuationSummary(_ value: WeeklyQuotaValuation?) -> String {
        guard let value else { return "" }
        let confidence: String
        switch value.confidence {
        case .low: confidence = localized(en: "low", zhHans: "低", zhHant: "低", ja: "低", ko: "낮음")
        case .medium: confidence = localized(en: "medium", zhHans: "中", zhHant: "中", ja: "中", ko: "보통")
        case .high: confidence = localized(en: "high", zhHans: "高", zhHant: "高", ja: "高", ko: "높음")
        }
        let span = value.observationSpanSeconds >= 3600
            ? String(format: "%.1f h", value.observationSpanSeconds / 3600) : "\(Int(value.observationSpanSeconds / 60)) min"
        return localized(
            en: "Sample confidence \(confidence) · \(value.effectiveIntervalCount) intervals · \(span)",
            zhHans: "样本置信度\(confidence) · \(value.effectiveIntervalCount) 区间 · \(span)",
            zhHant: "樣本信心度\(confidence) · \(value.effectiveIntervalCount) 區間 · \(span)",
            ja: "標本の信頼度 \(confidence) · \(value.effectiveIntervalCount) 区間 · \(span)",
            ko: "표본 신뢰도 \(confidence) · \(value.effectiveIntervalCount) 구간 · \(span)"
        )
    }

    public static func weeklyValuationDetails(_ value: WeeklyQuotaValuation?) -> String {
        guard let value else { return "" }
        var lines = [weeklyValuationSummary(value)]
        if let lower = value.lowerUSD, let upper = value.upperUSD {
            let range = weeklyValueRange(lower: lower, upper: upper)
            lines.append(localized(
                en: "Observed range: \(range)",
                zhHans: "观测区间：\(range)",
                zhHant: "觀測區間：\(range)",
                ja: "観測レンジ：\(range)",
                ko: "관측 범위: \(range)"
            ))
        }
        if let reason = value.reason { lines.append(weeklyValuationReason(reason)) }
        lines.append(localized(
            en: "\(value.sampleCount) official samples; \(value.rejectedIntervalCount) intervals excluded; \(value.effectiveUsedPercent) effective percentage points.",
            zhHans: "官方样本 \(value.sampleCount) 次；排除 \(value.rejectedIntervalCount) 区间；有效额度变化 \(value.effectiveUsedPercent) 个百分点。",
            zhHant: "官方樣本 \(value.sampleCount) 次；排除 \(value.rejectedIntervalCount) 區間；有效額度變化 \(value.effectiveUsedPercent) 個百分點。",
            ja: "公式標本 \(value.sampleCount) 回、除外 \(value.rejectedIntervalCount) 区間、有効変化 \(value.effectiveUsedPercent) ポイント。",
            ko: "공식 표본 \(value.sampleCount)개, 제외 \(value.rejectedIntervalCount)구간, 유효 한도 변화 \(value.effectiveUsedPercent)%p."
        ))
        if let start = value.sampleStartIso, let end = value.sampleEndIso { lines.append("\(start) → \(end)") }
        if value.creditAssumptionsPresent {
            lines.append(localized(
                en: "Some credit billing conditions are uncertain; sample confidence is capped at medium.",
                zhHans: "部分 credits 计费条件不明，样本置信度最高为中。",
                zhHant: "部分 credits 計費條件不明，樣本信心度最高為中。",
                ja: "credits 料金条件に不明点があり、信頼度は最大「中」です。",
                ko: "일부 credits 요율 조건 누락으로 신뢰도는 보통 이하입니다."
            ))
        }
        lines.append(localized(
            en: "The range reflects local interval variation and timing uncertainty, not a statistical confidence interval. Other devices and cloud costs are excluded.",
            zhHans: "范围反映本机区间差异及时间对齐误差，并非统计置信区间；其他设备、云端用量不在本机金额内。",
            zhHant: "範圍反映本機區間差異及時間對齊誤差，並非統計信賴區間；其他裝置、雲端用量不在本機金額內。",
            ja: "範囲はローカル区間差と時刻誤差を表し、統計的信頼区間ではありません。他端末・クラウドは対象外です。",
            ko: "범위는 로컬 구간 차이와 시간 오차를 반영하며 통계적 신뢰구간이 아닙니다. 다른 기기와 클라우드는 제외됩니다."
        ))
        return lines.joined(separator: "\n")
    }

    static func roundedWeeklyEstimateUSD(_ amount: Double) -> String {
        guard amount.isFinite, amount >= 0 else { return "--" }
        if amount == 0 { return "$0" }
        if amount < 0.01 { return "<$0.01" }
        let step: Double
        let decimals: Int
        if amount < 1 {
            step = 0.1
            decimals = 2
        } else if amount < 20 {
            step = 1
            decimals = 0
        } else if amount < 100 {
            step = 5
            decimals = 0
        } else if amount < 1000 {
            step = 10
            decimals = 0
        } else {
            step = 50
            decimals = 0
        }
        let rounded = (amount / step).rounded() * step
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.minimumFractionDigits = decimals
        formatter.maximumFractionDigits = decimals
        return "$\(formatter.string(from: NSNumber(value: rounded)) ?? "--")"
    }

    static func weeklyValueRange(lower: Double, upper: Double) -> String {
        guard lower.isFinite, upper.isFinite, lower >= 0, upper >= lower, upper > 0 else { return "--" }
        if upper < 0.01 { return "<$0.01" }
        let step = max(0.01, pow(10, floor(log10(upper)) - 1))
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = min(2, max(0, -Int(floor(log10(step)))))
        let low = floor(lower / step) * step, high = ceil(upper / step) * step
        return "$\(formatter.string(from: NSNumber(value: low)) ?? "--")–$\(formatter.string(from: NSNumber(value: high)) ?? "--")"
    }

    private static func weeklyValuationReason(_ reason: String?) -> String {
        switch reason {
        case "incompleteScan":
            return localized(en: "incomplete scan", zhHans: "统计不完整", zhHant: "統計不完整", ja: "不完全な統計", ko: "불완전한 통계")
        case "billingAssumptions":
            return localized(en: "API billing assumptions", zhHans: "API 计费条件缺失", zhHant: "API 計費條件缺失", ja: "API 料金条件が不足", ko: "API 요율 조건 누락")
        case "unpricedUsage":
            return localized(en: "unpriced usage", zhHans: "存在未计价用量", zhHant: "存在未計價用量", ja: "未計算の使用量あり", ko: "요금 미산정 사용량 있음")
        case "incompleteTokenBreakdown":
            return incompleteTokenBreakdown
        case "staleQuota":
            return localized(en: "quota sample expired", zhHans: "额度样本已过期", zhHant: "額度樣本已過期", ja: "上限標本が古い", ko: "한도 표본 만료")
        case "quotaTimestampUnavailable":
            return localized(en: "missing quota timestamp", zhHans: "缺少额度采样时间", zhHant: "缺少額度取樣時間", ja: "上限の取得時刻が不明", ko: "한도 표본 시간 누락")
        case "supersededSample":
            return localized(en: "waiting for latest quota sample", zhHans: "等待最新额度样本", zhHant: "等待最新額度樣本", ja: "最新の上限標本を待機", ko: "최신 한도 표본 대기")
        case "samplingGap":
            return localized(en: "relearning after a sampling gap", zhHans: "采样中断，重新积累", zhHant: "取樣中斷，重新累積", ja: "標本の中断後に再学習", ko: "표본 중단 후 다시 수집")
        case "quotaRegression":
            return localized(en: "relearning after quota regression", zhHans: "额度回退，重新积累", zhHant: "額度回退，重新累積", ja: "上限の戻り後に再学習", ko: "한도 감소 후 다시 수집")
        case "quotaExhausted":
            return localized(en: "quota exhausted", zhHans: "额度已耗尽", zhHant: "額度已耗盡", ja: "上限に到達", ko: "한도 소진")
        case "noLocalUsage":
            return localized(en: "quota/local usage mismatch", zhHans: "额度与本机用量不匹配", zhHant: "額度與本機用量不符", ja: "上限とローカル使用量が不一致", ko: "한도와 로컬 사용량 불일치")
        case "alignmentUncertain":
            return localized(en: "timing uncertainty too large", zhHans: "时间边界误差过大", zhHant: "時間邊界誤差過大", ja: "時刻境界の誤差が大きい", ko: "시간 경계 오차가 큼")
        case "unstableSamples":
            return localized(en: "intervals vary too much", zhHans: "区间波动过大", zhHant: "區間波動過大", ja: "区間の変動が大きい", ko: "구간 변동이 큼")
        case "insufficientDuration":
            return localized(en: "observation too short", zhHans: "观察时间不足", zhHant: "觀察時間不足", ja: "観測時間が不足", ko: "관측 시간 부족")
        case "insufficientSignal":
            return localized(en: "quota change too small", zhHans: "额度变化不足", zhHant: "額度變化不足", ja: "上限変化が不足", ko: "한도 변화 부족")
        case "aligningSamples":
            return localized(en: "aligning samples", zhHans: "正在对齐样本", zhHant: "正在對齊樣本", ja: "標本時刻を調整中", ko: "표본 시간 정렬 중")
        default:
            return localized(en: "not enough valid intervals", zhHans: "有效区间不足", zhHant: "有效區間不足", ja: "有効区間が不足", ko: "유효 구간 부족")
        }
    }

    public static var staleWeeklyValue: String {
        localized(
            en: "Weekly estimate paused · stale data",
            zhHans: "周金额暂停 · 数据已过期",
            zhHant: "週金額暫停 · 資料已過期",
            ja: "週間金額停止 · 期限切れ",
            ko: "주간 금액 중지 · 데이터 만료"
        )
    }

    public static var costEstimateDisclaimer: String {
        localized(
            en: "Estimated from public standard API prices, not an actual bill. Weekly value is inferred from this Mac's cost and quota change during the observation period; other devices or cloud usage reduce accuracy.",
            zhHans: "按公开 API 标准价格估算，并非实际账单。周额度金额由本机观察期间的金额和额度变化反推，跨设备或云端用量会影响准确性。",
            zhHant: "依公開 API 標準價格估算，並非實際帳單。週額度金額由本機觀察期間的金額與額度變化反推，跨裝置或雲端用量會影響準確性。",
            ja: "公開 API の標準価格による概算で、実際の請求額ではありません。週間上限額は観測期間のローカル使用額と消費率の変化から推定され、他端末やクラウドの使用により精度が変わります。",
            ko: "공개 API 표준 가격 기준 추정치이며 실제 청구액이 아닙니다. 주간 한도 금액은 관찰 기간의 로컬 금액과 사용률 변화로 역산하므로 다른 기기나 클라우드 사용량에 따라 정확도가 달라집니다."
        )
    }
}
