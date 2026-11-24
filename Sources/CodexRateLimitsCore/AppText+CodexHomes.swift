import Foundation

extension AppText {
    public static var codexHomes: String {
        localized(en: "Codex Folders", zhHans: "Codex 配置目录", zhHant: "Codex 設定目錄", ja: "Codex フォルダ", ko: "Codex 폴더")
    }

    public static var switchCodexHome: String {
        localized(
            en: "Choose Codex Folders…",
            zhHans: "切换 Codex 配置目录…",
            zhHant: "切換 Codex 設定目錄…",
            ja: "Codex フォルダを選択…",
            ko: "Codex 폴더 선택…"
        )
    }

    public static var officialAccountFolder: String {
        localized(en: "Official account", zhHans: "官方账户目录", zhHant: "官方帳戶目錄", ja: "公式アカウント", ko: "공식 계정")
    }

    public static var localUsageFolders: String {
        localized(
            en: "Folders included in local daily usage",
            zhHans: "计入本机日统计的目录",
            zhHant: "計入本機日統計的目錄",
            ja: "本日のローカル統計に含めるフォルダ",
            ko: "로컬 일일 통계에 포함할 폴더"
        )
    }

    public static var codexHomeScope: String {
        localized(
            en: "Official limits and weekly observations follow the selected account. Daily usage combines the checked folders.",
            zhHans: "官方额度与周观察跟随所选账户目录；本机日统计汇总勾选的目录。",
            zhHant: "官方額度與週觀察跟隨所選帳戶目錄；本機日統計彙總勾選的目錄。",
            ja: "公式上限と週間観測は選択したアカウントに従います。本日の統計はチェックしたフォルダを合計します。",
            ko: "공식 한도와 주간 관측은 선택한 계정을 따릅니다. 일일 통계는 체크한 폴더를 합산합니다."
        )
    }

    public static var rescanFolders: String {
        localized(en: "Rescan", zhHans: "重新扫描", zhHant: "重新掃描", ja: "再スキャン", ko: "다시 검색")
    }

    public static var addCodexFolder: String {
        localized(en: "Add Folder…", zhHans: "添加目录…", zhHant: "新增目錄…", ja: "フォルダを追加…", ko: "폴더 추가…")
    }

    public static var applyCodexFolders: String {
        localized(en: "Apply and Refresh", zhHans: "应用并刷新", zhHant: "套用並重新整理", ja: "適用して更新", ko: "적용 후 새로 고침")
    }

    public static var cancelFolderSelection: String {
        localized(en: "Cancel", zhHans: "取消", zhHant: "取消", ja: "キャンセル", ko: "취소")
    }

    public static var folderUnavailable: String {
        localized(en: "Folder unavailable", zhHans: "目录不可用", zhHant: "目錄無法使用", ja: "フォルダが利用できません", ko: "폴더를 사용할 수 없음")
    }

    public static var folderSelectionError: String {
        localized(
            en: "Choose an available Codex folder.",
            zhHans: "请选择一个可用的 Codex 配置目录。",
            zhHant: "請選擇可用的 Codex 設定目錄。",
            ja: "利用可能な Codex フォルダを選択してください。",
            ko: "사용 가능한 Codex 폴더를 선택하세요."
        )
    }

    public static var folderApplyError: String {
        localized(
            en: "Could not save folder choices.",
            zhHans: "无法保存目录选择。",
            zhHant: "無法儲存目錄選擇。",
            ja: "フォルダの選択を保存できませんでした。",
            ko: "폴더 선택을 저장할 수 없습니다."
        )
    }

    public static func codexFolderEvidence(_ candidate: CodexHomeCandidate) -> String {
        guard candidate.isAvailable else { return folderUnavailable }
        var values: [String] = []
        if candidate.hasAuthentication {
            values.append(localized(en: "login record", zhHans: "登录记录", zhHant: "登入紀錄", ja: "ログイン記録", ko: "로그인 기록"))
        }
        if candidate.hasConfiguration {
            values.append(localized(en: "configuration", zhHans: "配置", zhHant: "設定", ja: "設定", ko: "설정"))
        }
        if candidate.hasSessions {
            values.append(localized(en: "sessions", zhHans: "会话", zhHant: "工作階段", ja: "セッション", ko: "세션"))
        }
        return values.isEmpty
            ? localized(en: "Empty folder", zhHans: "空目录", zhHant: "空目錄", ja: "空のフォルダ", ko: "빈 폴더")
            : values.joined(separator: " · ")
    }

    public static func accountSource(_ context: CodexAccountContext?) -> String {
        let label = context?.accountLabel ?? context.map { URL(fileURLWithPath: $0.codexHome).lastPathComponent } ?? "--"
        let unknown = context?.scopeKey == nil
        return localized(
            en: "Account: \(label)\(unknown ? " · identity unconfirmed" : "")",
            zhHans: "账户：\(label)\(unknown ? " · 身份未确认" : "")",
            zhHant: "帳戶：\(label)\(unknown ? " · 身分未確認" : "")",
            ja: "アカウント：\(label)\(unknown ? " · 未確認" : "")",
            ko: "계정: \(label)\(unknown ? " · 미확인" : "")"
        )
    }

    public static func accountSourceDetail(_ context: CodexAccountContext?) -> String {
        guard let context else { return accountSource(nil) }
        let scope = localized(
            en: "Quota, balance and resets belong to this account. Today’s usage totals all local sources.",
            zhHans: "额度、余额和重置次数属于此账户；今日用量为本机所有来源合计。",
            zhHant: "額度、餘額與重置次數屬於此帳戶；今日用量為本機所有來源合計。",
            ja: "上限・残高・リセットはこのアカウントの値です。今日の使用量はこの Mac 全体の合計です。",
            ko: "한도, 잔액, 초기화 횟수는 이 계정 기준입니다. 오늘 사용량은 이 Mac 전체의 합계입니다."
        )
        return "\(accountSource(context))\n\(scope)\nCodex home: \(context.codexHome)\nAuth: \(context.authenticationSource)\nLimit: \(context.limitID)"
    }
}
