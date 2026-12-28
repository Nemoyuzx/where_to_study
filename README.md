# Where To Study

北京邮电大学的空教室、个人课表和教学日历工具。项目由独立开发者维护，开源、非营利，不代表学校。

[在线使用](https://where-to-study.cn/) · [下载正式版](https://github.com/Nemoyuzx/where_to_study/releases/latest) · [使用帮助](./SUPPORT.md) · [反馈问题](https://github.com/Nemoyuzx/where_to_study/issues) · [隐私说明](./PRIVACY.md)

**[0.4.4 正式版](./docs/release-v0.4.4.md)** 支持在教学日历里[添加个人活动](#个人活动)。连堂课可以查看每节的下课时间和课间时长，图形客户端支持[自动检查更新](#检查更新)。安卓折叠屏展开后，侧栏和月历详情会根据内屏宽度调整。

[0.4.3 更新说明](./docs/release-v0.4.3.md) · [0.4.2 更新说明](./docs/release-v0.4.2.md) · [免登录空教室与服务时间](#服务时间) · [课表分享与日程多选](#课表分享)

[首次使用](#第一次使用) · [主要功能](#主要功能) · [课表分享](#课表分享) · [课程提醒](#课程提醒与桌面小组件) · [数据安全](#数据来源与数据安全) · [终端与 MCP](#终端与-mcp) · [交流群](#反馈与交流群) · [开发与运行](#开发与运行)

## 下载与安装

[v0.4.4 正式版](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.4) 提供下表中的预编译安装包。Arch Linux 用户还可以从源码构建。

| 设备 | 下载或测试渠道 | 安装方式 |
| --- | --- | --- |
| Windows x64 | [安装程序](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-windows-x64-setup.exe) | 适用于 Intel 和 AMD 64 位电脑。双击运行安装程序。 |
| macOS 13+ | [Universal DMG](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-native-macos-universal.dmg) | 打开 DMG，将应用拖入「应用程序」。兼容 Apple 芯片与 Intel。 |
| Android | [Universal APK](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-native-android-universal.apk) | 在设备上打开 APK，按系统提示安装。也可在 vivo 或华为应用商店搜索应用名。 |
| Ubuntu/Debian Linux | [x86_64 DEB](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-linux-x86_64.deb) · [aarch64 DEB](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-linux-aarch64.deb) | 按处理器架构选择，用系统软件安装器打开。 |
| Arch Linux | [x86_64 安装包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-0.4.4-1-x86_64.pkg.tar.zst) · [社区 PKGBUILD](https://github.com/86zZh/where-to-study-arch) | [用 `pacman` 安装或从源码构建](#arch-linux)。 |
| Linux 通用 | [x86_64 AppImage](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-linux-x86_64.AppImage) · [aarch64 AppImage](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/Where-To-Study-v0.4.4-linux-aarch64.AppImage) | 允许文件「作为程序执行」后打开。 |
| iPhone/iPad（iOS/iPadOS 16+） | [TestFlight 公测邀请](https://testflight.apple.com/join/yuzpAtDJ) | 先安装 TestFlight。可安装版本以 Apple 页面为准。 |
| HarmonyOS NEXT | 华为应用市场 | 搜索 Where To Study，安装适用于鸿蒙的版本。 |
| Linux 终端 | [CLI 命令行](./wts-cli/README.md) · [TUI 交互界面](./wts-tui/README.md) | 下载对应架构的压缩包，解压后在终端使用。 |

- **选择架构**　普通 Intel 或 AMD 64 位电脑选 `x86_64`，ARM 64 位设备选 `aarch64`。Linux 可用 `uname -m` 查看。Release 里的 `Source code` 是源码，安装应用请选上表中的文件。
- **安装提示**　GitHub 的 Windows 安装包没有 Authenticode 签名，macOS DMG 未经 Apple 公证。遇到系统安全提示，请先核对下载来源并阅读[下载文件验证说明](./docs/code-signing.md)。
- **版本和渠道**　商店、TestFlight 和 GitHub 各自更新。GitHub 不提供 iOS 或鸿蒙安装包，商店可安装版本以对应页面为准。如果 TestFlight 邀请无法使用，可通过[开发者邮箱](mailto:2099905168@qq.com)咨询内测名额。历史版本见 [v0.4.0](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.0)、[v0.3.2](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.3.2)、[v0.3.1](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.3.1) 和[全部发布记录](https://github.com/Nemoyuzx/where_to_study/releases)。

### Arch Linux

**安装正式版（x86_64）**　[下载安装包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-0.4.4-1-x86_64.pkg.tar.zst)后，在下载目录执行

```sh
sudo pacman -U ./where-to-study-0.4.4-1-x86_64.pkg.tar.zst
```

**从源码构建**　[86zZh 维护的社区 PKGBUILD](https://github.com/86zZh/where-to-study-arch) 会从本项目的 `main` 分支构建 `where-to-study-git`。它与正式版 `where-to-study` 使用同一个启动命令，请任选一种安装方式。

如未安装 Git 和基础构建工具，先运行以下命令。

```sh
sudo pacman -S --needed base-devel git
```

克隆打包仓库，查看 [PKGBUILD](https://github.com/86zZh/where-to-study-arch/blob/main/PKGBUILD) 中的构建和安装步骤。

```sh
git clone https://github.com/86zZh/where-to-study-arch.git && cd where-to-study-arch
cat PKGBUILD
```

确认脚本内容后，在该目录以普通用户执行以下命令。构建时会联网下载依赖。

```sh
makepkg -si
```

安装完成后，从应用菜单打开 **Where To Study**，或在终端运行 `where-to-study`。

## 第一次使用

**没有教务账号**也可以直接查当天的空教室、校区班车、重要事件和服务时间。要体验个人课表，可在「设置 → 关于本应用」选择「浏览内置示例数据」。示例是虚构的，使用自己的账号前请切回真实数据。

1. **获取个人课表。** 在「设置」的个人账户区域填写学号和移动教务密码，保存后点「获取/刷新个人课表」。移动教务密码可能和统一身份认证密码不同。
2. **核对学期。** 自动检测会根据教务返回的学期、周次和日期反推第一周周一。教务缺少这些信息时，应用才按春秋季校历规律暂估。若课表整体错开一周，请先核对第一周周一。关闭自动检测后，需要同时填写学期号和开学日期。
3. **同步作业。** 打开「课程」查看教学云课程和作业。教学云通常使用统一身份认证密码。若与教务密码不同，请在设置中单独填写「教学云平台密码」，未设置时会沿用教务密码。

## 主要功能

### 空教室与个人课表

选择西土城或沙河，再选教学楼和节次。例如，想找能连续自习两节课的教室，可以同时选第 3、4 节。打开「排除已过节次」可跳过今天已经结束的节次。已获取个人课表时，可按自己的空闲节次筛选。

| 日期 | 数据从哪里来 | 怎么看结果 |
| --- | --- | --- |
| 今天 | 有教务凭据时优先查移动教务。访客或教务请求失败时，匿名读取[官网公开数据](https://where-to-study.cn/api/classrooms)。 | 标为「真实数据」。采集时间可能早于你点刷新的时间。 |
| 未来七天内的教学日 | 用星期选项条选择日期，根据已有记录推测。今天和目标日须属于同一已核对的教学时段，且均非法定假日。 | 标为「推测」。没有可靠记录的节次按未知处理。 |

Android、Apple、鸿蒙、Tauri 和 TUI 在前台只向移动教务查询选中的校区，切回已加载的校区时复用当天结果。CLI 用 `--campus` 指定校区，默认查西土城。后台全校刷新可以补齐两校区。访客或教务查询失败时仍一次获取官网完整的两校区数据，按校区保留较新的采集时间。

个人课表只在本机参与筛选。向官网查询空教室时不会附带学号、密码、登录令牌或个人课表。

临时停课可以在课程详情里选择「仅删除本次」，整学期不再参加则可选「删除本学期整门课程」。记录按账号和学期保存在本机，刷新后仍有效，可在设置中逐条恢复。修改会影响空闲节次、课程提醒和小组件，不会向教务系统退课，也不会改动已经独立导出的日历事件。[课程管理说明](./docs/course-management-v0.2.9.md)

### 教学日历、成绩与考试

- **日、周、月、年视图**可查看课程、考试和截止事项。公历周和教学周分别显示。日、周视图保留全天事项，在时间轴上标出作业截止时间。明确未交的作业带红点。
- **连堂课**在日、周视图中标出中途的下课时间。点开课程详情可查看每节的下课时间，包括最后一节。例如第 1 至 4 节连上，分别在 08:45、09:35、10:35 和 11:25 下课。窄列中放不下的时刻可在详情里查看。
- **月视图**点选日期后，可查看当天课程、作业、活动和黄历。Apple、Android 和鸿蒙客户端支持把课表写入设备日历，需主动操作并授予日历权限。
- **成绩**在「课程 → 成绩」中按学期查询，可切换最好、首次和全部记录。「全部学期」决定查哪些学期，「全部记录」决定保留哪些成绩。绩点以教务返回的结果为准。
- **考试**按学校公布的日期和时间显示。时间待定时保留原始说明，不推算具体节次，也不会安排具体时间的课前提醒。[成绩与考试说明](./docs/academic-query-contract.md)

### 教学云课程与作业

打开「课程」，点课程名展开作业及截止时间，点右侧的信息按钮查看课程详情。教师、提交状态和待交数量只在有可靠信息时显示。切换到「作业」可集中查看各门课的截止时间。要核对作业要求或提交文件，请前往[北邮云课堂作业页](https://ucloud.bupt.edu.cn/uclass/course.html#/student/studentAssignmentListPage?ind=3)。

应用会先显示已缓存的课程和上次获取时间。刷新时发现之前没有出现过的作业，会在应用内提示。如果刷新失败，请先看上次获取时间，避免把缓存当作最新结果。支持后台同步的平台还可以单独开启新作业系统通知。关闭系统通知不会关闭应用内提示。

### QMplus 课程与测验

国际学院同学可以在「设置 → QMplus」启用并连接。QMplus 账号独立于北邮教务和教学云，请在[学校官方页面](https://qmplus.qmul.ac.uk/my/)完成 SSO 与多因素验证。

- **自动填写**首次默认选中。只有填写独立登录资料并主动保存后，才按所选设置启用。应用优先复用有效会话，验证码和 MFA 由本人完成。官方会话可能过期。
- **课程范围**包括名称去除首尾空白后以大写 `EBU` 或 `BBC` 开头的课程。可用「其他学期」选项查看往期课程。本学期已发布的作业和测验会列出截止时间，学期未确认或时间未公布的内容会保留对应提示。
- **暂停与删除**　关闭「启用 QMplus」会暂停连接和同步，保留本机登录资料、会话和缓存。要移除已保存的凭据，请使用对应的删除操作。

应用只读取课程和已发布的活动，不代交作业或开始测验。各平台的会话保存和清理方式见 [QMplus 接入说明](./docs/qmplus-integration.md)。

## 课表分享

在「教学日历」打开「课表分享」。Android 和鸿蒙手机的入口在「更多」菜单中。

1. **选课。** 可以分享整学期的普通课程，也可以只勾选几门课。分享前先核对预览。
2. **发送。** 复制以 `WTS1:` 开头的整段文本，或在支持系统分享的设备上使用分享面板选择接收设备或应用。分享整学期时，应用会在本机压缩重复的课程名、教师、地点和周次信息，自动选择较短的二维码格式，保留每次排课及周次。接收方使用旧版、设备不支持大码或压缩后仍放不下时，请改用完整分享文本。附近设备的可用性由系统决定。
3. **接收。** 主动粘贴文本或导入二维码，预览后给好友课表起一个名字。鸿蒙可调用系统扫码，Apple、Android 和桌面端可选取二维码图片。应用启动时不会自动读取剪贴板。
4. **叠加显示。** 在「好友」中可单独查看。打开显示开关后，好友课程按实际日期叠加到教学日历里。隐藏或删除好友课表不会改变自己的排课、空闲节次和提醒。

也可以在教学日历里**长按一节课**进入多选，切换日期或日、周、月、年视图继续勾选。月历和年历可以先打开某一天的详情。在桌面端还可以用右键，或聚焦后按 `Shift+空格`。点「分享所选」核对内容。

- 只选本人课程时，课表码保留选中的具体周次。同一门课只勾选两次，对方导入后也只会看到这两次。
- 加入考试、作业截止、个人活动或自定义日程后，分享的是按时间排序的文字清单，只列日期、时间、类型和标题。这类清单不能当作课表码导入。好友课程和公共活动不参与多选。

课表文本和二维码都未加密，包含学期起始日、课程名、教师、教室、星期、周次和节次。请只发给可信的人。对方拿到的是一份快照，调课后需重新分享。只收到部分课程时，空白时段不一定代表对方有空。终端用法见 [CLI 分享命令](./wts-cli/README.md#wts1-离线课表分享)和 [TUI 分享面板](./wts-tui/README.md#wts1-离线课表分享)。

## 校园查询与日程

### 班车和重要事件

在「查询 → 班车」查看两校区间的下一班车，或打开完整时刻表，按方向、执行时段和星期核对班次。遇到节假日和临时调度，请优先查看后勤部通知。

「重要事件」收录学科竞赛、学术会议、期刊专题、夏令营、预推免、黑客松和校内竞赛通知。可按关键词、类型和来源筛选，也可在设置中单独关闭不关心的类别。收藏的日程会保留本地快照，原来源关闭、暂时不可用或删除条目后仍可查看，直到取消收藏或清除本地数据。

### 服务时间

在 Apple、Android 和鸿蒙原生应用中，绿色分段表示分餐供应，蓝色长条表示连续开放，斜纹表示自助时段。竖线标出查询时刻。时间轴下方始终列出具体开放时间，灰色参考时段请结合「待确认」或「仅工作日」等提示查看。

在「查询 → 服务时间」选择校区和类别，搜索食堂、店铺或场馆。可以查看今天到未来第六天的常规时段，也可以只看当前开放的地点。开放状态按北京时间和[已公布的服务时间](https://where-to-study.cn/dining)估算，临时闭店、寒暑假和节日安排请以学校通知或现场为准。

### 个人活动

从 0.4.4 起，在「教学日历」选中日期，点「添加活动」或加号，填写活动名称。可以选「全天」，也可以填写同一天的开始和结束时间（北京时间），地点和备注可留空。保存后在日、周、月视图查看，点活动即可修改或删除。

个人活动无需登录，只保存在本机。刷新课表、换学期或关闭自定义日程订阅都会保留活动。与课程一起多选时，文字清单不含活动地点和备注。使用共享设备时，请在交接前删除自己的活动。

### 自定义日程

想把社团报名、比赛或项目截止日也放进教学日历，可以按[自定义日程接口说明](./docs/custom-schedule-api.md)准备公开的 HTTPS JSON 地址，在设置中启用并填写。可从[完整示例](./contracts/v1/fixtures/custom-deadline-feed.json)开始，字段和类型见 [JSON Schema](./contracts/v1/custom-deadline-feed.schema.json)。

订阅只补充日程，不会覆盖个人课表或云课堂作业。地址不能包含账号密码或片段，客户端拒绝重定向并限制响应大小。请勿在公开日程中放入个人信息。

## 课程提醒与桌面小组件

「设置 → 课程提醒」里的两个开关默认都关闭，可以单独启用。应用按**北京时间**安排提醒。

| 提醒 | 默认设置 | 如何使用 |
| --- | --- | --- |
| 每日课程摘要 | 07:30 | 可修改小时和分钟。有课的日子才发送。 |
| 课前提醒 | 提前 10 分钟 | 可设 1–5 次，每次提前 1–1440 分钟。例如填 15 和 5，会在课前 15 分钟和 5 分钟各提醒一次。 |

连续多节课只按开始时间提醒一次。时间明确的考试也可参与提醒。刷新课表、删除或恢复课程、切换账号后，应用会重新安排提醒，已过期的提醒不会补发。

| 平台 | 通知和桌面显示 |
| --- | --- |
| iPhone、iPad、Mac | 支持系统通知和 WidgetKit 小组件。待排通知名额有限，回到应用时会补排后续提醒。 |
| Android | 支持桌面小组件。可授予「闹钟和提醒」权限以提高课前提醒的准时性，未授权时可能延迟。 |
| HarmonyOS NEXT | 支持服务卡片。系统限制待排提醒数量，长期不打开应用时可能无法覆盖整个学期。 |
| Windows、Linux | 需要应用运行或驻留托盘才能发送通知。退出、关机或休眠时无法保证送达，不提供课程小组件。 |

小组件和服务卡片优先显示正在上课、课间休息或即将开始的课程，有空间时再补充明日课程。一门 08:00–09:35 的连堂课仍算一门。第一节显示「08:45 下课」，课间显示「08:50 继续」，第二节显示「09:35 下课」。考试和非标准时段沿用原起止时间。

小组件读取本地课表缓存，刷新时无需登录教务，也不会额外发送下课通知。系统省电或限制后台刷新时，状态切换可能延迟。详见[课前提醒和平台限制](./docs/pre-class-reminders.md)、[每日摘要与明日课程](./docs/reminder-time-and-tomorrow-widget.md)。

## 外观与语言

图形客户端提供简体中文、繁體中文、English、日本語、Español、Português、العربية、Русский、Türkçe、ไทย、Bahasa Melayu、Tiếng Việt 和 Bahasa Indonesia。切换语言只改变界面文字，课程名、天气、黄历和活动原文按数据源显示。

在「设置」选择默认青绿、海洋蓝、鸢尾紫、暖琥珀、玫瑰、鼠尾草、陶土、梅子、石墨或夜蓝。也可以分别设置主色、强调色和选中日期色，输入六位十六进制 RGB 值，例如 `#166B5D`。浅色和深色外观独立于配色选择。[主题说明](./docs/color-themes.md) · [跨平台配色表](./contracts/v1/color-themes.json)

### 检查更新

Android、iPhone、iPad、Mac、鸿蒙和 Windows / Linux 图形客户端支持在「设置 → 关于本应用」手动检查更新或关闭自动检查。打开应用或回到前台时，默认每 24 小时最多自动检查一次。查询失败不会弹窗，手动检查可以随时重试。

发现更高版本时，应用会显示一次提示。「关于本应用」中可以查看对应平台的更新说明和详情。检查只读取官网公开的正式版本信息，在本机比较版本号，不自动下载或安装。应用商店审核进度可能与 GitHub 不同，商店内可以安装的版本以商店页面为准。

## 数据来源与数据安全

### 账号、会话与本地缓存

| 账户 | 连接的服务 | 用途 |
| --- | --- | --- |
| 北邮移动教务 | [移动教务](https://jwglweixin.bupt.edu.cn/) | 个人课表、当天教室、成绩、考试和学期信息 |
| 教学云平台 | [统一身份认证](https://auth.bupt.edu.cn/)和[北邮云课堂](https://ucloud.bupt.edu.cn/uclass/) | 当前课程、任课教师、作业及提交状态 |
| QMplus | [QMplus](https://qmplus.qmul.ac.uk/my/) 和学校官方登录页面 | 国际学院课程、已发布的作业及测验 |

图形客户端将密码和普通设置分开保存。Windows 使用凭据管理器，macOS 和 iOS 使用 Keychain，Linux 桌面端使用 Secret Service，Android 由 Android Keystore 保护，鸿蒙使用系统安全存储。**CLI 和 TUI 各自使用权限受限的本地明文文件**，不会自动读取图形客户端的凭据。

移动教务和教学云的登录状态分开管理。查询教学云作业时，应用通过学校统一认证获取票据，再换取访问令牌。教学云认证票据与令牌仅在内存中使用，密码不会发送到本项目服务器或第三方代理。成绩仅在当前进程内短期保留。

课程和作业缓存按本地账号隔离，不包含登录密码、令牌或 Cookie。切换账号或清除本地数据后，不能继续使用上一账号的缓存。QMplus 使用应用内的独立官方网页会话，不读取系统浏览器的 Cookie。会话是否能跨重启保留，取决于系统和学校的登录策略。详见[安全说明](./docs/security.md)与[隐私政策](./PRIVACY.md)。

### 校园和活动数据

| 内容 | 来源与更新方式 |
| --- | --- |
| 校区班车 | [班车时刻表接口](https://where-to-study.cn/api/shuttle-bus)根据北邮后勤部通知整理。按执行日期和星期匹配班次。新通知尚未解析完成时，请核对官方原文和页面上的提示。 |
| 食堂与校园服务 | [服务时间表](https://where-to-study.cn/dining)和[公开接口](https://where-to-study.cn/api/dining-hours)提供常规开放时段。显示的营业状态未包含所有临时调整。 |
| 公开活动 | [Contest DDL](https://nemoyuzx.github.io/contest-ddl/) 提供竞赛、会议等截止日程。客户端比较[主数据](https://nemoyuzx.github.io/contest-ddl/data/competitions.json)与[站点镜像](https://where-to-study.cn/contest-ddl/data/competitions.json)的生成时间，优先使用更新的一份，两者均不可用时再查[备用接口](https://where-to-study.cn/api/contest-events)。 |
| 校内竞赛 | [校内通知接口](https://where-to-study.cn/api/contest-notices)从校内公开通知整理截止节点。打开条目可回到学校原文核对报名条件和时间。 |
| 天气 | [UAPI 天气](https://uapis.cn/docs/api-reference/get-misc-weather)按校区所在行政区查询。西土城对应海淀区，沙河对应昌平区，无需获取设备定位。展开天气卡片可查看今明两天详情。 |
| 农历与黄历 | [UAPI 农历](https://uapis.cn/docs/api-reference/get-misc-lunartime)提供基础信息，[Timeless](https://api.timelessq.com/docs/api-15277838)补充宜忌。只发送所选日期或对应时间戳与时区。宜忌不可用时保留基础农历。天气和黄历均可在设置中关闭。 |

**节假日与调休**来自 [holiday-calendar 中国年度数据](https://github.com/cg-zhou/holiday-calendar/tree/main/data/CN)。2027 年及以前使用 [1.5.0](https://unpkg.com/holiday-calendar@1.5.0/data/CN/2027.json)，2028 年起按年份获取上游最新版。图形客户端和 TUI 在使用期间按北京时间检查当年和下一年，CLI 在查询时更新。上游收录新年度后，无需升级应用即可获取。

安卓在已有日历读取权限时，优先采用系统中国节假日日历里明确的放假、补班标记。普通节日、同日标记冲突或缺失的日期由年度数据补充。没有授权或撤销授权时，直接使用年度数据，不为此弹窗申请权限。

年度数据断网时优先使用同年的已验证缓存。应用也内置了国务院办公厅公布的 [2026 年](https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html)和 [2027 年](https://www.forestry.gov.cn/lyj/1/szxx/20261105/695102.html)安排。「休」表示放假，「班」表示补班。新年度尚未收录且没有可用数据时，请以学校通知为准。

上述公开查询不附带教务凭据或个人课表。活动可能延期，班车和食堂也可能临时调整，出发或报名前请核对学校和主办方的最新通知。

## 终端与 MCP

| 客户端 | 适合的用法 | 从哪里开始 |
| --- | --- | --- |
| [CLI](./wts-cli/README.md) | 在终端查某一天的课、考试和空教室，用 JSON 输出接入脚本。 | `where-to-study-cli --help` |
| [TUI](./wts-tui/README.md) | 在交互界面切换课表、月历和查询页，按键筛选教室、管理课程或收藏活动。 | `where-to-study-tui`，按 `Tab` 切页，`q` 退出 |
| [MCP](https://github.com/Nemoyuzx/WTS-bupt-unOfficial-mcp) | 让支持 MCP 的客户端按自然语言只读查询校园信息、教务数据或比较课表。 | 在独立项目按说明配置。可以先用 `get_campuses` 测试连接。 |

CLI 与 TUI 均支持服务时间、未来教学日空教室推测和自定义日程。0.4.4 起，CLI 的 `schedule` 和 `week` 文本输出会列出连堂课各节的下课时间，TUI 可在周课表选中课程后按 `Enter` 查看。TUI 在「查询 → 作业」首次按 `r` 后启动本次会话的定时同步，按 `a` 可关闭。凭据变更后需重新主动查询。在课表或月历按 `s` 可打开分享面板，在概览、课表或月历按 `x` 可多选日程。CLI 与 TUI 共用本机的好友课表。0.4.4 起，两者还共用[个人活动](./wts-cli/README.md#个人活动)，可用 [TUI 月历](./wts-tui/README.md#个人活动)管理。

**用 CLI 读取 QMplus** 时，在 Tauri 客户端「课程」页选择「导出 QMplus 快照」。将导出的 JSON 存在个人目录，按 [CLI 说明](./wts-cli/README.md#qmplus-离线快照)设置 `WTS_QMPLUS_SNAPSHOT`。快照含课程和作业明文，更新内容需要重新导出。MCP 也可以通过显式配置的 CLI 读取该文件。

<details>
<summary>下载 Linux 终端工具，或从源码构建</summary>

按 `uname -m` 的结果下载对应文件。图形版与终端版可以单独使用。

| 架构 | 命令行 CLI | 交互界面 TUI |
| --- | --- | --- |
| x86_64 | [CLI 压缩包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-cli-linux-x86_64.tar.gz) | [TUI 压缩包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-tui-linux-x86_64.tar.gz) |
| aarch64 | [CLI 压缩包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-cli-linux-aarch64.tar.gz) | [TUI 压缩包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-tui-linux-aarch64.tar.gz) |

解压后将对应的可执行文件放到 `~/.local/bin`，并确认该目录已加入 `PATH`。如需从当前源码运行，在仓库根目录执行

```sh
cargo run --locked --manifest-path wts-cli/Cargo.toml -- --help
cargo run --locked --manifest-path wts-tui/Cargo.toml
```

两个终端客户端复用 [Rust 核心库](./where-to-study-core/)，无需启动桌面图形界面。安装、升级、凭据路径和完整快捷键见 [CLI 使用指南](./wts-cli/README.md)和 [TUI 使用指南](./wts-tui/README.md)。

</details>

## 反馈与交流群

遇到使用问题，可以查看[帮助与支持](./SUPPORT.md)、提交 [GitHub Issue](https://github.com/Nemoyuzx/where_to_study/issues) 或加入 QQ 交流群。请写明应用版本、操作系统、复现步骤和预期结果。截图请遮住姓名、学号和个人课表，不要发送密码、验证码或令牌。安全问题请按[安全报告流程](./SECURITY.md)私下反馈。

**QQ 交流群 873443704**

<img src="./docs/assets/feedback-qq-group.jpg" alt="Where To Study QQ 交流群二维码，群号 873443704" width="230">

北邮校内的非官方学生组织也可以[联系作者](./SUPPORT.md)交流网站友链。喜欢这个项目，欢迎点 Star。想支持网站运行和 Apple 开发者账户费用，也可通过[爱发电](https://ifdian.net/a/Nemoyuzx)赞助。

## 开发与运行

仓库包含多个独立客户端。Windows 和 Linux 图形端使用 Tauri 2、React 和 Rust。Apple 原生端使用 SwiftUI，Android 使用 Kotlin 和 Android Views，HarmonyOS NEXT 使用 ArkTS 和 ArkUI。各端共用[数据契约](./contracts/v1/README.md)，原生工程各自构建。贡献前请阅读[贡献指南](./CONTRIBUTING.md)和[平台路线图](./docs/platform-roadmap.md)。

### 在本机启动桌面端

安装 Node.js 22.12 或更高版本、Rust 工具链以及所在平台的 Tauri 构建依赖。在仓库根目录执行

```sh
npm ci
npm test
npm run tauri:dev
```

只改前端时可以用 `npm run dev` 启动 Vite。需要验证系统凭据、原生通知和桌面命令时，请使用 Tauri 客户端。桌面教务请求支持从进程环境中的 `BUPT_USERNAME` 和 `BUPT_PASSWORD` 读取缺失的凭据。日常使用建议在应用设置里保存，避免把密码写进脚本、终端历史或仓库。

<details>
<summary>Windows、Linux 与 macOS 桌面构建</summary>

通用桌面构建使用 `npm run tauri:build`。如需按平台打包，请在对应系统中运行。

**Windows x64** 需要 Rust MSVC 工具链、Microsoft C++ Build Tools 和 WebView2。用下列命令生成 NSIS 安装程序，默认输出到 `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/`。

```sh
npm run tauri:build:windows
```

**Linux** 需要 GTK、WebKitGTK 和托盘支持等系统依赖。完整的软件包列表可参考 [Linux 工作流](./.github/workflows/build-linux.yml)。在对应的 x86_64 或 aarch64 构建环境执行

```sh
npm run tauri:build:linux
./scripts/linux-package.sh
```

打包脚本读取项目版本，检查架构、运行时依赖、数据源和许可文件，在 `release-artifacts/` 下输出 DEB、AppImage 和 SHA-256 校验文件。Linux 工作流在 Ubuntu 22.04 构建，并在 Ubuntu 24.04 验证 DEB 安装。

**Arch Linux x86_64**　在已安装 Git、Docker、`jq` 和 `sha256sum` 的 Linux 主机上执行 `./scripts/archlinux-package.sh`。脚本从当前 Git 提交构建，在另一个干净的 Arch 容器里测试安装，输出 `.pkg.tar.zst` 与 SHA-256 校验文件。发布前请核对[构建来源与发布流程](./packaging/archlinux/README.md)。

**macOS** 正式版使用原生 SwiftUI Universal 构建，见下方 Apple 说明。仓库另保留 [Tauri Apple Silicon 兼容构建](./.github/workflows/build-macos.yml)。

</details>

<details>
<summary>原生 Apple、Android 和 HarmonyOS NEXT 构建</summary>

下表中的命令从仓库根目录运行。各平台只需选择对应的一行。

| 平台 | 开发环境 | 构建与验证 |
| --- | --- | --- |
| [Apple](./native/apple/README.md) | macOS、Xcode、XcodeGen、可用的 iPhone 模拟器 | `./scripts/native-apple-build.sh` 生成工程，构建并测试 macOS 和 iOS 客户端。 |
| [Android](./native/android/README.md) | Android Studio、JDK、Android SDK，正确设置 `JAVA_HOME` 和 `ANDROID_HOME` | `./scripts/native-android-build.sh` 运行 Debug 单测、Lint，构建应用与仪器测试 APK。 |
| [HarmonyOS NEXT](./native/harmony/README.md) | DevEco Studio、HarmonyOS SDK 和本机签名配置 | `./scripts/native-harmony-build.sh` 运行模块测试、生成签名 HAP 与 APP 并校验包内容。 |

Android 主界面使用 `native/android` 下的原生工程，QMplus 官方登录在隔离的 WebView 进程中完成。鸿蒙的界面交互测试需要已连接且安装了 Debug HAP 的测试设备，入口见[界面测试脚本](./scripts/native-harmony-ui-smoke.sh)。

桌面版使用[透明背景图标](./src-tauri/icons/icon.png)，iOS 和 Android 使用[原始移动端图标](./scripts/icon-resources/mobile.png)。修改后在 macOS 上运行 `npm run icons:sync`，分别同步桌面和移动端资源。菜单栏和通知图标保留平台需要的单色模板。

</details>

<details>
<summary>本地打包、签名和持续集成</summary>

先核对项目版本和签名配置。下列脚本的版本参数用来命名和核对产物。示例使用 `v0.4.4`，构建其他版本时请替换为对应标签。

| 目标 | 在相应环境执行 | 产物 |
| --- | --- | --- |
| Android | `./scripts/native-android-package.sh v0.4.4` | 签名 APK 与 AAB，包含 Release 单测及 Lint |
| macOS | `./scripts/native-macos-package.sh v0.4.4` | Universal ZIP 与经过校验的 DMG |
| iOS | `./scripts/native-ios-package.sh v0.4.4` | 未签名的 arm64 真机归档，不能直接安装到手机 |

Android 需要本地签名密钥。首次配置新项目可参考[初始化脚本](./scripts/native-android-signing-init.sh)，更新已有应用时要沿用对应的签名配置。Apple 商店签名可先运行 `./scripts/native-apple-app-store.sh preflight all`。正式归档、导出和上传各自独立，证书与描述文件要求见 [Apple 签名与提交清单](./native/apple/AppStore/submission-checklist.md)。不要提交密钥、密码或私有签名文件。

配置好证书和描述文件后，在 macOS 终端设置 `APPLE_DEVELOPMENT_TEAM` 与递增的 `APPLE_BUILD_NUMBER`，再执行 `./scripts/native-apple-app-store.sh archive all`。只构建一个平台时，将 `all` 换成 `ios` 或 `macos`。归档不会自动上传。

[Windows](./.github/workflows/build-windows.yml) 和 [Linux](./.github/workflows/build-linux.yml) 工作流负责桌面端构建。[CLI](./.github/workflows/build-cli.yml) 与 [TUI](./.github/workflows/build-tui.yml) 分别测试和打包终端客户端。[原生客户端工作流](./.github/workflows/build-native.yml) 包含 Apple 与 Android 任务。[安全工作流](./.github/workflows/security.yml) 检查敏感信息与依赖。构建来源证明、文件校验和平台签名各有不同用途，详见[代码签名说明](./docs/code-signing.md)。

修改依赖后运行 `npm run licenses:generate` 更新第三方许可清单，再用 `npm run licenses:check` 核对。提交前可运行 `npm run security:preflight` 执行仓库的本地检查。

</details>

## 鸣谢

感谢以下项目公开接口资料和实现，帮助核对校园数据的获取与解析。

- [Yokumii/bupt-api-collected](https://github.com/Yokumii/bupt-api-collected) 提供移动教务和教学云接口资料，包括成绩与考试安排。
- [heimaolala/open-empty-classroom](https://github.com/heimaolala/open-empty-classroom) 和 [Jraaay/EmptyClassroom](https://github.com/Jraaay/EmptyClassroom) 提供空教室查询的实现参考。
- [YouXam/ucloud](https://github.com/YouXam/ucloud) 提供北邮教学云接口与实现参考。应用直接访问学校服务，不通过该项目的 Worker 转交账号或作业。
- [cg-zhou/holiday-calendar](https://github.com/cg-zhou/holiday-calendar) 提供节假日和补班数据。

## 许可证

本项目采用 [GNU General Public License v3.0 only](./LICENSE)（`GPL-3.0-only`）。第三方材料的版权归属与许可条款见[第三方声明](./THIRD_PARTY_NOTICES.md)和[第三方许可证全文](./THIRD_PARTY_LICENSES.html)。
