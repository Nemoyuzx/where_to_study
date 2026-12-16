# Where To Study 命令行客户端

在 macOS 或 Linux 的终端中查询北邮课表、成绩、考试、作业和校园信息。命令名为 `where-to-study-cli`。

## 安装

**已发布版**：从 [GitHub Release v0.4.0](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.0) 下载 Linux 压缩包。以下以 x86_64 为例，ARM64 请将 `x86_64` 改为 `aarch64`。

```bash
mkdir -p ~/.local/bin
curl -fLO https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/where-to-study-cli-linux-x86_64.tar.gz
tar -xzf where-to-study-cli-linux-x86_64.tar.gz
install -m 0755 where-to-study-cli ~/.local/bin/
```

将 `~/.local/bin` 加入 `PATH`。已发布的 v0.4.0 查询当天空教室需要登录。下文的免登录空教室、校园服务时间、指定日期空教室、`cloud-catalogue`、`qmplus`、`custom-calendar` 和 WTS1 课表分享对应当前 Beta 分支源码。

**源码版**：安装 Rust 1.89+ 及系统 C 构建工具，在仓库根目录执行 `cargo install --path wts-cli --locked`。默认安装到 `~/.cargo/bin`。如已装过预编译包，用 `command -v where-to-study-cli` 确认当前执行的是哪一份。执行 `where-to-study-cli --help` 查看实际支持的命令，或用 `where-to-study-cli <命令> --help` 查看选项。

## 命令

| 功能 | 命令 |
| --- | --- |
| 保存或清除本客户端的教务凭据 | `login`、`logout` |
| 某日课表和所在周课表，默认按北京时间的今天查询 | `schedule [--date YYYY-MM-DD]`、`week [--date YYYY-MM-DD]` |
| 列课程及 ID，管理本地删除记录 | `courses`、`course-delete`、`course-deletions`、`course-restore` |
| 成绩学期、成绩和真实考试安排 | `grade-terms`、`grades`、`exams` |
| 教学云当前课程与作业，或单独查作业 | `cloud-catalogue`、`assignments [--date YYYY-MM-DD]`、`assignment-list` |
| 当天空教室、指定日期空教室、校园服务开放时间 | `classrooms`、`classroom-forecast`、`service-hours` |
| 班车、节假日、公开活动及校内竞赛 | `shuttle`、`holidays [--year 年份]`、`events` |
| 自定义日程，日期包含范围的首尾两天 | `custom-calendar --from YYYY-MM-DD --to YYYY-MM-DD [--json]` |
| 本地 QMplus 课程、作业及测验快照 | `qmplus [--include-other] [--json]` |
| WTS1 离线课表分享和好友课表 | `share` |

上述查询多数支持 `--json`。个人课表、成绩、考试和教学云查询使用本地保存的凭据。成绩默认返回学校当前学期的最好成绩，`--records first` 和 `--records all` 分别选首次和全部记录，`--all-terms` 选全部学期。

```bash
where-to-study-cli login
where-to-study-cli week --json
where-to-study-cli grades --all-terms --records best --json
where-to-study-cli cloud-catalogue --json
where-to-study-cli assignment-list --json

where-to-study-cli classrooms --campus 01 --building 教1 --slots 1-4 --skip-past
where-to-study-cli classroom-forecast --campus 04 --slots 3-4 --json
where-to-study-cli service-hours --campus 01 --time 12:30 --search 食堂 --open-only
where-to-study-cli events --search 人工智能 --type conference --json
```

- `classrooms` 无需登录。未登录时使用 Where To Study 公共数据。保存教务凭据后优先查学校接口，失败时回退至公共服务。西土城校区编号为 `01`，沙河为 `04`。
- `classroom-forecast` 免登录。当天显示已获取的真实数据。未来最多 7 天且两天同在一个学期的教学周内，才提供推测。两个空教室命令均支持 `--skip-past` 排除当天已结束节次，`--slots` 要求所有选中节次都空闲。服务时间可查至未来第 6 天，结果以学校及现场通知为准。
- `events` 默认隐藏已截止条目。可以用输出中的 `favorite_key` 执行 `events --favorite <键>` 或 `events --unfavorite <键>`，用 `events --favorites-only` 查看与 TUI 共用的本地收藏。

### 本地课程删除

先运行 `courses` 查看课程 ID。用 `course-delete <课程ID> --date YYYY-MM-DD` 删除一次课，或用 `course-delete <课程ID> --all-semester` 隐藏本学期整门课程。命令会请你确认，脚本可用 `--yes`。用 `course-deletions` 查看删除记录，再用 `course-restore <删除记录ID>` 恢复。操作只影响本客户端的课表展示。

### 自定义日程

```bash
WTS_CUSTOM_SCHEDULE_URL="https://example.com/calendar.json" \
  where-to-study-cli custom-calendar --from 2026-12-01 --to 2026-12-31 --json
```

把示例地址换成公开可访问、不含凭据的 HTTPS JSON 日程源。该命令无需登录，具体字段和请求限制见[自定义日程接口](../docs/custom-schedule-api.md)。

### QMplus 离线快照

在 Tauri 客户端的「课程」页同步后，选择「导出 QMplus 快照」。下载 JSON 文件，或用「查看 JSON」全选复制并以 UTF-8 保存。文件含课程和作业明文，请存放在仅自己可读的目录。每次需要新数据时重新导出，离线快照不显示提交状态。

```bash
WTS_QMPLUS_SNAPSHOT="$HOME/.config/where-to-study/qmplus.json" where-to-study-cli qmplus --json
```

将环境变量指向你有权查看的 QMplus JSON 业务快照（版本 1、不超过 512 KiB 的普通文件）。命令只读取本地文件，显示采集时间、本学期及学期未确认的 EBU/BBC 课程和已发布的作业、测验。加 `--include-other` 可查看其它学期。CLI 不负责登录 QMplus 或生成快照。

### WTS1 离线课表分享

先保存一份本人课表快照，之后可在离线状态导出分享文本或管理好友课表。

```bash
where-to-study-cli courses --json > my-schedule.json
where-to-study-cli share export --from my-schedule.json --course 数学 --course 英语 > share.txt
where-to-study-cli share import --name '小林' < received.txt
where-to-study-cli share enable '小林'
where-to-study-cli share show --json
```

`--course` 使用精确课程名，可重复指定，省略时导出本学期可见课程。WTS1 是明文，含课程名、教师、教室和排课时间。导入先预览，再从控制终端按 `y` 确认，新导入的课表默认隐藏。好友备注和列表只在本机保存，与 TUI 共用。用 `share list` 查看，`share disable <备注>` 隐藏，`share remove <备注>` 删除，`share clear` 可确认后全部清除。`share show --date YYYY-MM-DD` 查询启用的好友在指定日期的排课。`schedule` 和 `week` 可加 `--with-shared` 并列展示本人及已启用好友的课程。

## 凭据与隐私

`login` 交互隐藏输入账号和密码。同账号留空密码可保留已保存值。成绩、考试、课表使用教务密码，教学云可使用单独的密码。未设置独立密码时沿用教务密码，`login --use-academic-password` 可清除独立密码。退出时运行 `logout` 清除 CLI 保存的凭据。

CLI、TUI 和图形客户端各自保存凭据。CLI 使用目录权限 `0700` 和文件权限 `0600` 的本地 JSON 文件，凭据仍是明文，请勿上传、共享或提交到 Git。

- macOS：`~/Library/Application Support/Where To Study/cli-credentials.json`
- Linux：`${XDG_CONFIG_HOME:-~/.config}/where-to-study/cli-credentials.json`

## 许可与数据来源

项目采用 [GPL-3.0-only](../LICENSE)。北邮教务与教学云、班车、Contest DDL、节假日等服务及第三方许可见[第三方声明](../THIRD_PARTY_NOTICES.md)、[第三方许可证](../THIRD_PARTY_LICENSES.html)和[隐私政策](../PRIVACY.md)。
