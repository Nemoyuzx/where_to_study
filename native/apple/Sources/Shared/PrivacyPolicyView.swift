import SwiftUI

struct PrivacyPolicyView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private static let githubURL = URL(
        string: "https://github.com/Nemoyuzx/where_to_study/blob/main/PRIVACY.md"
    )!

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("WHERE TO STUDY")
                            .font(.caption.bold())
                            .foregroundStyle(theme.secondaryText)
                        Text("隐私声明 / Privacy Policy")
                            .font(.largeTitle.bold())
                            .foregroundStyle(theme.text)
                            .accessibilityIdentifier("screen.privacy-policy")
                        Text("生效日期 / Effective date: 2026-10-05")
                            .font(.callout)
                            .foregroundStyle(theme.secondaryText)
                    }

                    #if os(iOS) && DEBUG
                    if PrivacyPolicyPresentationTiming.isEnabled {
                        MobileDetailPresentationProbe(
                            metricsLabel: "Privacy policy presentation metrics",
                            requestedAt: { PrivacyPolicyPresentationTiming.requestedAt }
                        ).frame(width: 48, height: 10)
                    }
                    #endif

                    Text("Where To Study 是用于查看北京邮电大学个人课表、空教室及相关学习信息的独立非官方客户端，不由学校运营，也不代表学校官方立场。\n\nWhere To Study is an independent, unofficial client for BUPT schedules, empty classrooms, and related study information. It is not operated by or affiliated with BUPT.")
                        .foregroundStyle(theme.text)

                    privacySection(
                        title: "账户与教务请求 / Account and academic requests",
                        body: "学号和密码保存在操作系统的受保护凭据存储中。保存有效凭据且开启自动学期检测后，启动时会自动刷新一次个人课表以校验学期号和第一周周一。你主动请求课表、当天空教室或作业时也会按对应用途通过 HTTPS 使用凭据。个人课表和已登录时优先使用的当天空教室请求发送到 jwglweixin.bupt.edu.cn。维护者无法读取凭据，设置接口也不会返回密码。\n\nCredentials stay in protected OS storage. With valid saved credentials and automatic term detection enabled, the app refreshes the personal schedule once at launch to verify the term identifier and first Monday. Credentials are also used over HTTPS for schedules, same-day classroom availability, or assignments you request. Personal schedule requests and the primary same-day classroom requests for signed-in users go to jwglweixin.bupt.edu.cn. The maintainer cannot read credentials, and settings APIs never return a password."
                    )
                    privacySection(
                        title: "本地数据 / Local data",
                        body: "课表、空教室、校区、学期和功能开关缓存在设备上；收藏会把完整日程快照保存在本机，不上传或跨设备同步。受支持系统上的课程小组件只读取本地课表快照。“清除本地数据”会移除凭据、缓存、收藏、偏好和应用管理的提醒。\n\nSchedules, classroom results, campus, term, and preferences are cached locally. Favorites keep complete event snapshots on this device and are neither uploaded nor synchronized. Course widgets on supported systems read only a local schedule snapshot. “Clear local data” removes credentials, caches, favorites, preferences, and app-managed reminders."
                    )
                    privacySection(
                        title: "节假日数据 / Holiday data",
                        body: "应用通过 unpkg 按年自动更新 holiday-calendar 的中国节假日和调休数据。请求仅含 CN 和年份。Android 已获日历读取权限时，优先采用系统中国节假日日历中明确的休息日和补班日，缺失日期由年度数据补充。日历内容仅在本机处理。\n\nThe app automatically updates China’s public holiday and adjusted workday data by year from holiday-calendar via unpkg. Requests contain only CN and the year. If calendar read access is already granted on Android, the app gives priority to days off and make-up workdays explicitly marked in the system’s Chinese holiday calendar. The annual data fills any missing dates. Calendar contents are processed only on the device."
                    )
                    privacySection(
                        title: "天气、黄历、班车与公开活动 / Weather, almanac, shuttle, and public events",
                        body: "UAPI 按所选校区对应行政区提供天气与基础黄历，不读取 GPS；Timeless 可补充宜忌。where-to-study.cn 从北京邮电大学后勤部公开通知解析班车状态和时刻表。Contest DDL 提供竞赛、会议、期刊专题、夏令营、黑客松与预推免等公开活动；应用比较 GitHub Pages 主源与 https://where-to-study.cn/contest-ddl/data/competitions.json 镜像的生成时间，镜像更新时使用镜像，两者不可用时使用 https://where-to-study.cn/api/contest-events 备用接口。校内竞赛通知由服务器脚本从学校内部网站公开通知页提取整理。用户还可选择公开 HTTPS JSON 自定义日程源；这些公开查询均为不附带凭据或个人数据的 HTTPS GET 请求。各类别均有独立开关，所有显示数据仅供参考。\n\nUAPI provides district-level campus weather and base almanac data without GPS; Timeless may add advice. where-to-study.cn parses shuttle status and timetables from public BUPT Logistics Department notices. Contest DDL provides public events such as competitions, conferences, journal special issues, summer camps, hackathons, and pre-admission programs. The app compares generation times of the GitHub Pages primary feed and the mirror at https://where-to-study.cn/contest-ddl/data/competitions.json, using the mirror when newer; https://where-to-study.cn/api/contest-events remains a fallback if both are unavailable. School notices are extracted by a server-side script from public pages on the university’s internal website. Users may also select a public HTTPS JSON custom feed. These public-data queries are HTTPS GET requests without credentials or personal data. Each category has its own switch, and displayed data is for reference only."
                    )
                    privacySection(
                        title: "课表分享 / Schedule sharing",
                        body: "分享范围可选整学期的普通课程或勾选的普通课程，包含课程名、教师、地点、学期首周周一、星期、周次和节次。文本与二维码为明文，发送前请核对内容。应用只在你主动粘贴或导入时读取分享内容。预览后点击保存，好友课表会独立保存在本机，可单独删除，也会随清除本地数据一起移除。在日历多选具体课程只分享所选周次；与考试、作业截止或自定义日程混选时，只以可读文本分享日期、时间、类型和标题，过滤链接与控制字符，不含考场、教师、账户、座号、成绩、提交状态或内部标识。好友课表不支持再次转发。\n\nYou can share all regular classes in a term or choose individual regular classes. The share includes class names, teachers, locations, the first Monday of the term, weekdays, teaching weeks, and periods. Text and QR codes are readable by recipients. Check the contents before sending. The app reads shared content only when you paste or import it. Saving after preview stores the shared schedule separately on this device. Delete it individually or clear local data to remove it. Selecting individual calendar classes shares only their selected weeks. When classes are combined with exams, assignment deadlines, or custom events, sharing uses readable text containing date, time, type, and title only, filtering links and control characters and excluding exam rooms, teachers, accounts, seats, grades, submission status, and internal identifiers. Received friend schedules cannot be forwarded."
                    )
                    privacySection(
                        title: "当天空教室、预测与服务时间 / Today’s classrooms, forecasts, and service hours",
                        body: "未保存可用教务凭据，或已登录时当天空教室的校方请求失败，应用通过 HTTPS GET 向 where-to-study.cn/api/classrooms 获取两个校区的当天观察数据。该请求不带参数、Cookie 或凭据。平台允许时还可能自动刷新当天空教室。服务时间和未来日期的空教室预测也通过 HTTPS 从 where-to-study.cn 获取，预测请求只携带所选校区和日期。搜索、节次与教学楼筛选以及个人课表联动均在本机完成，查询不上传个人课表或账号，也不附带登录凭据。开放状态根据常规时段估算，空教室预测根据历史样本计算，两者仅供参考。\n\nIf the app has no usable academic credentials, or the university request for today’s classrooms fails while signed in, the app makes an HTTPS GET request to where-to-study.cn/api/classrooms for observations from both campuses. This request has no query parameters, cookies, or credentials. Supported platforms may also refresh today’s classrooms automatically. The app retrieves service hours and future classroom forecasts over HTTPS from where-to-study.cn. Forecast query parameters contain only the selected campus and date. Search, period and building filters, and personal schedule matching run on-device. These requests carry no personal schedule, account information, or login credentials. Opening status is estimated from regular hours and classroom forecasts use historical observations. Both are for reference only."
                    )
                    privacySection(
                        title: "版本更新 / Version updates",
                        body: "应用默认在启动或回到前台时，每 24 小时最多通过 HTTPS 向 where-to-study.cn 匿名检查一次公开版本。该请求不发送账号、Cookie 或登录凭据。你可以在「设置 → 关于本应用」关闭自动检查或手动检查更新。\n\nBy default, when the app launches or returns to the foreground, it anonymously checks where-to-study.cn over HTTPS for public version information at most once every 24 hours. The request carries no account information, cookies, or login credentials. You can disable automatic checks or check manually in Settings → About."
                    )
                    privacySection(
                        title: "云课堂作业 / UCloud assignments",
                        body: "应用仅把密码通过 HTTPS 提交给 auth.bupt.edu.cn 完成统一认证，再用一次性票据换取内存令牌并从 apiucloud.bupt.edu.cn 读取作业。应用不读取浏览器 Cookie，不向 UCloud API 发送密码，也不把票据、Cookie 或令牌写入磁盘。经过白名单、日期及大小校验的课程、作业与原始获取时间保存在应用私有有界缓存，随机非秘密 epoch 绑定缓存作用域，账号与密码不进入业务缓存。启动先恢复缓存，再经同一个数据入口后台更新，课程、作业与教学日历共用进行中的请求；凭据改变或清除数据先撤销旧作用域，清理或状态提交失败保留阻断，不能把旧请求写回或把此前获取时间改成现在。\n\nThe password is submitted only to auth.bupt.edu.cn over HTTPS. A one-time ticket is exchanged for an in-memory token used with apiucloud.bupt.edu.cn. The app reads no browser cookies, sends no password to UCloud APIs, never persists tickets, cookies or tokens. Validated course/assignment business data and original fetch times use bounded app-private storage with a non-secret random epoch, never accounts or passwords in the business cache. Startup restores data before a background update through one shared owner; courses, assignments and the calendar join in-flight requests. Changed credentials or clearing revoke the old scope first. Failed cleanup or state commits retain quarantine; stale requests cannot republish data or replace old fetch times with the current time."
                    )
                    privacySection(
                        title: "QMplus 独立连接 / Independent QMplus connection",
                        body: "QMplus 与北邮教务账号独立。启用后，应用可在隔离的官方网页会话中后台核查已有登录状态并只读同步名称去空白后以大写 EBU 或 BBC 开头的课程及 Assignment／Quiz；应用处于前台时仅验证码或 MFA 自动显示官方窗口，验证完成后继续；其它未知步骤暂停，供你选择手动继续。保存选项首次默认开启，但必须输入资料并点击保存才会写入并授权；明确关闭的选择保留，预选不等于已有凭据或授权。保存的 QMplus 微软账号和密码仅留在本机专属系统 Keychain，不与北邮密码共享，不写入偏好、日志、业务快照或小组件，不上传维护者、不进行云端同步。只在已确认的官方微软登录主页面填写和提交一次常规账号／密码步骤，并可自动选择唯一精确匹配的已保存账号；同一连接内可跨文档延续已确认的身份，已核验且账号匹配的保持登录可自动继续；验证码/MFA由你完成，未识别页面、未匹配账号、新协议或风险确认暂停供手动继续，不绕过验证。官方页面规则变化可能需要手动登录，应用不读取系统浏览器 Cookie。只读脚本仅返回有界 EBU 或 BBC 课程与 Assignment／Quiz 业务快照，不返回密码、Cookie、sesskey、令牌或完整 HTML，不请求 QMplus 日历，不提交作业、开始测验或经过第三方 Worker／本项目服务器。经过校验的业务快照与原始获取时间保存在应用私有有界缓存，并绑定独立 QMplus 身份作用域；重启先恢复，再后台静默更新，缓存存在不代表官方会话有效。退出、更换资料或清除先撤销旧作用域；iOS 17／macOS 14 及以上使用应用专属的可持久隔离 WebKit 存储，较旧的受支持系统使用非持久会话。能否跨重启保留受系统、Cookie 有效期和官方政策限制，不保证永久登录或免 MFA。关闭“启用 QMplus”只暂停连接与同步，保留会话、已保存资料和课程缓存。关闭自动填写会撤销授权并删除专属登录信息；重新核验同一已授权安全记录和相同账号密码后，重复保存会保留有效会话；更换登录资料会清除原 QMplus 会话与快照，避免身份混用。部分失败会保留并标明上次资料；断开连接或清除本地数据会清除应用管理的会话、快照与保存的 QMplus 登录信息，删除失败会提示重试。更换北邮账号不会自动更换 QMplus 身份。官方 QMplus／Microsoft 可按自身政策处理登录信息和网络元数据。\n\nQMplus is independent of BUPT credentials. When enabled, the app may silently check an existing isolated official-web session and read courses whose trimmed names begin with uppercase EBU or BBC, plus Assignment/Quiz activities. Only CAPTCHA or MFA automatically reveals the official window while the app is active; verification then resumes the flow. Unknown steps pause for explicit manual continuation. Saving is selected initially, but credentials are stored and authorized only after entry and an explicit Save. Disabled choices are retained; preselection is not an existing credential or authorization. The QMplus Microsoft account and password are stored only in a dedicated on-device Keychain record, never shared with BUPT credentials, written to preferences, logs, business snapshots or widgets, uploaded to the maintainer, or synchronized through the cloud. Autofill submits each ordinary account/password step at most once, only on a recognized official Microsoft main-frame login page; it may also select the unique exact saved account on a verified official account chooser. Confirmed identity can continue across documents within the same connection, and the verified, account-matched Stay signed in prompt can proceed automatically. You complete CAPTCHA/MFA; unknown pages, unmatched accounts, new agreements or risks pause for explicit manual continuation. Verification is never bypassed. Page changes may require manual sign-in. No system-browser cookies are read. The read-only script returns a bounded EBU or BBC course and Assignment/Quiz snapshot, never passwords, cookies, session keys, tokens or full HTML; it does not request the QMplus calendar, submit work, start quizzes, or use a third-party Worker or this project’s server. Validated business snapshots and original fetch times use bounded app-private storage bound to an independent QMplus identity scope. Restart restores data before a silent update; a cache does not establish a valid login. Logout, changed credentials or clearing revoke the old scope first. iOS 17/macOS 14 and later use an app-specific isolated persistent WebKit store; older supported systems use a nonpersistent session. Retention depends on the OS, cookie lifetime and official policy; permanent sign-in or exemption from MFA is not guaranteed. Turning off Enable QMplus only pauses connection and sync, retaining the session, saved credentials and course cache. Disabling autofill revokes permission and deletes the dedicated credentials. Resaving the same authorized secure record and identical credentials after revalidation retains the valid session; replacement credentials clear the previous QMplus session and snapshot to avoid mixing identities. Partial failures retain labelled prior data. Disconnecting or clearing local data removes app-managed sessions, snapshots and saved QMplus credentials; deletion failures are reported for retry. Changing BUPT credentials does not switch the QMplus identity. Official QMplus/Microsoft services may process sign-in information and network metadata under their own policies."
                    )
                    #if os(macOS)
                    if QMplusCredentialBackend.current == .publicMacOS {
                        privacySection(
                            title: "公共 macOS 渠道 / Public macOS distribution",
                            body: "此公共包使用独立的本机系统 Keychain 记录，遵循系统默认访问控制，不保存明文或放宽可信应用列表。QMplus 授权、偏好、网页会话和业务缓存与商店渠道独立，不读取、迁移或删除商店渠道的 QMplus 资料或 Cookie。首次使用需重新保存并授权，官方服务可能要求重新登录或 MFA。\n\nThis public package uses a separate local system Keychain record with the default OS access controls, without plaintext storage or broader trusted-app access. QMplus authorization, preferences, web sessions and business caches are separate from the Store distribution. Store-channel QMplus data and cookies are not read, migrated or deleted. First use requires saving and authorizing again; official sign-in or MFA may also be required."
                        )
                    }
                    #endif
                    privacySection(
                        title: "系统日历、通知与小组件 / Calendar, notifications, and widgets",
                        body: "只有在你主动操作并授予权限后，应用才会把个人课程或已收藏日程写入系统日历，或安排本地课程通知；只管理带 Where To Study 标记的事件。每日课程摘要与课前提醒默认关闭，分别开启；课前提醒次数及提前分钟数仅保存在本机，不上传。收藏导入使用本机完整快照与稳定标记，重复导入会更新同一事件。课程小组件只在支持的平台提供。相关数据不上传给维护者。\n\nCalendar writes and local course notifications require your action and permission. Daily summaries and before-class reminders are separate, initially disabled choices. Before-class reminder counts and lead times stay on this device and are not uploaded. You can import personal courses or favorite-event snapshots; stable local markers update the same event on repeated imports, and only Where To Study-marked events are managed. Course widgets exist only on supported platforms. This data is not uploaded to the maintainer."
                    )
                    privacySection(
                        title: "不收集的数据与第三方元数据 / Data not collected and third-party metadata",
                        body: "本项目只运营整理公开班车、活动、服务时间、当天空教室和空教室预测数据的固定接口，不提供用户账户、云端同步、广告、分析或行为跟踪服务，也不收集 GPS 位置、联系人、广告标识符、诊断或使用行为。北邮服务、unpkg、UAPI、Timeless、GitHub Pages、Where To Study 固定公开接口和用户选择的自定义日程服务器可能依据各自政策处理 IP 地址、请求时间等普通网络元数据。\n\nThe project operates fixed endpoints for public shuttle and event data, service hours, today’s classroom availability, and classroom forecasts. It provides no user accounts, cloud synchronization, advertising, analytics, or behavioral tracking and does not collect GPS location, contacts, advertising identifiers, diagnostics, or usage behavior. BUPT services, unpkg, UAPI, Timeless, GitHub Pages, the fixed public Where To Study endpoints, and a user-selected custom schedule server may process ordinary network metadata such as IP address and request time under their own policies."
                    )
                    privacySection(
                        title: "独立教学云密码与课程删除 / Teaching cloud password and course deletion",
                        body: "你可为相同学号单独设置教学云平台密码，同样保存在系统 Keychain 中，仅用于教学云作业认证；未设置时使用教务密码。更换账号不会复用原账号的独立密码。课程删除记录按账号和学期保存在本机，可仅删除一次课程或本学期整门课程，刷新后仍生效，可在个人账户中恢复。它们会同步影响本地课表、空闲节次、课程小组件与提醒，不修改学校选课、作业或已导出的系统日历事件；清除本地数据时一并删除。\n\nYou can save a separate teaching cloud password for the same student ID in Keychain, used only for assignment authentication. Without it, the academic password is used. Changing accounts never reuses the previous account’s separate password. Course deletions are stored locally by account and semester, cover one occurrence or the entire course, survive refresh, and can be restored in Personal Account. They affect the local timetable, free periods, widgets, and reminders, without changing university enrollment, assignments, or exported calendar events. Clear local data also removes these records."
                    )
                    privacySection(
                        title: "保留与删除 / Retention and deletion",
                        body: "凭据与缓存保留在设备上，直到被替换、清除或随卸载移除；清除本地数据不会删除学校或第三方持有的记录。\n\nCredentials and caches stay on your device until replaced, cleared, or removed with the app. Clearing local data does not delete records held by BUPT or third parties."
                    )
                    privacySection(
                        title: "安全与联系 / Security and contact",
                        body: "请按 SECURITY.md 报告安全问题；隐私问题可在 GitHub 提交不含敏感信息的 Issue。请勿公开账号、密码、令牌、个人课表或其他敏感数据。\n\nFollow SECURITY.md for security reports. Privacy questions may be opened as non-sensitive GitHub issues. Never publish accounts, passwords, tokens, personal schedules, or other sensitive data."
                    )

                    Link(destination: Self.githubURL) {
                        Label("在 GitHub 查看完整声明 / Full policy on GitHub", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("action.open-privacy-github")
                }
                .padding(20)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .background(theme.configuration.preset == .default ? theme.background : theme.elevated)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .accessibilityIdentifier("action.dismiss-privacy-policy")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 520, idealHeight: 720)
        #endif
    }

    private func privacySection(title: String, body: String) -> some View {
        PrivacyPolicySection(title: title, content: body)
    }
}

// A separate body keeps text shaping and theme resolution lazy as well as the
// section's layout; creating the scroll container does not measure every block.
private struct PrivacyPolicySection: View {
    @Environment(\.appTheme) private var theme
    let title: String
    let content: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(title)
                .font(.headline)
                .foregroundStyle(theme.text)
            Text(content)
                .font(.callout)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// The stable screen owns the reference without observing its publications.
// Only the small presentation host observes changes, so neither the Settings
// body nor its widget previews need to update when the sheet opens/closes.
@MainActor
final class PrivacyPolicyPresentation: ObservableObject {
    @Published var isPresented = false
}

struct PrivacyPolicyPresentationHost: View {
    @ObservedObject var presentation: PrivacyPolicyPresentation

    var body: some View {
        Color.clear
            .sheet(isPresented: $presentation.isPresented) {
                PrivacyPolicyView().buttonStyle(.automatic)
            }
    }
}

struct PrivacyPolicyButton<LabelContent: View>: View {
    private let presentation: PrivacyPolicyPresentation
    private let beforePresent: @MainActor () -> Void
    private let label: LabelContent

    init(presentation: PrivacyPolicyPresentation, beforePresent: @escaping @MainActor () -> Void = {},
         @ViewBuilder label: () -> LabelContent) {
        self.presentation = presentation
        self.beforePresent = beforePresent
        self.label = label()
    }

    var body: some View {
        Button {
            guard !presentation.isPresented else { return }
            #if os(iOS) && DEBUG
            PrivacyPolicyPresentationTiming.begin()
            #endif
            AppHaptics.impact()
            beforePresent()
            presentation.isPresented = true
        } label: {
            label
        }
    }
}
