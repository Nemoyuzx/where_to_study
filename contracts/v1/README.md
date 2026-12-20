# 数据契约 v1

`where-to-study.schema.json` 是原生客户端与 Windows/Tauri 客户端共享的数据边界。字段沿用现有 Rust `models.rs` 的 snake_case JSON 表示，避免平台间二次命名。

`custom-deadline-feed.schema.json` 定义用户可配置的自定义日程源。它复用现有 DDL 字段，
由客户端把来源标记为 `custom`，并按 `primary_deadline` 的日期进入教学日历全天区；网络与
收藏语义见 [自定义日程接口规范](../../docs/custom-schedule-api.md)。

约定：

- 节次索引从 `0` 开始，用户界面标签从 `1` 开始。
- `weekday` 使用 `1...7` 表示周一到周日。
- 日期使用 `YYYY-MM-DD`，时间使用 `HH:mm`；设置读写中的学期号和开学日期允许以空字符串表示“没有持久化默认值”。
- `week_numbers` 是教务返回并解析后的周号。
- `exam_week_numbers` 是为兼容 v1 旧客户端保留的废弃字段；服务端不再推断“考试周”，该字段始终返回空数组。
- 课程地点使用“教学楼-教室号”；移动教务返回的 `3-335` 规范化为 `335`，但 `202-203`、`217-218` 这类双门教室号必须完整保留。
- 缺失座位数使用 `null`，不得用 `0` 代替未知。
- 缓存不得包含账号、密码、token 或 cookie。
- `saved_settings` 是 Tauri 设置读取响应，只用 `has_saved_password` 表示系统凭据是否存在，绝不包含密码。
- `save_settings_request.password` 是一次性输入；传 `null` 或空字符串时保留已有密码，只有非空新值才替换系统凭据。
- `course.source_course_id` 是可选的上游教学班标识（`jx0408id`），不同于包含教室、周次和时段的行 `id`；旧缓存缺失时以名称与教师识别本地整课删除。单次删除进一步限定上海日期与起止节次，整课删除限定当前学期。
- 可选 `save_settings_request.teaching_cloud_password` 单独覆盖教学云认证密码；空值保留同账号已存覆盖，新账号不得继承旧覆盖。`clear_teaching_cloud_password=true` 明确清除覆盖并恢复教务密码；读取仅返回 `has_saved_teaching_cloud_password`，不得返回秘密。它不用于教务课表或空教室请求。
- 课程删除规则独立于原始课表缓存，按本地账号作用域和学期隔离；有效课表投影用于所有消费者。删除与恢复均不得调用学校的写入接口，原子存储失败不得显示成功。
- `schedule.exam_schedule` 是可选的真实考试安排；缺失或 `null` 表示尚未获取，不改变旧版 `schedule` / `course` 的必填字段。它的 `account_key` 是各平台已有的本地账户作用域摘要，读取前必须验证账户和学期；不存明文账号或密码。
- 课程缓存中的 `courses` 保留原始普通课程；日期投影可附带 `event_kind="exam"`、`event_date`、`start_time`、`end_time`。序列化课程仍保留旧节次字段，但考试的起止时间必须使用显式时间字段，不能用占位节次推断。原生客户端内部的无节次哨兵值不属于 v1 JSON 节次索引。
- 只有同一日期且时间完整有效的考试半开区间 `[start,end)` 才隐藏重叠的单次普通课；相接不冲突，其他日期的普通课不变，考试之间不互相删除。考试不参与旧教学周上限的推断，也不受普通课程删除规则影响。
- 考试 `date` / `start_time` / `end_time` 无法确定时使用空字符串，并保留 `time_text`。无日期项目只显示待定；有日期但时间未知的项目进入当天详情/全天区域，不产生虚构时间块、忙碌节次或倒计时。`end_time="24:00"` 是可选的同日结束边界；不支持的平台保守显示时间待定，不能猜测跨日字符串。
- `exam_schedule.status` 仅为 `fresh`、`stale`、`failed`。成功空数组必须清除旧考试；失败只能复用同账户、同学期已验证的缓存并标 `stale`；没有可复用缓存时为 `failed` 且 `items=[]`。`fresh` / `stale` 保留最近成功获取时间；从未成功获取的 `failed.fetched_at` 可为空。
- `grade_report`（原生平台也称 `GradeSnapshot`）只含课程显示字段，不包含学生姓名/学号、凭据或原始响应。上游数字成绩和学分规范化为字符串，数值 `0` 必须保留为 `"0"`；`score`、`credits`、`average_grade_point` 等可选文本的缺失、`null` 或空字符串表示未公布/未指定，不推算平均绩点。`semester_name` 记录归属学期，`grade_status` 原样保留学校成绩标识，`id` 优先使用 `cj0708id` 的稳定摘要。
- 成绩只进入当前进程的有界缓存，缓存键包含教务凭据版本、学期和记录类型。修改教务密码时，即使独立教学云密码未变，也必须拒绝旧请求回写；成绩不写课表缓存、普通日志、遥测或测试截图。测试产物只能使用明确的合成成绩。
- `daily_course_notification_minutes` 为北京时间（Asia/Shanghai / UTC+8）零点后的整数分钟，范围 `0...1439`，默认 `450`（07:30）；该字段可缺省以兼容旧设置。读取旧版或损坏的时间值时回退默认，保存非法时间时拒绝请求。它是本地偏好，不随账号或课表上传，也不改变默认关闭的提醒开关。
- `saved_settings` 与 `save_settings_request` 的 `term_id`、`term_start_date` 可以同时为空；自动模式请求课表时临时按上海日期推断，手动模式保存或请求时必须提供完整值。成功的 `schedule` 响应仍必须包含非空学期号和有效开学日期。

修改契约时必须保持向后兼容，破坏性修改需要新建版本目录。

`fixtures/` 只包含虚构、脱敏数据：`sjd-current-week.json`、
`sjd-before-first-week.json` 和
`sjd-curriculum.json` 模拟移动教务课表响应，`schedule.json` 是规范化后的预期课表；
`sjd-classrooms-xitucheng.json`、`sjd-classrooms-shahe.json` 模拟当天空教室响应，
`classrooms.json` 是合并两校区后的预期缓存；`holiday-source.json` 模拟节假日数据源响应，
`holidays.json` 是规范化后的预期节假日缓存；`custom-deadline-feed.json` 是自定义日程
接口的虚构示例。Rust、Swift、Kotlin 与 ArkTS 测试必须复用这些
文件，防止不同客户端产生不同课程、教学楼、教室号、节次和节假日语义。
两个节假日 fixture 均为本项目编写的虚构测试数据，不是运行时上游数据的副本。运行时来源、
HTTPS Raw 地址及其许可证状态说明见根目录 [README](../../README.md#数据来源与数据安全)。

## 成绩与考试模型、命令

以下 `$defs` 沿用 snake_case JSON；`grade_terms` 对应 `GradeTerms`，`grade_report` 对应 `GradeReport` / `GradeSnapshot`。Schema 顶层属性只是将各模型放在同一文件中的验证入口，实际命令返回该模型本身。

| 模型 | 内容 |
| --- | --- |
| `academic_term` / `grade_terms` | 学校返回的 `{id,name}` 学期列表与 `current_term_id`；不得根据年份虚构可选学期 |
| `grade_request` | 可选 `term_id` 与 `record_type`，不接收账号、密码或学生标识 |
| `grade_item` / `grade_report` | 成绩、学分、课程代码/属性/性质、考试性质、归属学期、成绩标识及可选平均学分绩点 |
| `exam_arrangement` / `exam_schedule` | 独立考试原始记录、账户作用域、学期、获取时间与同步状态 |
| `course` 可选投影字段 | 将有日期的考试提供给现有日历、导出、提醒和小组件消费者 |

Tauri 的只读命令为 `fetch_grade_terms()` → `grade_terms`，以及 `fetch_grades({ payload: grade_request })` → `grade_report`；现有 `fetch_schedule` 同次登录后同步 `exam_schedule`，考试失败不使成功的普通课表不可用。

`grade_request.term_id` 缺省或为 `null` 时读取学校当前学期，显式空字符串表示全部学期。`record_type` 的 `"1"`、`"0"`、`""` 分别表示最好成绩、首次成绩、全部记录；缺省或 `null` 默认 `"1"`。当前学期成功返回空成绩时应提示可以切换全部学期，不能把历史成绩当作当前学期成绩。上游失败码、缺失数组或错误结构必须作为错误处理，不能伪装成成功空列表。

CLI 对应入口为 `wts grade-terms --json`、`wts grades --term <学校学期ID> --records best --json`、`wts grades --all-terms --records all --json` 和 `wts exams --json`。最后一个命令读取/按现有策略获取课表中的考试安排，可返回 `null`（未获取）。正常界面的班车/重要事件查询不查询成绩，只有进入成绩页或主动刷新才发出成绩请求。

学校协议及字段证据见 [成绩与考试接入契约](../../docs/academic-query-contract.md)。请求直接通过已有教务客户端访问学校 HTTPS 域名，并使用教务密码；参考仓库只提供协议线索，不能接收凭据或私人数据。各平台首次隐私同意、账户切换和数据清除的既有边界同样适用于新查询。

新增样例均为本项目手写的合成数据，文件名包含 `.synthetic`，不是私人响应或真实考试时间格式的采样：

- `grade-terms.synthetic.json`：合成学期列表。
- `sjd-grades.synthetic.json` 与 `grade-report.synthetic.json`：上游字段与规范化成绩，覆盖数值零、文字成绩、未公布、归属学期和成绩标识；没有编造平均绩点。
- `sjd-exams.synthetic.json` 与 `schedule-exams.synthetic.json`：精确时间、正常教学周之外、时间待定和日期待定的考试，以及保持原始普通课程的缓存。后者账户作用域是固定文本 `synthetic-academic-fixture` 的 SHA-256 摘要，不来自真实账号。
- `course-exam.synthetic.json`：临时考试课程投影，说明显式时间不能被节次占位值替代。

`node --test test/academic-contract.test.js` 检查新增 Schema 的关键约束、旧样例兼容、敏感字段拒绝、现有 Harmony 序列化/解析消费者与共享日历时间消费者。完整 Schema 校验还需使用支持 Draft 2020-12 且启用 `format` 断言的验证器；跨字段的账户/学期匹配和实际区间重叠由运行时策略检查。

共享契约的主要验证入口如下：

```bash
cargo test --manifest-path src-tauri/Cargo.toml --lib --locked
./scripts/native-apple-build.sh
./scripts/native-android-build.sh
```

Rust 命令运行共享契约与后端单元测试；Apple 脚本运行 macOS 单元测试并构建 macOS 和 iOS 模拟器目标，但不会启动模拟器；Android 脚本运行 Debug 单元测试、Lint 和 APK 构建。

除上述尚无成功结果的 `exam_schedule.status="failed"` 空值外，所有 `fetched_at` 字段统一使用不含小数秒的 RFC 3339 格式，例如
`2026-01-05T08:00:00+08:00`。各平台写入和读取缓存时都必须执行同一约束。

### 当天空教室

- 当天按北京时间确定。访问官网时使用匿名 `GET https://where-to-study.cn/api/classrooms`，不带查询参数、账号、密码、令牌、Cookie 或个人课表。没有完整的教务凭据时直接请求官网。凭据可用时先走移动教务登录和查询，失败后回退到同一个公开接口。Android、Apple、鸿蒙、Tauri 和 TUI 前台的移动教务请求只查询选中校区，启动和切换校区时复用已有的当天校区缓存，手动刷新选中校区。后台全校区刷新保持两校区覆盖。账号变化、主动取消、跨日后丢弃旧请求。示例模式不联网。
- 官网返回 `cache_version=2`、`realtime=true`、`provider=sjd`，仅接受当天数据。西土城 `01` 和沙河 `04` 各一份，顶层与校区的采集时间要一致。将官网带毫秒的 UTC 时间转换为北京时间的整秒时间戳，保留采集时刻，缺少的房间 `type` 补空字符串。
- 每校区的 `observed_slots` 是 0 到 13 中已观测的非空节次集合。每间教室的 `available_slots` 只能包含对应校区实际观测为空闲的节次。没有观测到的节次不作为空闲。官网缺失校区或数据解析失败时保留有效的当天缓存，不将预测或过期结果标为今日实测。
- 本地 `classrooms_cache.campuses` 可以只含当天已获取的校区，学校响应与校验完成的官网全量响应按校区合并，保留各校区较新的采集时间。空房间列表与尚未获取校区分别表示已获取结果为空和缺少缓存覆盖，跨日期不合并。官网响应的完整两校区要求和采集时间校验保持适用。
- 桌面命令 `fetch_classrooms` 使用本机已保存的教务身份，界面只传校区和目标日期。访客缓存使用独立文件和 `public-classrooms-v1` 事件标识，个人凭据不进入缓存和通知事件。

### 其它日期空教室

- `classroom-teaching-windows.json` 和 `classroom-teaching-breaks.json` 按北京时间记录闭区间。客户端只在当天与目标日同属一个已核对的教学时段、且两天均不放假时提供推测，最多向后七天。未维护的学期不推算，今天的真实观测不受影响。
- 参照[北邮秋季校历](https://www.bupt.edu.cn/__local/3/B5/13/F655587564A7D0F91A7FF8922E9_1DCE96C2_381F2.jpg)与[春季校历](https://www.bupt.edu.cn/__local/0/AA/1A/1A33DA60EB1C4F7F42261856244_95056596_3446F.jpg)，取各年级共同上课的保守范围，避开开学差异、期末考试与小学期实践。上述日期是产品对预测可用范围的限制。放假日期只记录在该范围内的[2026 年](https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html)与[2027 年](https://www.gov.cn/zhengce/content/202611/content_7085101.htm)法定假期，服务端另标的假日也禁止预测。
- 更新时应同时维护 Apple、Android、鸿蒙的本地副本，并运行 `node --test test/campus-queries.test.js`。个人课表用于筛选节次，不决定学校教学周。服务时间沿用独立的常规开放时段判断。

### 离线课表分享（0.4.1.1 Beta）

[跨端示例](fixtures/schedule-share-v1.txt)使用 ASCII 前缀 `WTS1:` 加一行 UTF-8 [JSON](schedule-share.schema.json)，最大 128 KiB。日期为学期第一周周一，支持 2000 至 2099 年。每条排课的 `n`、`t`、`r` 是课程名、教师、地点，均不超过 128 个 UTF-16 码元，不含控制字符，名称不能为空。星期 `d` 从周一的 1 至周日的 7。首末节次 `s`、`e` 均从 0 开始，含末节，且首节不晚于末节。周次 `w` 从 1 开始，使用时去重排序。按开始日期加上 `(周次 - 1) × 7 + 星期 - 1` 天得到实际日期。

导出只使用本人课表当前可见的普通课程。相同课程的多段排课要保留。姓名备注由接收方本地填写，不从课表推断身份。数据不包含考试、成绩、个人账户、教务 ID、Cookie、密码、作业或其他人分享的课表。课表未加密，超出二维码容量时可改用文本。导入只在用户确认后写入独立的本地列表。显示开关只改变教学日历，不改变本人的课表、提醒或空闲节次。清除本地数据会删除已导入的课表。


#### 二维码传输与兼容性

文字分享和本地存储继续使用原有结构。二维码可以直接携带 `WTS1:`，也可以使用 `WTSZ1:`。两者解码后进入相同的课程校验和导入预览。

- 对完整单行 `WTS1:` 文本按 UTF-8 计数，包括前缀。最多 512 字节时直接生成原格式二维码。超过时先尝试在设备上做无损压缩，只有压缩码更短时才采用。
- 压缩码由 `WTSZ1:` 和无填充的 Base64URL 组成。Base64URL 内是一个带 zlib 封装的 DEFLATE 数据流（RFC 1950），解压后是完整的 `WTS1:` 文本。压缩级别不参与互操作判断。可用[压缩样例](fixtures/schedule-share-z1.txt)对照[原文](fixtures/schedule-share-v1.txt)，文件末尾的换行不属于载荷。
- 输入总量最多 128 KiB。移除外层首尾空白后，压缩码含前缀最多 2,950 字节。拒绝非规范编码、截断、校验失败、拼接数据流和尾随字节。解压过程中限制输出为 128 KiB，并要求严格的 UTF-8、单行、无额外首尾空白，不允许嵌套压缩码。
- 单码容量按实际编码结果决定。优先使用 M 级纠错，必要时用 L 级。鸿蒙的 ArkUI 组件仅承载最多 512 字节，较大的码需要系统提供 ScanKit 生码能力。任何端无法生成完整二维码时都保留文本分享，不截断课程或周次。
