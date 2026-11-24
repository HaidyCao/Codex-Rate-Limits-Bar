import Foundation

public enum AppText {
    enum Language {
        case simplifiedChinese
        case traditionalChinese
        case japanese
        case korean
        case english
    }

    static func localized(
        en: String,
        zhHans: String,
        zhHant: String,
        ja: String,
        ko: String
    ) -> String {
        switch language {
        case .english: return en
        case .simplifiedChinese: return zhHans
        case .traditionalChinese: return zhHant
        case .japanese: return ja
        case .korean: return ko
        }
    }

    public static var usageTitle: String {
        localized(en: "Usage", zhHans: "用量", zhHant: "用量", ja: "使用状況", ko: "사용량")
    }

    public static var weeklyLimit: String {
        localized(en: "1 week", zhHans: "1 周", zhHant: "1 週", ja: "1週間", ko: "1주")
    }

    public static var localUsageTitle: String {
        localized(
            en: "Codex · Actual Tokens",
            zhHans: "Codex · 真实消耗 Tokens",
            zhHant: "Codex · 真實消耗 Tokens",
            ja: "Codex · 実消費 Tokens",
            ko: "Codex · 실제 사용 Tokens"
        )
    }

    public static var totalRequests: String {
        localized(en: "Requests", zhHans: "总请求数", zhHant: "總請求數", ja: "リクエスト数", ko: "총 요청 수")
    }

    public static var newInput: String {
        localized(en: "New input", zhHans: "新增输入", zhHant: "新增輸入", ja: "新規入力", ko: "신규 입력")
    }

    public static var output: String {
        localized(en: "Output", zhHans: "输出", zhHant: "輸出", ja: "出力", ko: "출력")
    }

    public static var hit: String {
        localized(en: "Hit", zhHans: "命中", zhHant: "命中", ja: "ヒット", ko: "히트")
    }

    public static var cacheHitRate: String {
        localized(en: "Cache hit rate", zhHans: "缓存命中率", zhHant: "快取命中率", ja: "キャッシュヒット率", ko: "캐시 적중률")
    }

    public static var rebuildLocalUsage: String {
        localized(
            en: "Rebuild Local Usage",
            zhHans: "重建本机统计",
            zhHant: "重建本機統計",
            ja: "ローカル統計を再構築",
            ko: "로컬 통계 다시 계산"
        )
    }

    public static var rebuildLocalUsageDetail: String {
        localized(
            en: "Replay today’s and retained eight-day session logs. Preserve the account and valid weekly observation baseline.",
            zhHans: "重新读取今日及保留的近 8 天会话，重算用量和等价金额，保留有效的账户与周观察基线。",
            zhHant: "重新讀取今日及保留的近 8 天會話，重算用量與等價金額，保留有效的帳戶及週觀察基線。",
            ja: "今日と保持された過去 8 日間のログを再読込します。アカウントと有効な週間観測の基準は保持されます。",
            ko: "오늘 및 보관된 최근 8일간의 로그를 다시 읽습니다. 계정과 유효한 주간 관측 기준은 유지됩니다."
        )
    }

    public static var launchTitle: String {
        localized(en: "Launch", zhHans: "启动", zhHant: "啟動", ja: "起動", ko: "시작")
    }

    public static var launchAtLogin: String {
        localized(en: "Launch at login", zhHans: "在开机时启动", zhHant: "登入時啟動", ja: "ログイン時に起動", ko: "로그인 시 시작")
    }

    public static var showLocalUsageStatusItem: String {
        localized(
            en: "Show usage and cache hit in menu bar",
            zhHans: "显示消耗和命中状态栏",
            zhHant: "顯示消耗與命中狀態列",
            ja: "消費とヒット率をメニューバーに表示",
            ko: "사용량과 적중률을 메뉴 막대에 표시"
        )
    }

    public static var enableQuotaAlerts: String {
        localized(
            en: "Enable quota alert notifications",
            zhHans: "启用额度预警通知",
            zhHant: "啟用額度預警通知",
            ja: "上限アラート通知を有効にする",
            ko: "한도 경고 알림 사용"
        )
    }

    public static var refreshNow: String {
        localized(en: "Refresh Now", zhHans: "立即刷新", zhHant: "立即重新整理", ja: "今すぐ更新", ko: "지금 새로고침")
    }

    public static var quit: String {
        localized(en: "Quit", zhHans: "退出", zhHant: "結束", ja: "終了", ko: "종료")
    }

    public static var autoLaunchFailure: String {
        localized(
            en: "Launch at login failed: see tooltip",
            zhHans: "开机自启失败：请查看提示",
            zhHant: "登入啟動失敗：請查看提示",
            ja: "ログイン時起動に失敗：詳細を確認してください",
            ko: "로그인 시 시작 실패: 도움말을 확인하세요"
        )
    }

    public static var partialRefreshFailure: String {
        localized(
            en: "Partial refresh failed: see tooltip",
            zhHans: "部分刷新失败：请查看提示",
            zhHant: "部分重新整理失敗：請查看提示",
            ja: "一部の更新に失敗：詳細を確認してください",
            ko: "일부 새로고침 실패: 도움말을 확인하세요"
        )
    }

    public static var rateLimitErrorLabel: String {
        localized(en: "Limit", zhHans: "限额", zhHant: "限額", ja: "制限", ko: "한도")
    }

    public static var localUsageErrorLabel: String {
        localized(en: "Local usage", zhHans: "本机用量", zhHant: "本機用量", ja: "ローカル使用量", ko: "로컬 사용량")
    }

    public static var quotaAlertsErrorLabel: String {
        localized(en: "Quota alerts", zhHans: "额度预警", zhHant: "額度預警", ja: "上限アラート", ko: "한도 경고")
    }

    public static var quotaForecastErrorLabel: String {
        localized(en: "Exhaustion forecast", zhHans: "耗尽预测", zhHant: "用盡預測", ja: "上限到達予測", ko: "소진 예측")
    }

    public static var notificationPermissionDenied: String {
        localized(
            en: "Notifications are disabled; allow them in System Settings",
            zhHans: "通知权限未开启，请在系统设置中允许通知",
            zhHant: "通知權限未開啟，請在系統設定中允許通知",
            ja: "通知が許可されていません。システム設定で通知を許可してください",
            ko: "알림 권한이 꺼져 있습니다. 시스템 설정에서 알림을 허용하세요"
        )
    }

    public static var refreshRateLimitUnavailable: String {
        localized(
            en: "Refresh failed: Codex limit API unavailable",
            zhHans: "刷新失败：Codex 限额接口暂不可用",
            zhHant: "重新整理失敗：Codex 限額介面暫不可用",
            ja: "更新失敗：Codex 制限 API は一時的に利用できません",
            ko: "새로고침 실패: Codex 한도 API를 사용할 수 없습니다"
        )
    }

    public static var refreshUsageUnavailable: String {
        localized(
            en: "Refresh failed: Codex usage API unavailable",
            zhHans: "刷新失败：Codex 用量接口暂不可用",
            zhHant: "重新整理失敗：Codex 用量介面暫不可用",
            ja: "更新失敗：Codex 使用量 API は一時的に利用できません",
            ko: "새로고침 실패: Codex 사용량 API를 사용할 수 없습니다"
        )
    }

    public static var refreshTimeout: String {
        localized(
            en: "Refresh failed: Codex API timed out",
            zhHans: "刷新失败：Codex 接口超时",
            zhHant: "重新整理失敗：Codex 介面逾時",
            ja: "更新失敗：Codex API がタイムアウトしました",
            ko: "새로고침 실패: Codex API 시간 초과"
        )
    }

    public static var refreshStatusUnavailable: String {
        localized(
            en: "Refresh failed: Codex status unavailable",
            zhHans: "刷新失败：Codex 状态暂不可用",
            zhHant: "重新整理失敗：Codex 狀態暫不可用",
            ja: "更新失敗：Codex 状態は一時的に利用できません",
            ko: "새로고침 실패: Codex 상태를 사용할 수 없습니다"
        )
    }

    public static var rateLimitStatusTooltip: String {
        localized(en: "Codex rate limits", zhHans: "Codex 限额", zhHant: "Codex 限額", ja: "Codex 制限", ko: "Codex 한도")
    }

    public static var localUsageStatusTooltip: String {
        localized(
            en: "Codex local token usage",
            zhHans: "Codex 本机 token 用量",
            zhHant: "Codex 本機 token 用量",
            ja: "Codex ローカル token 使用量",
            ko: "Codex 로컬 token 사용량"
        )
    }

    public static var rateLimitRefreshFailedTooltip: String {
        localized(
            en: "Codex rate limit refresh failed; showing last value",
            zhHans: "Codex 限额刷新失败；显示上次结果",
            zhHant: "Codex 限額重新整理失敗；顯示上次結果",
            ja: "Codex 制限の更新に失敗しました。前回の結果を表示しています",
            ko: "Codex 한도 새로고침 실패; 마지막 결과 표시 중"
        )
    }

    public static var localUsageRefreshFailedTooltip: String {
        localized(
            en: "Codex local usage refresh failed; showing last value",
            zhHans: "Codex 本机用量刷新失败；显示上次结果",
            zhHant: "Codex 本機用量重新整理失敗；顯示上次結果",
            ja: "Codex ローカル使用量の更新に失敗しました。前回の結果を表示しています",
            ko: "Codex 로컬 사용량 새로고침 실패; 마지막 결과 표시 중"
        )
    }

    public static var unknownCategory: String {
        localized(en: "Unknown category", zhHans: "未知分类", zhHant: "未知分類", ja: "不明なカテゴリ", ko: "알 수 없는 분류")
    }

    public static var unknown: String {
        localized(en: "Unknown", zhHans: "未知", zhHant: "未知", ja: "不明", ko: "알 수 없음")
    }

    public static var notSet: String {
        localized(en: "Not set", zhHans: "未设置", zhHant: "未設定", ja: "未設定", ko: "설정 안 됨")
    }

    public static func consumption(_ value: String?) -> String {
        let value = value ?? "--"
        return localized(
            en: "Used \(value)",
            zhHans: "消耗 \(value)",
            zhHant: "消耗 \(value)",
            ja: "消費 \(value)",
            ko: "사용 \(value)"
        )
    }

    public static func cacheHit(_ value: String?) -> String {
        let value = value ?? "--"
        return localized(
            en: "Hit \(value)",
            zhHans: "命中 \(value)",
            zhHant: "命中 \(value)",
            ja: "ヒット \(value)",
            ko: "적중 \(value)"
        )
    }

    public static func localUsageTooltip(tokens: String, cacheHit: String, estimatedCost: String? = nil) -> String {
        let costSuffix = estimatedCost.map { "\n\($0)\n\(costEstimateDisclaimer)" } ?? ""
        return localized(
            en: "Codex local today \(tokens), cache hit \(cacheHit)\(costSuffix)",
            zhHans: "Codex 本机今日 \(tokens)，缓存命中 \(cacheHit)\(costSuffix)",
            zhHant: "Codex 本機今日 \(tokens)，快取命中 \(cacheHit)\(costSuffix)",
            ja: "Codex 今日のローカル使用量 \(tokens)、キャッシュヒット \(cacheHit)\(costSuffix)",
            ko: "Codex 오늘 로컬 사용량 \(tokens), 캐시 적중 \(cacheHit)\(costSuffix)"
        )
    }

    public static func localUsageDetail(events: Int, filesWithEvents: Int, filesScanned: Int) -> String {
        localized(
            en: "Events \(events) · Files \(filesWithEvents)/\(filesScanned)",
            zhHans: "事件 \(events) · 文件 \(filesWithEvents)/\(filesScanned)",
            zhHant: "事件 \(events) · 檔案 \(filesWithEvents)/\(filesScanned)",
            ja: "イベント \(events) · ファイル \(filesWithEvents)/\(filesScanned)",
            ko: "이벤트 \(events) · 파일 \(filesWithEvents)/\(filesScanned)"
        )
    }

    public static func resetDateTime(_ iso: String?, short: Bool) -> String {
        guard let date = parseIsoDate(iso) else { return notSet }
        let formatter = DateFormatter()
        formatter.locale = systemFormatLocale
        formatter.timeZone = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate(short ? "MMMdjm" : "yyyyMMMdjmss")
        return formatter.string(from: date)
    }

    public static func resetDisplay(_ date: Date, includeDate: Bool) -> String {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let display = DateFormatter()
        display.locale = systemFormatLocale
        display.timeZone = .autoupdatingCurrent
        if includeDate || !calendar.isDateInToday(date) {
            display.setLocalizedDateFormatFromTemplate(
                calendar.component(.year, from: date) == calendar.component(.year, from: Date()) ? "MMMdjm" : "yyyyMMMdjm"
            )
        } else {
            display.setLocalizedDateFormatFromTemplate("jm")
        }
        return display.string(from: date)
    }

    public static func statusBarResetDate(_ date: Date) -> String {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let formatter = DateFormatter()
        formatter.locale = systemFormatLocale
        formatter.timeZone = .autoupdatingCurrent
        let template: String
        if calendar.isDateInToday(date) {
            template = "jm"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            template = "MMMd"
        } else {
            template = "yyyyMMMd"
        }
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static var systemFormatLocale: Locale {
        let globalDefaults = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        if let identifier = globalDefaults?["AppleLocale"] as? String, !identifier.isEmpty {
            return Locale(identifier: identifier)
        }
        return .autoupdatingCurrent
    }

    static var language: Language {
        let preferred = Locale.preferredLanguages.first ?? Locale.autoupdatingCurrent.identifier
        return language(for: preferred)
    }

    private static func language(for identifier: String) -> Language {
        let normalized = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        let parts = normalized.split(separator: "-").map(String.init)
        guard let language = parts.first else { return .english }
        switch language {
        case "ja":
            return .japanese
        case "ko":
            return .korean
        case "zh", "yue":
            if normalized.contains("-hant")
                || normalized.contains("-hk")
                || normalized.contains("-tw")
                || normalized.contains("-mo")
            {
                return .traditionalChinese
            }
            return .simplifiedChinese
        default:
            return .english
        }
    }

    private static func parseIsoDate(_ iso: String?) -> Date? {
        SharedFormatters.parseISO8601(iso)
    }
}
