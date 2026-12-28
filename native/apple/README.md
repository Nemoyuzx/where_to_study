# Apple 原生客户端

该目录包含共享 SwiftUI 源码，并通过 XcodeGen 生成原生应用与扩展 target：

- `WhereToStudyMac`：macOS 13+
- `WhereToStudyWidget`：内嵌于 macOS 应用的 WidgetKit 今日课程小组件
- `WhereToStudyiOS`：iOS 16+
- `WhereToStudyiOSWidget`：内嵌于 iOS 应用的 WidgetKit 今日课程小组件

iOS AppIcon 由 `scripts/icon-resources/mobile.png` 生成，macOS 使用 `src-tauri/icons/icon.png` 生成的透明背景 ICNS。运行 `npm run icons:sync` 可同步两套资源。macOS 菜单栏图标继续使用系统模板渲染，以便自动适配浅色和深色菜单栏。

生成工程、构建 macOS/iOS，并运行两个平台的原生单元测试：

```bash
./scripts/native-apple-generate.sh
./scripts/native-apple-build.sh
```

`WhereToStudyNative.xcodeproj` 与 `Generated/` 由 XcodeGen 确定性生成，因此不提交到仓库。
Xcode Cloud 会在克隆后自动运行可执行的
`native/apple/ci_scripts/ci_post_clone.sh`：缺少 XcodeGen 时通过构建环境自带的 Homebrew
安装，然后调用同一份 `native-apple-generate.sh` 并校验共享 Scheme。Xcode Cloud 工作流必须继续
指向 `native/apple/WhereToStudyNative.xcodeproj`；不要删除或移动该 post-clone 脚本。

账号和密码由 Apple Keychain 保存，普通偏好使用 `UserDefaults`。当前原生预览版已接入移动教务的个人课表和当天空教室查询，课表与空教室数据会分别原子写入应用支持目录并供后续启动离线读取。课程联动、原有教学楼限制、三位教室号、双门教室号和日/周/月/年视图均复用 `contracts/v1` 的脱敏夹具测试。

当天空教室按校区加载。切换校区时优先显示该校区当天的缓存，缺少数据时单独查询。手动刷新仅针对当前校区。没有教务凭据或学校查询失败时，从官网匿名获取当天两校区数据，按校区保留较新的结果。macOS 常驻时使用单次睡眠到下一个 07:00 的调度任务更新当天空教室，不做分钟级检查。教学日历支持本地缓存的法定节假日、当前时间线和日/周/月/年视图，并可在用户授权后把实际上课日期或本机已收藏日程幂等写入系统日历；收藏使用完整本地快照和独立稳定标记，重复导入会更新同一事件且不会误删课程事件。Apple 目标包含统一应用图标与 `PrivacyInfo.xcprivacy`；隐私清单声明 `UserDefaults` 的实际用途，不声明跟踪或开发者数据收集。macOS 还提供菜单栏入口、今日与明日课程、关闭主窗口后常驻及明确退出命令。设置页明确说明这是非官方客户端，并提供完全离线的内置示例模式；示例数据不会读写真实 Keychain、缓存、系统日历、系统通知或 Widget App Group。

一级导航按“空教室、教学日历、查询、设置”排列，其中“查询”提供班车、重要事件、成绩、考试安排与课程作业 DDL。班车使用固定 HTTPS API，只展示当天生效且通过严格校验的双向班次、下一班与发车地点；重要事件复用教学日历的公开 Contest DDL 和校内通知缓存，支持全文/真实分类筛选、显示已结束、DDL 升序和本地收藏。课程作业面板复用教学云客户端、个人账户中的独立教学云密码及日历作业缓存，支持课程/标题/提交状态搜索、截止日排序和显示已截止作业；手动刷新失败时保留上次结果与原更新时间。考试面板直接读取个人课表同步的考试快照，刷新沿用课表与考试的同步入口。学术会议与期刊专题可通过独立会议开关进入教学日历；查询页首次出现并行预热数据，顶部滑块只切换本地视图。

移动教务的课表、空教室、成绩/考试请求共享进程内登录令牌；教学云独立复用已认证会话。缓存合并并发登录，优先使用返回的 `expires_in` 或 JWT `exp` 并预留 30 秒裕量；没有有效期的 opaque 令牌最多复用 20 分钟。只有明确的 HTTP 401、令牌失效或登录过期业务响应会使对应会话失效并重新登录一次，网络超时、解析失败和普通权限拒绝不会触发重复登录。账号或密码变更、示例模式切换和清除数据会失效化会话及旧请求。令牌、会话 Cookie 和凭据指纹只保存在内存，不写入偏好或磁盘、不记录到日志；应用进程结束后会重新登录，长期密码仍只由现有 Keychain 保存。

移动教务有一项经无凭据只读请求核实的例外：`https://jwglweixin.bupt.edu.cn/bjyddx/currentTerm` 收到故意无效的 token 时返回 HTTP 500，正文为 `{"code":"401","message":"非法访问：/currentTerm"}`。因此，仅可信 SJD 主机上的已认证数据请求允许 HTTP 500 与明确数字／字符串 `code:401` 组合触发上述一次重登；登录请求不使用此例外。普通 HTTP 500、503、423、403 或仅有过期文案不触发它。教学云保持原规则：除 HTTP 401 外，只解析 HTTP 2xx 的业务过期字段，不采用 SJD 的 500 包装契约。

iOS 与 macOS 安装包都内嵌真正的 WidgetKit extension，可在系统小组件图库中添加“今日课程”。小组件支持小号、中号和大号样式，同时展示 ISO 公历周与教学周，以及日期、星期、当前或下一节状态、时间、节次、教室与教师，大号最多显示 6 门课程。今日课程优先，实际布局仍有足够高度时追加明确的“明日课程”分组；两日合计遵守用户课程数量与尺寸上限，明日课程不显示今日的进行中或下一节徽标。设置页直接复用小组件视图提供三种尺寸的两日虚构示例预览，并可实时查看课程数量、地点与教师开关效果。主应用在读取、刷新或清除个人课表时写入原子化的小组件快照并刷新 timeline，课程开始、结束与北京时间午夜也会切换状态；明日数据完全来自已有快照，不增加网络请求。主应用与扩展使用一致的 App Group entitlement。当天没有课程或尚未获取课表时，小组件统一显示“今日无课”；仅在缓存确有明日课程且空间足够时追加明日分组。正式 App Store 构建只使用已签名的 App Group 容器，本地 ad-hoc 预览包另保留应用支持目录兼容副本。

小组件设置只应用到本机的 Widget，不会跨设备同步。课程内容标记为 `privacySensitive`，由系统根据用户的锁定设备隐私设置决定是否遮盖。两个主应用的隐私清单分别声明应用自身偏好 `CA92.1` 和同 App Group 偏好 `1C8F.1`；两个 Widget 扩展各自包含声明 `1C8F.1` 的 `PrivacyInfo.xcprivacy`。`native/apple/scripts/validate-privacy-bundles.sh` 检查构建后 `.app` 与 `.appex` 的实际资源位置和用途，原生构建与 App Store 归档、导出、上传流程均执行该门禁。

用户可开启每日课程摘要，并通过设置页的北京时间时分选择器自定义提醒时间，默认仍为 07:30。`dailyCourseNotificationMinutes` 保存当天 0–1439 分钟；存量或非法偏好回退到默认值，清除本地数据后恢复默认。另有独立、默认关闭的课前提醒，默认提前 10 分钟，可自定义 1–5 次、每次 1–1440 分钟。两类提醒共用既有最多 63 条未来通知预算，按实际触发时间排序；多次课前提醒会缩短可预排的天数。应用启动、课表刷新或重新进入前台时续排并核对系统权限；提醒仅用本地有效课表，已知时间的考试参与、未知时间不虚构。关闭某一类不永久停止另一类；账号切换或清除数据会取消本应用持有的两类通知，不移除无关通知。临时失败保留用户设置并有界重试，明确权限拒绝时不调度。UI 测试模式使用显式 no-op 调度器，不访问系统通知中心。详见[课前提醒说明](../../docs/pre-class-reminders.md)。

iOS 模拟器构建会使用 Xcode 的本地临时签名，以便 Keychain 在调试安装中正常工作。`native-apple-build.sh` 会在 macOS 与 iPhone 模拟器上运行原生单元测试及主导航、日历模式、示例模式 UI 测试，并在退出时关闭测试模拟器。账号保存、应用重启后恢复和清除凭据已使用虚构账号做过人工运行验证。无签名真机 archive 可以在没有开发者账号的环境中构建；TestFlight、iOS App Store 与 Mac App Store 使用 `native-apple-app-store.sh` 和有效的 Apple Developer 团队签名。

生成并校验无签名 iOS 真机 archive：

```bash
./scripts/native-ios-package.sh vX.Y.Z
```

脚本会生成仅含 arm64 真机应用的 `xcarchive.zip` 和 SHA-256 文件，并检查应用图标资源、隐私清单、根 GPL 许可证与第三方许可文件。该 archive 供 CI 验证和后续签名使用，不能直接安装到 iPhone。

生成并校验 macOS Universal 预览包：

```bash
./scripts/native-macos-package.sh vX.Y.Z
```

脚本会构建 arm64 与 x86_64 双架构应用、检查二进制架构、根 GPL 许可证与第三方许可文件、进行临时代码签名和签名校验，并把 ZIP、带 Applications 快捷方式的压缩 DMG 及相邻 SHA-256 文件写入 `release-artifacts/`；DMG 还会经过 `hdiutil verify`。脚本不会运行单元测试或启动应用做运行时测试；发布前应另外运行 `native-apple-build.sh` 并完成所需的人工运行检查。该包未使用 Developer ID 签名，也未公证。

## App Store Connect

iOS 与 macOS 主应用共用 `com.nemoyu.wheretostudy.native.macos`，以便在 App Store Connect 中作为一个通用购买记录发布。两个平台的 WidgetKit 扩展共用独立扩展标识符 `com.nemoyu.wheretostudy.native.macos.widget`，但分别使用对应平台的描述文件。

先运行静态预检，再使用开发团队生成、导出或直接上传 iOS/macOS 正式归档：

```bash
./scripts/native-apple-app-store.sh preflight all
APPLE_DEVELOPMENT_TEAM=XXXXXXXXXX \
  ./scripts/native-apple-app-store.sh upload all
```

本地正式构建会校验非 ad-hoc 签名、版本/构建号、macOS App Sandbox、网络/日历 entitlement、双平台主应用与 Widget App Group、隐私清单及三份许可证文件。iOS Automatic 的中间 archive 使用 Development 签名；脚本会在上传前先生成同配置的本地 App Store export，确认主应用与 Widget 均已改为 Apple Distribution 签名且不含 `get-task-allow`。当前本机已验证路径是：iOS 设置 `APPLE_IOS_SIGNING_STYLE=Automatic` 使用 Xcode 管理的描述文件；iOS 成功后再以默认 Manual 模式上传 macOS，由脚本使用命名 App Store profile 并按团队查找 Installer Distribution 身份。不要手工重复执行 `archive → export → upload`；`upload` 已包含重新归档、iOS 本地导出验证和上传。iOS 与 macOS `0.2.8 (77)` 已分别收到 `Upload succeeded`；按约定未继续检查 App Store Connect processing。GitHub Release 同步提供未公证的原生 macOS `0.2.8 (77)` Universal DMG 预览包，不提供 iOS 制品。自 2026-09-08 macOS 审核修复起，新构建的应用文件名、菜单名称与可执行文件名统一为 `Where To Study`（安装包为 `Where To Study.app`）；内部 target/module 仍为 `WhereToStudyMac`，Bundle ID 不变。历史 `WhereToStudyMac.app` 预览副本不会因改名自动移除，安装时应避免保留同 Bundle ID 的旧预览副本。完整命令、常见签名误区、账户侧配置、元数据和审核确认见 [`AppStore/submission-checklist.md`](./AppStore/submission-checklist.md)。
