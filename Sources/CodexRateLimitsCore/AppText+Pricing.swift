import Foundation

extension AppText {
    public static func refreshSourceName(_ source: RefreshSource) -> String {
        switch source {
        case .quota: return localized(en: "Quota", zhHans: "额度", zhHant: "額度", ja: "上限", ko: "한도")
        case .credits: return localized(en: "Balance", zhHans: "余额", zhHant: "餘額", ja: "残高", ko: "잔액")
        case .resetCredits: return localized(en: "Reset credits", zhHans: "重置券", zhHant: "重置券", ja: "リセット券", ko: "초기화권")
        case .localUsage: return localized(en: "Local usage", zhHans: "本机统计", zhHant: "本機統計", ja: "ローカル統計", ko: "로컬 통계")
        }
    }

    private static func freshnessPhase(_ status: RefreshPhase) -> String {
        switch status {
        case .idle: return localized(en: "not updated", zhHans: "尚未更新", zhHant: "尚未更新", ja: "未更新", ko: "업데이트 전")
        case .refreshing: return localized(en: "refreshing", zhHans: "刷新中", zhHant: "重新整理中", ja: "更新中", ko: "새로 고침 중")
        case .success: return localized(en: "updated", zhHans: "已更新", zhHant: "已更新", ja: "更新済み", ko: "업데이트됨")
        case .partial: return localized(en: "partial", zhHans: "部分成功", zhHant: "部分成功", ja: "一部成功", ko: "일부 성공")
        case .failed: return localized(en: "refresh failed", zhHans: "刷新失败", zhHant: "重新整理失敗", ja: "更新失敗", ko: "새로 고침 실패")
        case .unavailable: return localized(en: "not returned", zhHans: "未返回数据", zhHant: "未傳回資料", ja: "データなし", ko: "데이터 없음")
        case .stale: return localized(en: "stale data", zhHans: "数据已过期", zhHant: "資料已過期", ja: "期限切れ", ko: "데이터 만료")
        }
    }

    private static func freshnessStaleSuffix(_ value: DataFreshness?) -> String {
        value?.isStale == true && value?.status != .stale
            ? localized(en: " · stale", zhHans: " · 已过期", zhHant: " · 已過期", ja: " · 期限切れ", ko: " · 만료됨") : ""
    }

    private static func freshnessTimestampLabel(_ value: DataFreshness?) -> String? {
        let timestamp = value?.dataAtIso ?? value?.lastSuccessAtIso
        return timestamp.flatMap(RefreshOutcome.date).map { date -> String in
            let formatter = DateFormatter()
            formatter.dateStyle = Calendar.autoupdatingCurrent.isDateInToday(date) ? .none : .short
            formatter.timeStyle = .medium
            return formatter.string(from: date)
        }
    }

    public static func freshnessSummary(_ value: DataFreshness?, source: RefreshSource) -> String {
        let phase = freshnessPhase(value?.status ?? .idle)
        let stale = freshnessStaleSuffix(value)
        let label = freshnessTimestampLabel(value)
        return "\(refreshSourceName(source)) · \(phase)\(stale)" + (label.map { " · \($0)" } ?? "")
    }

    public static func compactRateLimitFreshness(
        quota: DataFreshness?,
        credits: DataFreshness?,
        resetCredits: DataFreshness? = nil
    ) -> String? {
        let quotaHealthy = quota?.status == .success && quota?.isStale != true
        let creditsHealthy = credits?.status == .success && credits?.isStale != true
        let resetHealthy: Bool = {
            guard let resetCredits else { return true }
            if resetCredits.isStale { return false }
            return resetCredits.status == .success || (resetCredits.status == .partial && resetCredits.error == nil)
        }()
        if quotaHealthy && creditsHealthy && resetHealthy {
            return nil
        }
        var abnormal: [(RefreshSource, DataFreshness?)] = []
        if !quotaHealthy { abnormal.append((.quota, quota)) }
        if !creditsHealthy { abnormal.append((.credits, credits)) }
        if !resetHealthy { abnormal.append((.resetCredits, resetCredits)) }
        if abnormal.count == 1 {
            return freshnessSummary(abnormal[0].1, source: abnormal[0].0)
        }
        let statuses = abnormal.map { $0.1?.status ?? .idle }
        let staleSuffixes = abnormal.map { freshnessStaleSuffix($0.1) }
        if Set(statuses).count == 1 && Set(staleSuffixes).count == 1 {
            let combinedSource = abnormal.map { refreshSourceName($0.0) }.joined(separator: "/")
            let label = abnormal.compactMap { freshnessTimestampLabel($0.1) }.first
            return "\(combinedSource) · \(freshnessPhase(statuses[0]))\(staleSuffixes[0])" + (label.map { " · \($0)" } ?? "")
        }
        return abnormal.map { source, value in
            "\(refreshSourceName(source)) · \(freshnessPhase(value?.status ?? .idle))\(freshnessStaleSuffix(value))"
        }.joined(separator: " · ")
    }

    public static func freshnessDetails(_ value: DataFreshness?, source: RefreshSource) -> String {
        guard let value else { return freshnessSummary(nil, source: source) }
        var lines = [freshnessSummary(value, source: source)]
        let fields = [
            (localized(en: "Last attempt", zhHans: "最后尝试", zhHant: "最後嘗試", ja: "最終試行", ko: "마지막 시도"), value.lastAttemptAtIso),
            (localized(en: "Last success", zhHans: "最后成功", zhHant: "最後成功", ja: "最終成功", ko: "마지막 성공"), value.lastSuccessAtIso),
            (localized(en: "Data timestamp", zhHans: "数据时间", zhHant: "資料時間", ja: "データ時刻", ko: "데이터 시간"), value.dataAtIso),
            (localized(en: "Next retry", zhHans: "下次重试", zhHant: "下次重試", ja: "次の再試行", ko: "다음 재시도"), value.nextRetryAtIso),
        ]
        lines += fields.compactMap { label, value in value.map { "\(label): \($0)" } }
        if let error = value.error { lines.append(error) }
        return lines.joined(separator: "\n")
    }

    public static func refreshDetails(_ snapshot: RefreshSnapshot) -> String {
        let prefix = snapshot.networkAvailable == false
            ? localized(en: "Network offline\n", zhHans: "网络离线\n", zhHant: "網路離線\n", ja: "オフライン\n", ko: "오프라인\n") : ""
        return prefix + RefreshSource.allCases.map { freshnessDetails(snapshot[$0], source: $0) }.joined(separator: "\n")
    }

    public static func scanStatus(_ diagnostics: UsageScanDiagnostics?) -> String {
        guard let diagnostics else { return localUsageStatusTooltip }
        switch diagnostics.status {
        case .complete:
            return localized(en: "Scan complete", zhHans: "扫描完整", zhHant: "掃描完整", ja: "スキャン完了", ko: "스캔 완료")
        case .empty:
            return localized(en: "No session logs", zhHans: "暂无会话日志", zhHant: "暫無會話日誌", ja: "セッションログなし", ko: "세션 로그 없음")
        case .noUsage:
            return localized(en: "No usage records today", zhHans: "暂无今日用量记录", zhHant: "暫無今日用量記錄", ja: "本日の使用記録なし", ko: "오늘 사용 기록 없음")
        case .partial:
            return localized(
                en: "Statistics incomplete · available data retained",
                zhHans: "统计不完整 · 已保留可用数据",
                zhHant: "統計不完整 · 已保留可用資料",
                ja: "統計は不完全 · 取得済みデータを保持",
                ko: "불완전한 통계 · 확인된 데이터 유지"
            )
        case .unavailable:
            return localized(
                en: "Statistics unavailable · usage unconfirmed",
                zhHans: "统计不可用 · 无法确认用量",
                zhHant: "統計不可用 · 無法確認用量",
                ja: "統計を取得できません",
                ko: "사용량을 확인할 수 없음"
            )
        }
    }

    public static func billingAssumptions(_ assumptions: UsageBillingAssumptions?) -> String? {
        guard let assumptions, assumptions.totalTokens > 0 else { return nil }
        let values = "API \(CreditFormatter.string(assumptions.apiPercent))% · credits \(CreditFormatter.string(assumptions.creditPercent))%"
        return localized(
            en: "Assumed pricing: \(values)",
            zhHans: "默认费率占比：\(values)",
            zhHant: "預設費率占比：\(values)",
            ja: "既定料金を仮定：\(values)",
            ko: "기본 요율 가정: \(values)"
        )
    }

    public static func scanDetails(_ snapshot: LocalUsageSnapshot) -> String {
        let diagnostics = snapshot.diagnostics
        var lines = [scanStatus(diagnostics)]
        if let persistence = snapshot.persistence {
            lines.append(cachePersistence(persistence))
            if let error = persistence.error { lines.append(error) }
        }
        if let diagnostics {
            let counts = localized(
                en: "Directory failures \(diagnostics.directoryFailureCount) · read failures \(diagnostics.readFailureCount) · missing files \(diagnostics.missingFileCount) · parse failures \(diagnostics.parseErrorCount) · skipped records \(diagnostics.skippedRecordCount) · pending records \(diagnostics.pendingRecordCount)",
                zhHans: "目录失败 \(diagnostics.directoryFailureCount) · 读取失败 \(diagnostics.readFailureCount) · 文件缺失 \(diagnostics.missingFileCount) · 解析失败 \(diagnostics.parseErrorCount) · 跳过记录 \(diagnostics.skippedRecordCount) · 待写完 \(diagnostics.pendingRecordCount)",
                zhHant: "目錄失敗 \(diagnostics.directoryFailureCount) · 讀取失敗 \(diagnostics.readFailureCount) · 檔案缺失 \(diagnostics.missingFileCount) · 解析失敗 \(diagnostics.parseErrorCount) · 跳過記錄 \(diagnostics.skippedRecordCount) · 待寫完 \(diagnostics.pendingRecordCount)",
                ja: "ディレクトリ失敗 \(diagnostics.directoryFailureCount) · 読取失敗 \(diagnostics.readFailureCount) · 欠落 \(diagnostics.missingFileCount) · 解析失敗 \(diagnostics.parseErrorCount) · スキップ \(diagnostics.skippedRecordCount) · 書込待ち \(diagnostics.pendingRecordCount)",
                ko: "폴더 오류 \(diagnostics.directoryFailureCount) · 읽기 실패 \(diagnostics.readFailureCount) · 파일 누락 \(diagnostics.missingFileCount) · 파싱 실패 \(diagnostics.parseErrorCount) · 건너뜀 \(diagnostics.skippedRecordCount) · 기록 대기 \(diagnostics.pendingRecordCount)"
            )
            lines.append(counts)
            lines += diagnostics.issues.prefix(8).map { "\($0.path ?? "cache"): \($0.message) (\($0.count))" }
        }
        if let assumptions = snapshot.billingAssumptions {
            if let label = billingAssumptions(assumptions) { lines.append(label) }
            let tier = TokenAmountFormatter.compact(assumptions.missingServiceTierTokens)
            let context = TokenAmountFormatter.compact(assumptions.missingRequestContextTokens)
            lines.append(localized(
                en: "Missing mode: \(tier) tokens; missing request context: \(context) tokens. Counts may overlap.",
                zhHans: "缺少模式：\(tier) tokens；缺少请求上下文：\(context) tokens。两项可能重叠。",
                zhHant: "缺少模式：\(tier) tokens；缺少請求上下文：\(context) tokens。兩項可能重疊。",
                ja: "モード不明：\(tier) tokens、リクエストコンテキスト不明：\(context) tokens。重複あり。",
                ko: "모드 누락: \(tier) tokens, 요청 컨텍스트 누락: \(context) tokens. 중복 가능."
            ))
        }
        return lines.joined(separator: "\n")
    }

    public static func cachePersistence(_ value: UsageCachePersistence, compact: Bool = false) -> String {
        switch value.status {
        case .saved:
            return localized(en: "Cache saved", zhHans: "缓存已保存", zhHant: "快取已儲存", ja: "キャッシュ保存済み", ko: "캐시 저장됨")
        case .pending:
            return localized(
                en: compact ? "Cache not saved" : "Cache not saved · retry on refresh",
                zhHans: compact ? "缓存待保存" : "缓存未保存 · 将在刷新时重试",
                zhHant: compact ? "快取待儲存" : "快取未儲存 · 將在更新時重試",
                ja: compact ? "キャッシュ未保存" : "キャッシュ未保存 · 更新時に再試行",
                ko: compact ? "캐시 미저장" : "캐시 미저장 · 새로고침 시 재시도"
            )
        case .disabled:
            return localized(en: "Disk cache disabled", zhHans: "未启用磁盘缓存", zhHant: "未啟用磁碟快取", ja: "ディスクキャッシュ無効", ko: "디스크 캐시 비활성화")
        }
    }

    public static func localScanStatus(_ snapshot: LocalUsageSnapshot?) -> String {
        let scan = scanStatus(snapshot?.diagnostics)
        guard let persistence = snapshot?.persistence, persistence.status == .pending else { return scan }
        return scan + " · " + cachePersistence(persistence, compact: true)
    }

    public static func todayEstimatedCostCardTitle(requests: Int) -> String {
        "Standard API · \(requests)"
    }

    public static func todayEstimatedCost(_ estimate: UsageCostEstimate?) -> String {
        guard let estimate, let amount = estimate.estimatedCostUSD else {
            return localized(
                en: "Today's Standard API-equivalent cost is unavailable",
                zhHans: "今日 Standard API 等值金额暂不可估算",
                zhHant: "今日 Standard API 等值金額暫無法估算",
                ja: "今日の Standard API 相当額は推定できません",
                ko: "오늘 Standard API 상당 금액을 추정할 수 없음"
            )
        }
        let value = USDFormatter.string(amount)
        if estimate.isPartial {
            return localized(
                en: "Known Standard API equivalent today about \(value)",
                zhHans: "今日 Standard API 已知部分约 \(value)",
                zhHant: "今日 Standard API 已知部分約 \(value)",
                ja: "今日の Standard API 既知分は約 \(value)",
                ko: "오늘 Standard API 확인된 부분 약 \(value)"
            )
        }
        return localized(
            en: "Standard API equivalent today about \(value)",
            zhHans: "今日 Standard API 等值约 \(value)",
            zhHant: "今日 Standard API 等值約 \(value)",
            ja: "今日の Standard API 相当額は約 \(value)",
            ko: "오늘 Standard API 상당 금액 약 \(value)"
        )
    }

    public static func pricingVersion(_ pricing: UsagePricingMetadata?) -> String {
        guard let pricing else { return "" }
        let origin = pricing.source == "custom"
            ? localized(en: "custom", zhHans: "自定义", zhHant: "自訂", ja: "カスタム", ko: "사용자 정의")
            : localized(en: "built-in", zhHans: "内置", zhHant: "內建", ja: "組み込み", ko: "기본")
        let versions = pricing.api.version == pricing.credits.version ? pricing.api.version
            : "API \(pricing.api.version) / credits \(pricing.credits.version)"
        let prefix = localized(en: "Rate card", zhHans: "价目表", zhHant: "價目表", ja: "料金表", ko: "요금표")
        return "\(prefix) \(versions) · \(origin)" + (pricing.configurationError == nil ? "" : " ⚠︎")
    }

    public static func pricingDetails(_ pricing: UsagePricingMetadata?) -> String {
        guard let pricing else { return "" }
        let verified = localized(en: "verified", zhHans: "核验", zhHant: "核驗", ja: "確認", ko: "확인")
        var lines = [
            pricingVersion(pricing),
            "API \(verified): \(pricing.api.verifiedAt) · credits \(verified): \(pricing.credits.verifiedAt)",
            localized(
                en: "Historical usage is re-estimated at current rates. Custom verification dates and sources are user-declared.",
                zhHans: "历史用量按当前价目表重估；自定义配置中的日期与来源由用户声明。",
                zhHant: "歷史用量依目前價目表重估；自訂配置中的日期與來源由使用者聲明。",
                ja: "履歴は現在の料金表で再計算。カスタムの日付と出典は利用者による申告です。",
                ko: "과거 사용량은 현재 요율로 재평가하며 사용자 설정 날짜와 출처는 사용자 선언입니다."
            ),
        ]
        if let oldAPI = pricing.previousAPIVersion, let oldCredits = pricing.previousCreditsVersion, let at = pricing.changedAtIso {
            lines.append("API \(oldAPI) → \(pricing.api.version); credits \(oldCredits) → \(pricing.credits.version) · \(at)")
            lines.append(localized(
                en: "The rate card changed; affected logs are recalculated with the new rules.",
                zhHans: "价目表内容已变更，受影响日志按新规则重算。",
                zhHant: "價目表內容已變更，受影響日誌依新規則重算。",
                ja: "料金表の変更に伴い、対象ログを再計算。",
                ko: "요금표 변경으로 영향을 받는 로그를 재계산합니다."
            ))
        }
        if let path = pricing.configurationPath { lines.append(path) }
        if let error = pricing.configurationError { lines.append(pricingConfigurationWarning + "\n" + error) }
        lines += ["API: " + pricing.api.conditions.joined(separator: " "), "credits: " + pricing.credits.conditions.joined(separator: " ")]
        lines += Array(Set(pricing.api.sources + pricing.credits.sources)).sorted()
        return lines.joined(separator: "\n")
    }

    public static func unpricedReason(_ reason: String) -> String {
        switch reason {
        case "unknownModel":
            return localized(en: "model price missing", zhHans: "缺少模型价格", zhHant: "缺少模型價格", ja: "モデル料金なし", ko: "모델 요금 없음")
        case "unknownServiceTier":
            return localized(en: "mode price missing", zhHans: "缺少模式价格", zhHant: "缺少模式價格", ja: "モード料金なし", ko: "모드 요금 없음")
        case "unsupportedContext":
            return localized(en: "context outside pricing coverage", zhHans: "上下文超出计价范围", zhHant: "上下文超出計價範圍", ja: "コンテキストが料金範囲外", ko: "컨텍스트가 요금 범위 밖")
        case "unverifiedCacheWrite":
            return localized(en: "cache-write billing unverified", zhHans: "缓存写入计费待核实", zhHant: "快取寫入計費待核實", ja: "キャッシュ書き込み料金は未確認", ko: "캐시 쓰기 요금 미확인")
        case "incompleteTokenBreakdown":
            return incompleteTokenBreakdown
        case "stalePricing":
            return localized(en: "awaiting repricing", zhHans: "等待价格重算", zhHant: "等待價格重算", ja: "再計算待ち", ko: "요금 재계산 대기")
        case "autoReviewContextUnverified":
            return localized(en: "safety-check sign-in context unverified", zhHans: "安全审批登录来源待确认", zhHant: "安全審批登入來源待確認", ja: "安全確認のログイン元は未確認", ko: "안전 검토 로그인 출처 미확인")
        default:
            return localized(en: "unrecognized pricing reason", zhHans: "未识别计价原因", zhHant: "未識別計價原因", ja: "不明な料金理由", ko: "알 수 없는 요금 사유") + " (\(reason))"
        }
    }

    public static func unpricedSummary(_ entries: [UnpricedUsage]?) -> String? {
        let entries = (entries ?? []).filter { $0.totalTokens > 0 }
        guard let first = entries.sorted(by: {
            $0.totalTokens == $1.totalTokens ? $0.reason < $1.reason : $0.totalTokens > $1.totalTokens
        }).first else { return nil }
        let count = Set(entries.map(\.reason)).count
        let prefix = localized(en: "Unpriced: ", zhHans: "未计价：", zhHant: "未計價：", ja: "未計算：", ko: "미산정: ")
        return prefix + unpricedReason(first.reason) + (count > 1 ? " · +\(count - 1)" : "")
    }

    public static var pricingConfigurationWarning: String {
        localized(
            en: "Invalid price configuration · using built-in rates",
            zhHans: "价格配置无效 · 已回退内置卡",
            zhHant: "價格設定無效 · 已改用內建卡",
            ja: "料金設定が無効 · 内蔵料金を使用",
            ko: "요금 설정 오류 · 기본 요율 사용"
        )
    }

    public static func unpricedUsageDetails(_ entries: [UnpricedUsage]?) -> String? {
        guard let entries, !entries.isEmpty else { return nil }
        return entries.map { entry in
            let kind = entry.kind == "api" ? "Standard API" : entry.kind == "credits"
                ? localized(en: "Purchased-credit equivalent", zhHans: "购买 credits 等值", zhHant: "購買 credits 等值", ja: "購入 credits 換算", ko: "구매 credits 환산") : entry.kind
            let mode = entry.serviceTier ?? localized(en: "mode not recorded", zhHans: "模式未记录", zhHant: "模式未記錄", ja: "モード記録なし", ko: "모드 기록 없음")
            return "\(kind) · \(entry.model) · \(mode) · \(entry.totalTokens) tokens (\(String(format: "%.2f", entry.percent))%) · \(unpricedReason(entry.reason))"
        }.joined(separator: "\n")
    }

    public static func todayEstimatedCredits(_ estimate: UsageCreditEstimate?) -> String {
        let amount = CreditFormatter.string(estimate?.estimatedCredits)
        let value = amount + (estimate?.isPartial == true && estimate?.estimatedCredits != nil ? "+" : "")
        return localized(
            en: "Purchased-credit equivalent today: \(value)",
            zhHans: "今日购买 credits 等值：\(value)",
            zhHant: "今日購買 credits 等值：\(value)",
            ja: "今日の購入 credits 換算：\(value)",
            ko: "오늘 구매 credits 환산: \(value)"
        )
    }

    public static var incompleteTokenBreakdown: String {
        localized(
            en: "missing or inconsistent token breakdown",
            zhHans: "token 明细缺失或不一致",
            zhHant: "token 明細缺失或不一致",
            ja: "token 内訳が欠落または不整合",
            ko: "token 세부 내역 누락 또는 불일치"
        )
    }

    public static func officialCreditsBalance(_ credits: CreditsSnapshot?) -> String {
        let value = credits?.unlimited == true ? "∞"
            : CreditFormatter.string(credits?.balance.flatMap(Double.init))
        return localized(
            en: "Official credits balance: \(value)",
            zhHans: "官方 credits 余额：\(value)",
            zhHant: "官方 credits 餘額：\(value)",
            ja: "公式 credits 残高：\(value)",
            ko: "공식 credits 잔액: \(value)"
        )
    }

    public static func pricingCoverage(cost: UsageCostEstimate?, credits: UsageCreditEstimate?) -> String {
        let values = compactPricingCoverage(cost: cost, credits: credits)
        return localized(
            en: "Price coverage: \(values)",
            zhHans: "定价覆盖：\(values)",
            zhHant: "定價覆蓋：\(values)",
            ja: "価格カバー率：\(values)",
            ko: "가격 적용률: \(values)"
        )
    }

    public static func compactPricingCoverage(cost: UsageCostEstimate?, credits: UsageCreditEstimate?) -> String {
        let api = (cost?.notApplicableTokens ?? 0) > 0 && cost?.pricedTokens == 0 && cost?.unpricedTokens == 0
            ? "API N/A" : "API \(CreditFormatter.string(cost?.coveragePercent))%"
        return "\(api) · credits \(CreditFormatter.string(credits?.coveragePercent))%"
    }

    public static var usageDetailsAction: String {
        localized(en: "Details ›", zhHans: "明细 ›", zhHant: "明細 ›", ja: "詳細 ›", ko: "상세 ›")
    }

    public static var openUsageDetailsMenu: String {
        localized(en: "Usage Details…", zhHans: "用量明细…", zhHant: "用量明細…", ja: "使用量の詳細…", ko: "사용량 상세…")
    }

    public static var usageBreakdownTitle: String {
        localized(en: "Usage Details", zhHans: "用量明细", zhHant: "用量明細", ja: "使用量の詳細", ko: "사용량 상세")
    }

    public static func usageBreakdownDateSubtitle(_ localDate: String?) -> String {
        let date = localDate ?? "--"
        return localized(
            en: "Today · \(date)",
            zhHans: "今日 · \(date)",
            zhHant: "今日 · \(date)",
            ja: "今日 · \(date)",
            ko: "오늘 · \(date)"
        )
    }

    public static func allAccountsOption(count: Int) -> String {
        localized(
            en: "All Accounts (\(count))",
            zhHans: "全部账户 (\(count))",
            zhHant: "全部帳戶 (\(count))",
            ja: "すべてのアカウント (\(count))",
            ko: "전체 계정 (\(count))"
        )
    }

    public static var byAccountSectionTitle: String {
        localized(en: "By Account", zhHans: "按账户汇总", zhHant: "依帳戶彙總", ja: "アカウント別", ko: "계정별 요약")
    }

    public static var byModelSectionTitle: String {
        localized(en: "By Model", zhHans: "按模型明细", zhHant: "依模型明細", ja: "モデル別内訳", ko: "모델별 내역")
    }

    public static var columnAccount: String {
        localized(en: "Account", zhHans: "账户", zhHant: "帳戶", ja: "アカウント", ko: "계정")
    }

    public static var columnModel: String {
        localized(en: "Model", zhHans: "模型", zhHant: "模型", ja: "モデル", ko: "모델")
    }

    public static var columnTokens: String {
        localized(en: "Tokens", zhHans: "Token 消耗", zhHant: "Token 消耗", ja: "トークン", ko: "토큰")
    }

    public static var columnCredits: String {
        localized(en: "Credits (Est.)", zhHans: "Credits 等值", zhHant: "Credits 等值", ja: "Credits 換算", ko: "Credits 환산")
    }

    public static var columnAPICost: String {
        localized(en: "Standard API", zhHans: "Standard API 价值", zhHant: "Standard API 價值", ja: "Standard API 相当額", ko: "Standard API 가치")
    }

    public static var totalTokensTitle: String {
        localized(en: "Total Tokens", zhHans: "总 Token 消耗", zhHant: "總 Token 消耗", ja: "総トークン数", ko: "총 토큰 사용량")
    }

    public static var estimatedCreditsTitle: String {
        localized(en: "Purchased Credits (Est.)", zhHans: "购买 credits 等值", zhHant: "購買 credits 等值", ja: "購入 credits 換算", ko: "구매 credits 환산")
    }

    public static var apiValueTitle: String {
        localized(en: "Standard API Value", zhHans: "Standard API 价值", zhHant: "Standard API 價值", ja: "Standard API 相当額", ko: "Standard API 가치")
    }

    public static var noModelUsageToday: String {
        localized(
            en: "No model usage recorded today.",
            zhHans: "今日暂无模型用量记录。",
            zhHant: "今日暫無模型用量記錄。",
            ja: "本日のモデル使用記録はありません。",
            ko: "오늘 기록된 모델 사용량이 없습니다."
        )
    }

    public static var freeSafetyCheckTag: String {
        localized(en: "Free safety check", zhHans: "免费安全审批", zhHant: "免費安全審批", ja: "無料安全確認", ko: "무료 안전 검토")
    }

    public static var unpricedTag: String {
        localized(en: "Unpriced", zhHans: "未计价", zhHant: "未計價", ja: "未計算", ko: "미산정")
    }

    public static var partialTag: String {
        localized(en: "Partial", zhHans: "部分计价", zhHant: "部分計價", ja: "一部計算", ko: "일부 산정")
    }

    public static func coverageSubtitle(_ percent: Double, notApplicable: Bool = false) -> String {
        if notApplicable { return "API N/A" }
        let value = "\(CreditFormatter.string(percent))%"
        return localized(
            en: "Coverage \(value)",
            zhHans: "覆盖 \(value)",
            zhHant: "覆蓋 \(value)",
            ja: "カバー率 \(value)",
            ko: "적용률 \(value)"
        )
    }

    public static func clickAccountRowHint() -> String {
        localized(
            en: "Click a row to switch model breakdown",
            zhHans: "单击切换下方各模型明细",
            zhHant: "單擊切換下方各模型明細",
            ja: "行をクリックしてモデル内訳を切替",
            ko: "행을 클릭해 모델별 내역 전환"
        )
    }

    public static func accountShareOfTotal(_ percent: Double) -> String {
        let value = String(format: "%.0f%%", max(0, min(100, percent)))
        return localized(
            en: "\(value) of total",
            zhHans: "占全部账户 \(value)",
            zhHant: "佔全部帳戶 \(value)",
            ja: "全体の \(value)",
            ko: "전체 계정의 \(value)"
        )
    }

    public static func autoReviewSummary(_ value: AutoReviewUsage?) -> String? {
        guard let value else { return nil }
        if value.freeTokens > 0 {
            let amount = TokenAmountFormatter.compact(value.freeTokens)
            let prefix = localized(en: "Free safety checks: ", zhHans: "安全审批免费：", zhHant: "安全審批免費：", ja: "無料の安全確認：", ko: "무료 안전 검토: ")
            let pending = value.unverifiedTokens > 0
                ? localized(en: " · some unverified", zhHans: " · 有待确认", zhHant: " · 有待確認", ja: " · 未確認あり", ko: " · 미확인 있음") : ""
            return "\(prefix)\(amount) tokens\(pending)"
        }
        guard value.unverifiedTokens > 0 else { return nil }
        return localized(
            en: "Safety checks: sign-in context unverified",
            zhHans: "安全审批：登录来源待确认",
            zhHant: "安全審批：登入來源待確認",
            ja: "安全確認：ログイン元は未確認",
            ko: "안전 검토: 로그인 출처 미확인"
        )
    }

    public static func autoReviewDetails(_ value: AutoReviewUsage?) -> String? {
        guard let value, let summary = autoReviewSummary(value) else { return nil }
        let free = localized(en: "free", zhHans: "免费", zhHant: "免費", ja: "無料", ko: "무료")
        let unverified = localized(en: "unverified", zhHans: "待确认", zhHant: "待確認", ja: "未確認", ko: "미확인")
        var lines = [summary, "codex-auto-review · \(value.freeTokens) \(free) tokens · \(value.unverifiedTokens) \(unverified) tokens"]
        if value.freeTokens > 0 {
            lines.append(localized(
                en: "ChatGPT safety checks cost 0 credits and do not use plan limits. Raw tokens are retained; API equivalents are not applicable and API coverage excludes those tokens.",
                zhHans: "ChatGPT 登录下的安全审批为 0 credits，不计入套餐额度。tokens 保留在总量中；API 等价不适用，API 覆盖率排除这部分 tokens。",
                zhHant: "ChatGPT 登入下的安全審批為 0 credits，不計入方案額度。tokens 保留在總量中；API 等價不適用，API 覆蓋率排除這部分 tokens。",
                ja: "ChatGPT ログインでの安全確認は 0 credits で、プラン上限に含まれません。tokens は総量に保持し、API 換算と API カバー率から除外します。",
                ko: "ChatGPT 로그인 안전 검토는 0 credits이며 플랜 한도에서 제외됩니다. tokens는 총량에 유지하며 API 환산 및 API 적용률에서 제외합니다."
            ))
        }
        if value.unverifiedTokens > 0 {
            lines.append(localized(
                en: "Unverified safety checks remain unpriced or use explicitly configured rates.",
                zhHans: "来源未确认的安全审批保留未计价状态或显式配置的估值。",
                zhHant: "來源未確認的安全審批保留未計價狀態或明確設定的估值。",
                ja: "ログイン元を確認できない安全確認は未計算、または明示された設定料金で換算します。",
                ko: "출처 미확인 안전 검토는 미산정 또는 명시적 설정 요율로 표시합니다."
            ))
        }
        lines.append(value.policyURL)
        return lines.joined(separator: "\n")
    }

    public static func unpricedModels(cost: UsageCostEstimate?, credits: UsageCreditEstimate?) -> String? {
        let models = Set((cost?.unpricedModels ?? []) + (credits?.unpricedModels ?? [])).sorted()
        guard !models.isEmpty else { return nil }
        let names = models.joined(separator: ", ")
        return localized(
            en: "Unpriced usage: \(names)",
            zhHans: "未计价用量：\(names)",
            zhHant: "未計價用量：\(names)",
            ja: "未計算の使用量：\(names)",
            ko: "미산정 사용량: \(names)"
        )
    }

    public static var creditsEstimateNote: String {
        localized(
            en: "Local usage equivalent, not actual credits deducted",
            zhHans: "本机用量折算，并非实际扣费",
            zhHant: "本機用量折算，並非實際扣費",
            ja: "ローカル使用量の換算で、実際の請求ではありません",
            ko: "로컬 사용량 환산이며 실제 청구가 아닙니다"
        )
    }

    public static var creditsEstimateDetails: String {
        localized(
            en: "Credits use current purchased-credit rates; included plan usage is not a purchased-credit deduction. API-key billing, Enterprise USD agreements and legacy Enterprise cards require their own rates. Missing mode or request context may use default rates; see the assumption shares.",
            zhHans: "credits 按当前购买 credits 费率折算；套餐内使用不等于购买 credits 扣费。API-key、Enterprise USD 合约和旧 Enterprise 卡须使用各自费率。缺少模式或请求上下文时可能采用默认费率，见假设占比。",
            zhHant: "credits 依目前購買 credits 費率換算；方案內使用不等於購買 credits 扣費。API-key、Enterprise USD 合約及舊 Enterprise 卡須使用各自費率。缺少模式或請求上下文時可能採用預設費率，見假設占比。",
            ja: "credits は現在の購入 credits 料金で換算します。プラン内利用は購入 credits の請求を意味しません。API-key、Enterprise USD 契約、旧 Enterprise 料金は各自の料金が適用されます。モードやコンテキスト記録がない場合は既定料金を仮定することがあります。",
            ko: "credits는 현재 구매 credits 요금으로 환산합니다. 플랜 내 사용은 구매 credits 차감을 뜻하지 않습니다. API-key, Enterprise USD 계약, 기존 Enterprise 요금에는 각각의 요율이 적용됩니다. 모드나 컨텍스트 기록이 없으면 기본 요율을 가정할 수 있습니다."
        )
    }

    public static var apiEstimateDetails: String {
        localized(
            en: "Standard API equivalents use current Standard API rates, excluding actual service-tier, regional and tool adjustments. They are not actual API bills.",
            zhHans: "Standard API 等值按当前标准 API 单价计算，不含实际服务档位、地区或工具附加费；并非实际 API 账单。",
            zhHant: "Standard API 等值依目前標準 API 單價計算，不含實際服務檔位、地區或工具附加費；並非實際 API 帳單。",
            ja: "Standard API 換算は現在の標準 API 料金による概算です。実際の処理モード・地域・ツール追加料金は含まず、API 請求額ではありません。",
            ko: "Standard API 환산은 현재 표준 API 요금을 사용하며 실제 처리 모드, 지역 및 도구 추가 요금은 제외됩니다. 실제 API 청구액이 아닙니다."
        )
    }

    public static var pricingBasisDetails: String {
        let official = localized(
            en: "Official balances and plan limits are read separately from Codex; local estimates never deduct from or derive them.",
            zhHans: "官方余额和套餐额度由 Codex 单独读取，本机估算不会扣减或反推它们。",
            zhHant: "官方餘額與方案額度由 Codex 獨立讀取，本機估算不會扣減或反推。",
            ja: "公式残高とプラン上限は Codex から別途取得します。ローカル推定から差し引いたり逆算したりしません。",
            ko: "공식 잔액과 플랜 한도는 Codex에서 별도로 읽으며 로컬 추정으로 차감하거나 역산하지 않습니다."
        )
        let scope = localized(
            en: "Daily totals span selected local logs; weekly observations belong to the active account. Cloud, other-device and Work activity is included only when captured in those logs. API and credits coverage use the same token total and must not be added. A complete scan is not a complete billing record.",
            zhHans: "今日合计覆盖选定本机目录；周观察仅属于当前账户。云端、其他设备及 Work 用量只有进入所选日志才会计入，未采集部分不在覆盖范围内。API 与 credits 覆盖率使用同一 tokens 总量，不能相加；扫描完整不代表完整账单。",
            zhHant: "今日合計涵蓋所選本機目錄；週觀察僅屬於目前帳戶。雲端、其他裝置及 Work 用量僅在進入所選日誌時納入，未採集部分不在範圍內。API 與 credits 覆蓋率使用同一 tokens 總量，不可相加；掃描完整不代表完整帳單。",
            ja: "日次合計は選択したローカルログ、週間観測は現在のアカウントが対象です。クラウド・他端末・Work の使用量は選択ログに記録された分のみ対象です。API と credits のカバー率は同じ tokens 総数を使い、加算できません。スキャン完了は請求記録の完全性を意味しません。",
            ko: "일별 합계는 선택한 로컬 로그, 주간 관측은 현재 계정에 한정됩니다. 클라우드, 다른 기기 및 Work 사용량은 선택 로그에 수집된 부분만 포함됩니다. API와 credits 적용률은 같은 tokens 총량을 사용하므로 더할 수 없습니다. 스캔 완료가 전체 청구 내역을 뜻하지 않습니다."
        )
        return [apiEstimateDetails, creditsEstimateDetails, official, scope].joined(separator: "\n")
    }

    public static func creditAssumptions(_ estimate: UsageCreditEstimate?) -> String? {
        guard let count = estimate?.assumedStandardTokens, count > 0 else { return nil }
        let tokens = TokenAmountFormatter.compact(count)
        return localized(
            en: "\(tokens) tokens lack a mode record; standard mode assumed",
            zhHans: "\(tokens) tokens 缺少模式记录，按标准模式估算",
            zhHant: "\(tokens) tokens 缺少模式記錄，依標準模式估算",
            ja: "\(tokens) tokens はモード記録がないため標準で推定",
            ko: "\(tokens) tokens: 모드 기록이 없어 표준으로 추정"
        )
    }
}
