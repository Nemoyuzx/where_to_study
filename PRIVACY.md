# 隐私声明 / Privacy Policy

生效日期 / Effective date: 2026-10-05

0.4.4 版本更新说明 / Updated for 0.4.4: 2026-12-26

Where To Study 是用于查看北京邮电大学个人课表、空教室及相关学习信息的独立非官方客户端，不由北京邮电大学运营，也不代表学校官方立场。

Where To Study is an independent, unofficial client for viewing BUPT schedules, empty classrooms, and related study information. It is not operated by or affiliated with Beijing University of Posts and Telecommunications.

## 账户与教务请求 / Account and academic requests

你输入的学号和密码保存在操作系统的受保护凭据存储中。应用会在你主动获取课表或课程作业时，按下述用途通过 HTTPS 使用这些凭据。课表请求会发送到 `jwglweixin.bupt.edu.cn`。已保存教务凭据时，当天空教室优先查询该教务接口。保存有效凭据且开启“自动检测当前学期”后，应用还会在启动时自动刷新一次个人课表，用于校验学期号和第一周周一。当天空教室还可能在启动、回到前台，或平台允许的每日约 07:00 后台任务中自动刷新。项目维护者无法读取这些凭据，设置接口也不会返回已保存的密码。

The account and password you enter are stored in the operating system's protected credential storage. The app uses them over HTTPS when you request schedules or assignments as described below. Schedule requests go to `jwglweixin.bupt.edu.cn`, which is also the first source for today's classroom availability when academic credentials are saved. After valid credentials are saved and automatic term detection is enabled, the app refreshes the personal schedule once at launch to verify the term identifier and first Monday. Today's classroom availability may refresh at launch, on returning to the foreground, or around 07:00 where the platform permits background work. The maintainer cannot read these credentials, and settings APIs never return a saved password.

## 成绩与考试安排 / Grades and exam arrangements

“课程”一级页面保留独立的成绩、考试安排与教学云作业 DDL 栏目；你可以主动获取或刷新，切换栏目本身不触发重复登录。作业使用设置中的教学云密码，留空则沿用教务密码。登录令牌仅在当前应用进程的内存中按账户及密码隔离复用，不写入磁盘或传给本应用服务端。优先遵守服务提供的令牌有效期；没有有效期信息时使用有界短期缓存。明确认证失效时最多重新登录重试一次；更改北邮账户／密码、清除数据或切换示例模式会使对应北邮会话失效。关闭进程后需重新登录。QMplus 官方网页登录是另一条独立链路，不使用这些北邮凭据。

The primary Courses page keeps separate Grades, Exams, and Teaching Cloud Assignments tabs with explicit fetch/refresh controls. Switching tabs does not itself repeat login. Assignments use the separate Teaching Cloud password, or the academic password when it is blank. Login sessions are reused only in process memory, scoped to the account and password, never written to disk or sent to this app's server. Advertised token expiry is respected; tokens without expiry metadata use a bounded short lifetime. Explicit authentication expiry permits at most one login retry. BUPT account/password changes, data clearing, or switching to demo mode invalidate the relevant BUPT session. Restarting the process requires a new login. Official QMplus web sign-in is independent and does not use these BUPT credentials.

主动打开“课程 → 成绩”后，应用使用已保存的教务账号和教务密码直接通过 HTTPS 从 `jwglweixin.bupt.edu.cn` 获取学校学期列表、本人课程成绩及学校返回的绩点。教学云平台的独立密码不用于此查询；不会查询其他学生。成绩不写入磁盘、不上传至本项目服务端或参考项目的代理服务；图形端只在当前会话的有界内存中短期复用，并在账号或相关凭据变化、清除数据后失效。终端的显式打印／JSON 输出会显示用户主动请求的成绩，请勿分享包含个人成绩的终端记录。

Opening Courses → Grades uses the saved academic account and academic password over HTTPS directly with `jwglweixin.bupt.edu.cn` to retrieve university semesters, your course results, and university-provided GPA. It does not use the separate teaching cloud password or query other students. Grades are not saved to disk or sent to this project's server or a reference project's proxy. Graphical clients reuse them only briefly in bounded session memory, invalidated on account or relevant credential changes and clearing data. Explicit terminal/JSON output contains the grades you request; do not share terminal records containing private results.

个人课表刷新会在同次教务登录中同步读取考试安排，包括课程名称、日期／时间、地点和接口提供的座位等信息，并按账号、学期随原始课表缓存于本机。考试与课程重叠时，仅在本地有效日程中隐藏冲突的单次课程；不会修改学校记录。失败时可保留同账号同学期的旧考试并明确提示过期，成功返回空列表会清除旧安排；未知时间不会被虚构为某一节课。清除本地数据会同时删除考试缓存。

Timetable refresh retrieves exam arrangements in the same university login, including course name, date/time, location, and a seat if supplied, and caches them locally with the original timetable by account and semester. Exams hide only conflicting course occurrences in the local effective schedule, without modifying university records. A failed request may retain clearly marked older exams only for the same account and semester; a successful empty result clears them. Unknown times are not replaced with invented class periods. Clearing local data also removes exam caches.

## 本地数据 / Local data

个人课表、空教室结果、校区、学期和功能开关会缓存在设备上，以减少重复请求。收藏活动时，应用还会在设备上保存该日程的完整快照，使其在来源关闭、失败或删除条目后仍能显示；收藏不会上传或跨设备同步。受支持系统上的课程小组件只读取本地课表快照。你可以取消单条收藏，或在设置中使用“清除本地数据”删除应用保存的凭据、课表、空教室和节假日缓存、收藏、偏好设置、应用管理的提醒任务，以及 QMplus 会话和业务快照。

Schedules, classroom results, campus, term, and feature preferences are cached on your device to reduce repeated requests. Favoriting an event also stores its complete snapshot on that device so it remains visible if its source is disabled, unavailable, or removes the item; favorites are neither uploaded nor synchronized between devices. Course widgets on supported systems read only a local schedule snapshot. You can remove individual favorites or use “Clear local data” in Settings to remove saved credentials, schedule, classroom and holiday caches, favorites, preferences, app-managed reminder tasks, and the app-owned QMplus session and business snapshot.

课程删除仅是本地课表编辑：可删除某日的一次课程，或本学期整门课程的排课。应用保留原始课表并另存按账号和学期隔离的删除记录，刷新时重新应用，用户可在设置中恢复。这些记录会影响本机课程显示、空闲节次、受支持的小组件与课程提醒，不修改学校选课、学校作业或先前独立导出的系统日历事件；清除本地数据会一并删除记录。图形客户端使用现有应用私有存储，终端客户端沿用其受文件权限保护的本地存储。

Course deletion is a local timetable edit: remove one dated occurrence or all meetings of a course in the current semester. The original timetable is retained, with separate account- and semester-scoped deletion records re-applied after refresh and restorable in Settings. Edits affect local course displays, free periods, supported widgets and reminders; they do not alter university enrollment, assignments, or previously exported system-calendar events. Clearing local data removes these records. Graphical clients use app-private storage; terminal clients retain their permission-protected local-file storage.

手动添加的个人活动包含名称、日期、可选起止时间、地点和备注，保存在本机，独立于教务账号。切换账号、刷新课表或换学期后仍可查看。可逐项删除，图形客户端也可通过「清除本地数据」一并删除。CLI 与 TUI 共用当前系统用户的活动文件，可用 `activity clear` 清除。应用不会把活动记录上传到学校或项目服务器。切换日历日期时，已启用的黄历等服务仍会按各自设置查询所选日期。

Manually added events contain a name, date and optional times, location and notes. They stay on the device independently of your school account and remain visible across account changes, timetable refreshes and terms. Delete individual events or clear the app’s local data. The CLI and TUI share an event file for the current system user. Use `activity clear` to clear it. The app does not upload event records to the school or project servers. Enabled services such as the almanac can still query the selected date as you navigate the calendar.

## 节假日数据 / Holiday data

应用通过 unpkg 按年获取 holiday-calendar 的中国节假日与调休数据。2027 年及以前使用 1.5.0，之后按年度获取上游最新版。请求路径包含地区 CN 和年份，不发送账号、课表、空教室记录或设备日历内容。年度数据在本机缓存。用户主动将课程写入系统日历的功能保持不变。

Android 已有日历读取权限时，应用在本机识别中国节假日专用日历，读取事件标题、起止时间和全天标记。明确的休息日与补班日优先，缺失或冲突的日期用年度数据补充。设备日历内容仅在本机内存中处理，不上传或写入年度缓存。未授权或撤销授权后直接使用年度数据。

The app retrieves and caches Chinese public holidays and adjusted workdays from holiday-calendar through unpkg. It uses version 1.5.0 through 2027 and checks the latest release for later years. Requests include the region CN and year, and exclude account details, course schedules, classroom records and device calendar contents. You can still choose to export courses to your calendar.

On Android, if calendar read access has already been granted, the app identifies dedicated Chinese holiday calendars on the device and reads event titles, start and end times, and all-day flags. Explicit days off and make-up workdays take precedence. Annual data fills missing or conflicting dates. Device calendar entries are processed in memory only and never uploaded or added to the annual cache. If access is unavailable or revoked, the app uses annual data directly.

## 天气、黄历与公开活动 / Weather, almanac, and public events

天气功能通过 UAPI 按所选校区对应的海淀或昌平行政区获取今日、明日天气，不读取 GPS 或精确位置。黄历功能通过 UAPI 获取基础农历信息，并可能通过 Timeless API 补充“宜/忌”。Contest DDL 的 GitHub Pages 主源提供学科竞赛、学术会议、期刊专题、夏令营、预推免和黑客松数据；客户端会与 `https://where-to-study.cn/contest-ddl/data/competitions.json` 镜像比较有效的 `generated_at`，镜像更新时使用镜像，两者都不可用时才访问原固定备用 API。校内竞赛通知由服务器脚本从学校内部网站的公开通知页提取整理，再由同域名下的固定 HTTPS API 提供。教学日历中的学科竞赛、学术会议、校内通知、夏令营和黑客松分别由对应开关控制；独立的“重要事件”查询页始终允许用户主动搜索这些公开数据，不包含课程作业或自定义日程。

Weather uses UAPI to request today and tomorrow for the Haidian or Changping administrative district associated with the selected campus; it does not read GPS or precise location. Almanac data comes from UAPI, with optional `宜`/`忌` advice from the Timeless API. Contest DDL's GitHub Pages source provides public deadlines. Clients compare valid `generated_at` timestamps with the fixed mirror at `https://where-to-study.cn/contest-ddl/data/competitions.json`, use the mirror when newer, and use the existing backup API only when both static sources are unavailable. School competition notices are extracted and organized by a server-side script from public notice pages on the university's internal website, then exposed through a fixed HTTPS API on the same domain. Calendar display switches separately control competitions, conferences, school notices, summer camps, and hackathons. The user-opened Important Events query remains searchable independently and contains neither assignments nor custom-feed items.

未保存教务凭据，或当天教务空教室查询失败时，应用通过 `https://where-to-study.cn/api/classrooms` 的公开 GET 获取当天数据。服务时间通过 `https://where-to-study.cn/api/dining-hours` 获取。其它日期空教室通过 `https://where-to-study.cn/api/classrooms/forecast` 查询，参数只有校区和日期。终端也可使用此预测接口查询当天。这些公开请求均不附带教务或 QMplus 凭据、个人课表或定位信息。个人空闲节次在本机计算。

A public GET to `https://where-to-study.cn/api/classrooms` retrieves today's availability when academic credentials are unavailable or the academic classroom request fails. Service hours come from `https://where-to-study.cn/api/dining-hours`. Classroom forecasts use `https://where-to-study.cn/api/classrooms/forecast` with only the campus and date as query parameters. Terminal clients can also use the forecast endpoint for today. These public requests carry no academic or QMplus credentials, personal timetable, or device location. Personal availability is calculated on your device.

班车查询通过固定接口 `https://where-to-study.cn/api/shuttle-bus` 获取北京邮电大学后勤部公开通知及官方时刻表的结构化结果。客户端只发送无凭据 HTTPS `GET`，不上传学号、密码、课表、校区选择、GPS 或其他个人数据；服务端可能按其政策处理 IP 地址、请求时间等普通网络元数据。自动识别结果仅供参考，节假日、停运和临时调整以后勤部原文为准。

Shuttle queries retrieve structured public Logistics Department notices and official timetables from the fixed `https://where-to-study.cn/api/shuttle-bus` endpoint. The client sends only a credential-free HTTPS `GET`; no student ID, password, schedule, campus selection, GPS, or other personal data is uploaded. The server may process ordinary network metadata such as IP address and request time under its own policy. Automatically structured results are for reference only; rely on the original Logistics Department notice for holidays, suspensions, and temporary changes.

你可以选择填写公开的 HTTPS JSON 地址作为自定义日程来源。应用不会向该地址附带教务凭据、Cookie、token、课表、教室或作业数据；地址不得含用户信息、片段、回环地址或私网 IP 字面量，客户端拒绝重定向并限制响应大小与请求频率。该服务器仍可能按照自己的政策处理 IP 地址、请求时间等普通网络元数据。接口格式与约束见[自定义日程接口规范](docs/custom-schedule-api.md)。

You may optionally provide a public HTTPS JSON URL as a custom schedule source. The app sends no academic credentials, cookies, tokens, schedules, classrooms, or assignments to that URL. URLs containing user information, fragments, loopback hosts, or private literal IP addresses are rejected; redirects, oversized responses, and excessive requests are also rejected. The server may still process ordinary network metadata such as IP address and request time under its own policy. See the [custom schedule feed specification](docs/custom-schedule-api.md) for the format and constraints.

对 `https://where-to-study.cn/contest-ddl/data/competitions.json`、`https://where-to-study.cn/api/contest-events`、`https://where-to-study.cn/api/contest-notices` 和 `https://where-to-study.cn/api/shuttle-bus` 的请求仅为发往固定 HTTPS 主机、不接受重定向且限制响应大小的无凭据 `GET`；请求不包含 Cookie、token、课表、教室、作业或其他个人数据。卡片中的所有天气、民俗、班车和截止日期信息均仅供参考，请以实际官方信息为准。

Requests to `https://where-to-study.cn/contest-ddl/data/competitions.json`, `https://where-to-study.cn/api/contest-events`, `https://where-to-study.cn/api/contest-notices`, and `https://where-to-study.cn/api/shuttle-bus` are credential-free `GET` requests to the fixed HTTPS host, reject redirects, and enforce response-size limits. They contain no cookies, tokens, schedules, classrooms, assignments, or other personal data. All weather, folklore, shuttle, and deadline information shown in the app is for reference only; rely on actual official information.

## 云课堂作业 / UCloud assignments

“个人账户”可为同一学号另设教学云平台密码，仅用于作业认证，保存于与教务密码相同的受保护凭据存储；未单独设置时使用教务密码。同账号编辑时留空保留已保存的独立密码，选择“改用教务密码”并保存才会清除该覆盖。更换学号不会继承旧账号的教学云密码；有效凭据改变后，旧作业会话及缓存失效。终端客户端的凭据文件仅允许当前用户读写，不等同于系统钥匙串加密。

Personal Account can store a separate teaching cloud password for the same student ID, used only for assignment authentication and kept in the same protected credential store as the academic password. If unset, the academic password is used. Leaving an edit blank for the same account retains its saved override; explicitly choosing and saving “Use academic password” clears that override. A different student ID never inherits the previous account's cloud password. Effective credential changes invalidate old assignment sessions and caches. Terminal clients use owner-only credential files, which are not equivalent to OS keychain encryption.

应用在启动时先恢复经过校验的本机课程与作业缓存，再在后台更新；课程、作业页和教学日历共用同一个教学云数据入口及进行中的请求。更新时从安全存储临时读取已保存的北邮账号和有效教学云密码，只通过 HTTPS 提交给 `auth.bupt.edu.cn`，再用一次性票据换取内存令牌，从 `apiucloud.bupt.edu.cn` 读取课程与作业。不读取浏览器 Cookie，不向 UCloud API 发送密码，不将认证票据、Cookie 或令牌落盘。经过字段、大小及来源校验的课程和作业业务资料、原始获取时间与非秘密的随机缓存作用域标记保存在应用私有有界缓存中；凭据仍由独立安全存储管理。有效凭据改变或清除本地数据先撤销旧作用域，阻止旧请求写回。更新失败或部分失败保留并标注此前资料，不把缓存获取时间改成本次更新时间。

At launch, validated local course and assignment data appears before a background update. Courses, assignments and the calendar share one Teaching Cloud fetch owner and in-flight requests. Updating uses protected credentials only over HTTPS with `auth.bupt.edu.cn`, obtains an in-memory token, and reads courses and assignments from `apiucloud.bupt.edu.cn`. The app does not read browser cookies, send passwords to UCloud APIs, or persist authentication tickets, cookies or tokens. Validated business data, original fetch times and non-secret random cache-scope metadata use bounded app-private storage; credentials remain separately protected. Effective credential changes or clearing revoke the old scope before old requests can write back. Failed or partial updates retain clearly labelled prior information without replacing its fetch time with the current time.

## QMplus 独立连接 / Independent QMplus connection

原生 macOS 公共 DMG/ZIP 的 QMplus 资料使用与商店渠道独立的本机系统 Keychain 记录，遵循系统默认访问控制，不保存明文、不放宽可信应用列表。iOS、TestFlight／App Store 继续使用原 Data Protection Keychain。公共渠道的授权、保存偏好、功能开关、网页会话标识与业务缓存独立，不读取、迁移或删除商店渠道的 QMplus 资料或 Cookie；首次使用需重新保存并授权一次，官方服务可能要求重新登录／MFA。未知分发标记阻断 QMplus，不会因存储失败而自动切换后端。

Native macOS public DMG/ZIP packages keep QMplus credentials in a separate local system Keychain record with the default OS access controls, without plaintext storage or broader trusted-app access. iOS and TestFlight/App Store retain the existing Data Protection Keychain. Public-channel authorization, save preferences, the feature switch, web-session identifiers and business caches are separate; Store-channel QMplus data and cookies are not read, migrated or deleted. First use requires saving and authorizing again, and official sign-in/MFA may be required. Unknown distribution markers block QMplus; storage failure does not select another backend.

QMplus 与北邮账号独立。你主动连接时，应用使用自己的隔离官方网页会话，不读取系统浏览器 Cookie，也不把北邮教务或教学云密码发送给 QMplus。保存选项首次默认开启；只有填写资料并点击保存后，才会在本机安全存储中保存并按所选项授权自动填写。已明确关闭的选项会保留，预选不代表已有凭据或已授权。保存资料使用 Apple Keychain、Android Keystore、HarmonyOS Asset Store、Windows Credential Manager 或 Linux Secret Service，与北邮凭据分开；不能访问安全存储时不会退回明文。授权后，仅在已核验的官方 Microsoft 页面自动选择精确匹配的已保存账号，并在已确认的账号／密码表单尝试一次普通 Next／Sign in。已确认且身份匹配的账号、密码和普通“保持登录”步骤可后台完成，跨页面只保留本次连接已确认的身份，不重试密码。应用在前台检测到验证码或 MFA 时自动显示官方窗口，完成验证后继续；未匹配账号、未知页面、风险或新协议会暂停，供你选择手动继续。有效会话优先只读同步。更换 QMplus 身份或登录资料会撤销旧连接，旧网页区不能用于新身份。关闭“启用 QMplus”只暂停连接和同步，保留已保存登录资料、官方网页会话及课程缓存。关闭自动填写会撤销本机授权；Apple 的“关闭自动填写并删除 QMplus 登录信息”还会删除已保存资料。删除登录资料、退出并清除数据或清除本地数据，会删除相应的独立安全记录。删除失败会提示重试，不能把本次停用误称永久删除。系统密码管理器由你自行控制。本项目服务器不会接收 QMplus 登录资料、身份或课程数据。

独立的共享只读脚本从官方 QMplus 读取已登记课程目录，仅保留完整课名去掉首尾空白后以大写 `EBU` 或 `BBC` 开头的课程。对于已确认属于当前学期的课程，脚本读取已发布的作业、测验及其可验证时间。脚本不请求日历或 Timeline，不提交作业、开始测验、上传文件或访问答案与评分反馈。业务快照不包含密码、Cookie、`sesskey`、认证令牌或完整 HTML，不使用第三方 Worker 代理。保存的密码仅用于你授权的官方登录填写，不进入业务快照、日志、截图、剪贴板、通知或小组件。

QMplus is independent of the BUPT account. An explicit connection uses an app-owned isolated official web session, never system-browser cookies or BUPT passwords. Saving is selected on first use, but credentials are stored and authorized according to your choice only after you enter them and choose Save. Explicitly disabled choices are retained; a preselected control does not represent an existing credential or authorization. Separate QMplus settings use Apple Keychain, Android Keystore, HarmonyOS Asset Store, Windows Credential Manager or Linux Secret Service, separate from BUPT credentials; unavailable secure storage never falls back to plaintext. Once authorized, verified official Microsoft pages may automatically select an exact match for the saved account and fill verified username/password forms with one ordinary Next/Sign in submission per step. Verified account/password steps and the identity-matched ordinary Stay signed in prompt can run in the background. Confirmed identity carries across documents only within the same connection; passwords are never retried. CAPTCHA or MFA reveals the official window while the app is active, then the flow continues after verification. Unmatched accounts, unknown pages, risk or new terms pause for an explicit manual continuation. Valid sessions synchronize read-only first. Changing QMplus identity or credentials retires the old connection; the old web store cannot be used for the new identity. Turning off “Enable QMplus” only pauses connection and sync while retaining saved credentials, the official web session and the course cache. Turning autofill off revokes local authorization; the combined Apple “Disable autofill and delete QMplus sign-in details” action also deletes saved credentials. Deleting credentials, disconnecting and clearing data, or clearing local data removes the corresponding separate secure record. Failed removal is reported, not misrepresented as permanent deletion. Your OS password manager remains under your control. This project's server receives no QMplus credentials, identity or course data.

The shared read-only script retrieves the enrolled course directory from official QMplus and retains courses whose full names begin with uppercase `EBU` or `BBC` after trimming leading and trailing whitespace. For courses confirmed to be in the current term, it retrieves published Assignment/Quiz information and verifiable times. It never requests calendar/Timeline, submits assignments, starts quizzes, uploads files, reads answers or grading feedback, or uses third-party Worker proxies. Business snapshots exclude passwords, cookies, Moodle session keys, authentication tokens and full HTML. Saved passwords are used only for authorized official sign-in filling, never business snapshots, logs, screenshots, clipboard, notifications or widgets.

课程被标为当前、其它或学期未确认；证据不足时不会猜为本学期。官方网页的伦敦时间按英国夏令时解析；不存在、重复或尚未公布的时间不会被猜成一个具体截止日期，原文可保留供核对。受限模块是正常权限状态，不等于同步失败；请求真正部分失败时，客户端会保留明确标注的已核实或上次成功资料，不把失败当成课程已删除。详情与准确截止时间请以 QMplus 官方课程页面为准。

Courses are classified as current, other, or term unknown; weak evidence does not turn an old or uncertain course into a current one. London times follow UK daylight-saving rules. Nonexistent, ambiguous, or unpublished times are not replaced with invented deadlines; original wording may remain for verification. A restricted module is an ordinary permission state, not automatically a failed sync. On a genuine partial request failure, clients retain clearly marked verified or previously successful information rather than treating missing data as deleted. Rely on the official QMplus course page for definitive details and deadlines.

QMplus 网页会话属于本应用，不与设备浏览器共享。Android 使用独立 WebView 进程／profile，并让引擎保存 Cookie；原生 iOS 17／macOS 14 及以上使用应用专属的隔离持久 WebKit data store，较旧的受支持 Apple 系统使用非持久会话。Tauri 在 Windows／Linux 使用应用私有的专用 WebEngine 数据目录，在 macOS 14 及以上使用独立命名的 WebKit data store，更旧 macOS 使用 incognito。HarmonyOS 使用应用内普通 ArkWeb 持久数据区，当前只供 QMplus 使用；它不是 SDK 的独立命名 profile，其它网页不得共享该区。Cookie 和网页存储由系统 WebEngine 在本机管理，不导出为业务快照、日志或本项目服务器上的数据。各平台均在应用私有有界缓存中保存经过校验的 QMplus 课程、活动及原始获取时间，并绑定独立 QMplus 身份作用域。重启先显示此前资料，启用功能后后台静默更新；缓存存在不代表官方会话有效。应用处于前台时，验证码或 MFA 才自动显示官方窗口；未知确认暂停并提供手动继续，系统后台不抢占界面。退出、更换资料或清除数据撤销作用域并清除对应业务缓存；关闭功能保留缓存。

The QMplus web session belongs to this app and is not shared with the device browser. Android uses a separate WebView process/profile and asks the engine to persist cookies. Native iOS 17/macOS 14 and later use an app-specific isolated persistent WebKit store; older supported Apple systems use a nonpersistent session. Tauri uses dedicated app-private WebEngine directories on Windows/Linux, a separate named WebKit store on macOS 14+, and incognito on older macOS. HarmonyOS uses the application's normal persistent ArkWeb data area exclusively for QMplus; this is not an SDK-supported named profile, and unrelated web views must not share it. The system WebEngine manages cookies and web storage locally; they are not exported into business snapshots, logs or this project's server storage. All platforms persist validated QMplus courses, activities and original fetch times in bounded app-private storage bound to the independent QMplus identity scope. Restart shows prior information before a silent background update when enabled; a cache is not evidence of a valid session. Only CAPTCHA or MFA automatically reveals an official window while the app is active. Unknown confirmations pause for an explicit manual continuation; the OS background does not take focus. Logout, credential replacement or clearing revoke the old scope and remove the business cache; disabling retains it.

Apple、Android、HarmonyOS 和 Tauri 重新核验同一已授权安全记录和相同密码后，重复保存可保留现有会话；这不会解除已有清理屏障。Tauri 和 HarmonyOS 在退出、清除或更换资料时先持久记录清理意图；清理未完成时阻止旧网页区用于连接，即使重启也不会把待清理状态当作成功。Tauri Windows／Linux 已使用的目录须真正重启进程后确认删除，HarmonyOS 须重启后先通过空白页完成清理，才可再次连接；Tauri macOS 命名区须确认引擎删除完成。新登录资料已安全保存不等于旧 Cookie 已删除。清理标记仅保存随机 profile 标识或固定状态，不包含账号、密码、Cookie 或令牌。

On Apple, Android, HarmonyOS and Tauri, saving the same authorized secure record and password again may preserve the existing session after revalidation; it never removes a pending cleanup barrier. Tauri and HarmonyOS persist cleanup intent before logout, clearing or credential replacement. Until cleanup completes, the old store is blocked from connections, including after restart. Used Tauri Windows/Linux directories require a genuine process restart and confirmed deletion; HarmonyOS requires restart and blank-page cleanup before another connection. Tauri macOS named stores require confirmed engine removal. Securely saving new credentials does not mean old cookies have been deleted. Cleanup metadata contains only opaque profile identifiers or fixed state, never accounts, passwords, cookies or tokens.

网页登录能否跨重启保留仍受系统、Cookie 有效期与官方服务策略限制，不保证永久登录或免 MFA。HarmonyOS 的 session-only Cookie 尤其不能保证在 PC、二合一设备或平板上跨重启保留。Tauri／HarmonyOS 不导出或迁移旧 incognito 会话，切换到新版持久区后需重新完成一次官方登录。更换北邮账号或学期不会自动退出独立的 QMplus 身份。清除本地数据不能删除 QMplus 或 Microsoft 服务端已保存的记录。[接入细节](docs/qmplus-integration.md)

Sign-in retention still depends on the OS, cookie lifetime and official service policy; persistent storage does not guarantee permanent sign-in or exemption from MFA. HarmonyOS session-only cookies are not guaranteed to survive restart, especially on PCs, 2-in-1 devices or tablets. Tauri/HarmonyOS do not export or migrate old incognito sessions; switching to the new persistent store requires a fresh official sign-in. Changing a BUPT account or term does not automatically sign out the independent QMplus identity. Clearing local data cannot delete records held by QMplus or Microsoft. [Integration details](docs/qmplus-integration.md)

## 系统日历、通知与小组件 / System calendar, notifications, and widgets

只有在你主动操作并授予相应系统权限后，应用才会写入系统日历或安排本地通知，包括每日课程摘要、独立的课前提醒，以及可选的新作业系统通知与认证暂停提醒（新作业系统通知开关默认关闭，仅控制系统通知，不影响应用内新作业弹窗提醒）。提前分钟、提醒次数、后台自动刷新间隔与去重记录只保存在本机，用于根据本地有效课表和已同步作业安排通知。Android 课前提醒可由用户主动授予“闹钟和提醒”特殊访问权以尽量准时；未授权时使用可能延迟的大致时间提醒，不会因此收集额外数据。应用仅管理带有 Where To Study 标记的日历事件；课程小组件只在支持该能力的平台提供。相关数据不会上传给项目维护者。

The app writes to the system calendar or schedules local notifications, including daily summaries, independent pre-class reminders, and optional new-assignment / authentication-paused system notifications (the new-assignment system notification toggle defaults to off and controls system notifications only, without affecting in-app alerts), only after your action and the applicable system permission. Lead times, reminder counts, background refresh intervals, and deduplication records remain on your device and are used with the local effective timetable and synced assignments. Android users may optionally grant Alarms & reminders special access for more timely pre-class delivery; without it, approximate reminders may be delayed. This grants no additional data collection. The app manages only calendar events marked by Where To Study, and course widgets are available only on platforms that support them. This data is not uploaded to the maintainer.

## 课表分享 / Schedule sharing

课表码只含所选普通课程的课程名、教师、地点、学期起始日期、周次和节次。选择考试、作业截止、个人活动或自定义日程时，文字清单只保留日期、时间、类型和标题，不含个人活动的地点和备注。文本与二维码为明文，发送前请核对内容。仅在你主动粘贴或导入时读取分享内容。预览确认后，好友课表独立保存在本机，可单独删除，也会随清除本地数据一起移除。分享时不附带学号、凭据、原始课程 ID、成绩、考号、座号或作业提交状态。分享内容不经过项目服务器。复制后，剪贴板和系统分享目标按其自身设置处理副本。删除本机记录无法撤回已发送的副本。

Schedule codes contain only selected classes, including names, teachers, locations, term start, weeks and periods. Selections including exams, assignment deadlines, personal events or custom events generate a plain text list of dates, times, types and titles only. Personal event locations and notes are omitted. Text and QR codes are readable by recipients. Check the contents before sending. Shared data is read only when you paste or import it. After you confirm the preview, the schedule is stored separately on this device. Delete it individually or clear local data to remove it. Account IDs, credentials, source course IDs, grades, exam and seat numbers, and submission status are excluded. The project server does not handle these transfers. The system clipboard and chosen sharing destination handle copies under their own settings. Removing a local record cannot recall a sent copy.

## 版本检查 / Update checks

Android、Apple、鸿蒙和 Windows / Linux 图形客户端默认在启动或回到前台时检查更新，每 24 小时最多自动查询一次。可在「设置 → 关于本应用」关闭自动检查或手动查询。应用通过 HTTPS 向 `https://where-to-study.cn/api/releases/latest` 请求公开的正式版信息，在本机比较版本号。请求不附带登录凭据、学号、课表或已装版本号。检查偏好、上次检查时间、已提示的版本和最新版本摘要保存在本机。应用不会自动下载安装包。

The Android, Apple, HarmonyOS and Windows/Linux graphical clients check for updates on launch or return to the foreground, at most once every 24 hours by default. You can disable automatic checks or check manually in Settings → About. The app requests public release information from `https://where-to-study.cn/api/releases/latest` over HTTPS and compares versions locally. The request does not include account credentials, student IDs, schedules or the installed version number. Preferences, the last check time, a release summary and the version already shown are stored locally. The app does not download or install updates automatically.

## 不收集的数据与第三方元数据 / Data not collected and third-party metadata

本项目运营的固定公开接口提供班车、活动、服务时间、当天空教室、空教室预测和正式版本信息，不提供用户账户、云端同步、广告、分析或行为跟踪服务，也不收集 GPS 位置、联系人、广告标识符、诊断或使用行为。北邮服务、QMplus、Microsoft、unpkg、UAPI、Timeless、GitHub Pages、Where To Study 固定公开接口和用户选择的自定义日程服务器可能依据各自政策处理 IP 地址、请求时间等普通网络元数据。你在 QMplus／Microsoft 官方网页登录页主动输入的信息由其官方服务按自身政策处理，并非提交给本项目服务器。

The project operates fixed public endpoints for shuttles, events, service hours, today's classroom availability, classroom forecasts, and release information. It provides no user accounts, cloud synchronization, advertising, analytics, or behavioral tracking and does not collect GPS location, contacts, advertising identifiers, diagnostics, or usage behavior. BUPT services, QMplus, Microsoft, unpkg, UAPI, Timeless, GitHub Pages, the fixed public Where To Study endpoints, and a user-selected custom schedule server may process ordinary network metadata such as IP address and request time under their own policies. Information you enter on official QMplus/Microsoft sign-in pages is handled by those services under their own policies, not submitted to this project's server.

## 保留与删除 / Retention and deletion

凭据和缓存保留在你的设备上，直到被替换、在设置中清除或随卸载移除。QMplus 持久网页数据由本机 WebEngine 按平台及 Cookie 规则管理；非持久会话还可能随进程结束失效。清理失败时，仅含非敏感状态的清理标记会保留，直到确认清理完成，不随普通设置清除而丢失。清除本地数据不会删除北京邮电大学、QMplus／Microsoft 或其他第三方服务持有的记录。

Credentials and caches remain on your device until replaced, cleared in Settings, or removed with the app. The local WebEngine manages persistent QMplus web data under platform and cookie rules; nonpersistent sessions may also expire when the process ends. Failed cleanup retains non-sensitive cleanup metadata until removal is confirmed; ordinary settings clearing does not discard that barrier. Clearing local data does not delete records held by BUPT, QMplus/Microsoft, or other third-party services.

## 安全与联系 / Security and contact

安全报告请遵循 [SECURITY.md](SECURITY.md)。隐私问题可在 [GitHub Issues](https://github.com/Nemoyuzx/where_to_study/issues) 中提交不含敏感信息的讨论。请勿在公开内容中提供账号、密码、令牌、个人课表或其他敏感数据。重大变更会在本仓库更新生效日期。

Follow [SECURITY.md](SECURITY.md) for security reports. Privacy questions may be opened as a non-sensitive discussion in [GitHub Issues](https://github.com/Nemoyuzx/where_to_study/issues). Never include accounts, passwords, tokens, personal schedules, or other sensitive data in public content. Material changes will be published in this repository with an updated effective date.
