# Where To Study 命令行客户端 (`where-to-study-cli`)

纯命令行版的北邮课表、成绩、考试、作业、空教室与校园信息查询工具，支持在 macOS 和 Linux 终端运行，与桌面版共享 Rust 核心逻辑。

**[0.4.4 正式版](../docs/release-v0.4.4.md)** 新增[个人活动](#个人活动)。`schedule` 和 `week` 的文本输出会列出连堂课各节的下课时间。CLI 还支持免登录空教室、校园服务时间、指定日期空教室、`cloud-catalogue`、`qmplus`、`custom-calendar` 和 WTS1 课表分享。

## 功能

| 功能 | 命令 |
| --- | --- |
| 保存或清除 CLI 独立凭据 | `login`、`logout` |
| 某日课表和日期所在周课表，默认按北京时间的今天查询 | `schedule [--date YYYY-MM-DD]`、`week [--date YYYY-MM-DD]` |
| 本学期可见课程与本地删除记录 | `courses`、`course-delete`、`course-deletions`、`course-restore` |
| 学校公布的成绩学期、成绩及真实考试安排 | `grade-terms`、`grades`、`exams` |
| 教学云指定日期作业与全部课程作业 | `assignments [--date YYYY-MM-DD]`、`assignment-list` |
| 按校区、教学楼及节次筛选当天空教室 | `classrooms` |
| 当天班车、法定节假日与调休、公开活动和校内竞赛通知 | `shuttle`、`holidays [--year 年份]`、`events` |
| 教学云当前课程与作业目录 | `cloud-catalogue` |
| 指定日期空教室、校园服务开放时间 | `classroom-forecast`、`service-hours` |
| [本机个人活动](#个人活动) | `activity` |
| 自定义公开日程 | `custom-calendar --from YYYY-MM-DD --to YYYY-MM-DD [--json]` |
| QMplus 本地课程、作业和测验快照 | `qmplus [--include-other] [--json]` |
| WTS1 离线课表分享和好友课表 | `share` |

多数查询支持 `--json`。个人课表、成绩、考试和教学云使用已保存的凭据。

课表刷新同时从学校获取考试。普通课程原始数据不混入考试。展示时只隐藏与真实考试
时间重叠的单次课程。考试按实际日期与分钟显示，超出教学周仍可查询。未定时间不会
占用虚构节次。成绩不写入磁盘缓存，文字成绩、零分和未公布值分别保留，平均学分绩点
仅在学校返回时展示。成绩及考试使用教务密码，不使用独立教学云密码。

## 安装与构建

### Linux 预编译包

从 [GitHub Release v0.4.4](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.4) 下载。下面以 x86_64 为例，ARM64 Linux 将文件名里的 `x86_64` 改为 `aarch64`。命令在新的临时目录解包，最后一步把可执行文件安装到 `~/.local/bin`。如果已有同名二进制或符号链接，下面的安装步骤会停在覆盖之前。

```bash
(
  download_dir="$(mktemp -d)" || exit
  cd "$download_dir" || exit
  curl -fLO https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.4/where-to-study-cli-linux-x86_64.tar.gz &&
    tar -xzf where-to-study-cli-linux-x86_64.tar.gz &&
    mkdir -p ~/.local/bin &&
    test ! -e ~/.local/bin/where-to-study-cli &&
    test ! -L ~/.local/bin/where-to-study-cli &&
    install -m 0755 where-to-study-cli ~/.local/bin/where-to-study-cli
)
```

将 `~/.local/bin` 加入 `PATH`。若已经安装过源码版或预编译包，用 `command -v where-to-study-cli` 核对当前执行的是哪一份。

### 从源码构建或安装

需要 Rust 1.89+、Git 和系统 C/C++ 构建工具。在仓库根目录构建，产物位于 `wts-cli/target/release/where-to-study-cli`。

```bash
cargo build --manifest-path wts-cli/Cargo.toml --release --locked
./wts-cli/target/release/where-to-study-cli --version
```

初次从源码安装时，取用本文对应的正式版本标签。

```bash
git clone --branch v0.4.4 https://github.com/Nemoyuzx/where_to_study.git &&
  cd where_to_study &&
  cargo install --path wts-cli --locked
```

源码版默认装到 `~/.cargo/bin`。更新已经安装的源码版时，在原先的仓库中获取并切换到目标版本标签。下例使用 `v0.4.4`，安装其它版本时请替换为相应标签。`--force` 会替换 Cargo 安装目录中的旧二进制。

```bash
git fetch --tags &&
  git switch --detach v0.4.4 &&
  cargo install --path wts-cli --locked --force
```

使用 `where-to-study-cli --version` 和 `where-to-study-cli --help` 核对版本及实际提供的命令。用 `where-to-study-cli <命令> --help` 查看选项。

## 使用示例

### 登录、课表、成绩与考试

需要教务账号时，先单独运行 `where-to-study-cli login`，按提示输入账号和密码。下面的查询命令不会修改本地课程删除记录。示例日期和学期 ID 可换成你实际使用的值，学期 ID 可先通过 `grade-terms` 查询。

```bash
# 查看今天的课程、指定日期的课程及本周课程
where-to-study-cli schedule
where-to-study-cli schedule --date 2026-09-07
where-to-study-cli week --json

# 查询学校学期列表、当前学期最好成绩、全部学期成绩
where-to-study-cli grade-terms
where-to-study-cli grades
where-to-study-cli grades --all-terms --records best
where-to-study-cli grades --term 2026-2027-1 --records first --json

# 查询考试安排，包括日期或时间待定的记录
where-to-study-cli exams
```

`--records best` 是默认选项。`--records first` 选择首次记录，`--records all` 选择所查询学期的全部记录，`--all-terms` 则选择全部学期。`--term` 与 `--all-terms` 只能选其一。

### 教学云作业

`assignments` 按北京日期查询，省略 `--date` 时使用今天。`assignment-list` 按截止时间排序，输出课程、截止时间和已取得的提交状态。登录时可为教学云单独保存一个密码，详见[凭据与隐私](#凭据与隐私)。

```bash
where-to-study-cli assignments --date 2026-09-07 --json
where-to-study-cli assignment-list --json
where-to-study-cli cloud-catalogue --json
```

### 空教室和校园信息

西土城校区编号为 `01`，沙河为 `04`。`classrooms` 只查当天，可重复使用 `--building`，并用 `--slots 1-4` 或 `--slots 3-5,7` 筛选。指定节次时，教室须在所有选中节次都空闲才会列出。

当天空教室可免登录查询。无凭据时直接查询 Where To Study 公共服务，已保存凭据时只向移动教务查询指定的校区，默认查西土城，失败时回退至同一个匿名公共服务。公共服务一次返回两个校区，命令只输出所选校区。

```bash
# 两个校区及不同节次筛选
where-to-study-cli classrooms --campus 01 --building 教1 --slots 1-4 --skip-past
where-to-study-cli classrooms --campus 04 --slots 3-5,7 --json

# 查今天沙河第 3、4 节的空教室，可加 --date 指定日期
where-to-study-cli classroom-forecast --campus 04 --slots 3-4 --search 综合教学楼 --json

# 查西土城 12:30 参考开放的食堂
where-to-study-cli service-hours --campus 01 --time 12:30 --search 食堂 --open-only
```

`classroom-forecast`（别名 `forecast`）免登录，按楼列出教室和真实数据或推测来源，JSON 的 `sources` 使用 `observed` 和 `estimated`。当天可查询已采集的真实数据。未来最多 7 天，且查询日与今天在同一学期的教学周内，才提供推测。状态未知的节次不会当作空闲。两个空教室命令的 `--skip-past` 会排除当天北京时间已经结束的节次，正在进行的节次和其它日期照常显示。

`service-hours`（别名 `dining`）免登录，可查今天至未来第 6 天。省略 `--time` 时按当前北京时间查询。常规开放时间及由此推算的状态仅供参考，以学校最新通知和现场安排为准。

```bash
# 查询 2026 年节假日和今天当前生效的班车时刻表
where-to-study-cli holidays --year 2026
where-to-study-cli shuttle

# 搜索人工智能会议，按 DDL 升序输出 JSON
where-to-study-cli events --search 人工智能 --type conference --json
where-to-study-cli events --category 人工智能 --source public

# 查看已保存的收藏，包括已截止条目
where-to-study-cli events --favorites-only --include-ended
```

`events` 默认按 DDL 升序显示未截止的事件。可用 `--source public` 只查公开活动，或用 `--source school` 只查校内通知。类别以查询结果为准。选定条目后，可单独执行下面的收藏管理命令，并把示例中的键换成输出里的 `favorite_key`。

```bash
# where-to-study-cli events --favorite '<favorite_key>'
# where-to-study-cli events --unfavorite '<favorite_key>'
```

收藏保存完整本地快照，与 TUI 共用。上游项目下线后仍可查看。`--unfavorite` 可以离线运行，命令会显示剩余的本地收藏。

### 本地课程删除与恢复

先用以下命令查找课程 ID 和删除记录 ID。

```bash
where-to-study-cli courses
where-to-study-cli course-deletions
```

确定后，按需单独执行以下命令中的一条，并替换为实际 ID 和日期。

```bash
# where-to-study-cli course-delete '<课程ID>' --date 2026-09-07
# where-to-study-cli course-delete '<课程ID>' --all-semester
# where-to-study-cli course-restore '<删除记录ID>'
```

删除单次课程和隐藏本学期整门课程二选一。删除会要求交互确认，脚本明确传入 `--yes` 时才跳过确认。课表每次查询后重新应用删除记录。整门课程按源课程 ID 匹配，旧数据缺 ID 时按课程名和教师匹配。单次删除额外限定北京日期和节次。操作只影响本客户端的课表显示，学校选课、作业和已导出的系统日历事件保持原样。

### 个人活动

0.4.4 起可离线管理活动。省略开始和结束时间即为全天，指定时间时须使用同一天的北京时间。以下示例中的 `ID` 请换成列表中的活动编号。

```sh
where-to-study-cli activity add --title '读书会' --date 2026-12-26 --start 14:00 --end 15:00 --location '图书馆'
where-to-study-cli activity list --date 2026-12-26 --json
where-to-study-cli activity show ID
where-to-study-cli activity edit ID --date 2026-12-27 --all-day
where-to-study-cli activity delete ID
```

`edit` 只更新指定字段。可用 `--notes` 添加备注，传入空字符串可清空地点或备注。终端命令可能留在 shell 历史中，私密内容建议在 TUI 里填写。CLI 与 TUI 共用本机活动文件，独立于图形版。删除单条或用 `activity clear` 清空时需要确认，非交互脚本可显式传入 `--yes`。

### 自定义日程

把示例地址换成公开可访问、不含凭据的 HTTPS JSON 日程源。日期范围包含首尾，最长 370 天。查询无需登录。

```bash
WTS_CUSTOM_SCHEDULE_URL="https://example.com/calendar.json" \
  where-to-study-cli custom-calendar --from 2026-12-01 --to 2026-12-31 --json
```

CLI 使用与桌面版相同的 v1 日程解析。请求拒绝重定向及非公网地址，响应限制为 2 MiB。自定义日程与 `events` 的内置公开活动分开查询。字段、时间及数据来源见[自定义日程接口](../docs/custom-schedule-api.md)。

### QMplus 离线快照

在 Tauri 客户端的「课程」页完成同步后，选择「导出 QMplus 快照」。可以下载 JSON，或用「查看 JSON」全选复制并以 UTF-8 保存。快照含课程与作业明文，请存放在仅自己可读的目录，并在需要更新时重新导出。

```bash
WTS_QMPLUS_SNAPSHOT="$HOME/.config/where-to-study/qmplus.json" \
  where-to-study-cli qmplus --json

WTS_QMPLUS_SNAPSHOT="$HOME/.config/where-to-study/qmplus.json" \
  where-to-study-cli qmplus --include-other
```

将环境变量指向有权查看的 v1 JSON 业务快照，须为不超过 512 KiB 的本地普通文件。CLI 只读取指定文件，保留原采集时间，以北京时间展示活动时间，并隐藏提交状态。默认列出名称以 EBU 或 BBC 开头的本学期和学期未确认课程，并展示其作业、测验和时限信息。截止尚未公布时会保留对应条目。加 `--include-other` 可纳入其它学期的课程及快照中已有的活动。登录和生成快照由桌面客户端负责。见 [QMplus 业务快照契约](../contracts/qmplus/README.md)。

### WTS1 离线课表分享

如收到扫码工具读出的 `WTSZ1:` 或 `WTSZ2:` 压缩文本，可按下方相同方式交给 `share import`。导出仍使用 `WTS1:`，兼容旧版。

先获取一份自己的可见课程快照，之后可离线生成 WTS1 文本。下面把文件写入新建的私有目录。选择部分课程前，将例子中的课程名换成 `courses` 输出里的精确名称。

```bash
(
  share_dir="$(mktemp -d)" || exit
  umask 077
  where-to-study-cli courses --json > "$share_dir/my-schedule.json" &&
    where-to-study-cli share export --from "$share_dir/my-schedule.json" > "$share_dir/schedule.txt" &&
    printf '%s\n' "$share_dir"
)

# 按精确名称选择多门课程，将快照路径换成上一步输出目录中的文件
# where-to-study-cli share export --from '/快照目录/my-schedule.json' --course 数学 --course 英语
```

可重复指定 `--course`，同时省略 `--course` 与 `--occurrence` 时导出本学期可见的普通课程。`--from -` 从标准输入读取本人课表快照。WTS1 是一行明文，包含课程名、教师、教室和排课时间。分享前请核对范围，仅将所选分享文本发送给接收者。

需要分享特定日期的单次课程时，可使用下列方式。课程 ID 从本人 `courses --json` 快照中的 `courses[].id` 取得。`--occurrence` 可重复并组合不同日期，不能与 `--course` 同时使用。导出文件仍为 WTS1，只包含指定课程在选定日期的排课。

```bash
where-to-study-cli share export --from my-schedule.json \
  --occurrence 2026-09-07:COURSE_ID_1 \
  --occurrence 2026-09-21:COURSE_ID_1 \
  --occurrence 2026-09-15:COURSE_ID_2
```

以下是好友课表操作。导入读取标准输入，先预览，再在控制终端输入 `y` 确认。新导入的课表默认隐藏，启用后才会加入好友排课查询。

```bash
where-to-study-cli share list
where-to-study-cli share show --json

# where-to-study-cli share import --name '小林' < received.txt
# where-to-study-cli share enable '小林'
# where-to-study-cli share disable '小林'
# where-to-study-cli share remove '小林'
# where-to-study-cli share clear
```

`share clear` 清除全部本地好友课表，执行前显示待删除列表并需要确认。若确认期间其它终端修改列表，须重新确认。`share show --date YYYY-MM-DD` 查看指定北京日期的已启用好友排课，无需登录，也不受本人学期限制。`schedule` 和 `week` 可加 `--with-shared`，在本人课程之外单独显示已启用好友的排课。即使指定日期超出本人学期，只要该日期或周内存在已启用的好友排课，也可以查看对应安排。好友备注仅保存在本机，CLI 和 TUI 共用好友列表。

## 凭据与隐私

`login` 不带参数时依次提示输入账号和密码，两者均不回显。同账号留空密码会保留已保存的值。教务密码应填写能登录移动教务的密码，可能与统一身份认证密码不同。请使用本人实际设置的密码。

教学云平台使用相同学号，通常填写统一身份认证密码。可选独立密码留空时保留同账号已保存的值，未设置时沿用教务密码。确实要清除已保存的独立密码时，可单独执行 `where-to-study-cli login --use-academic-password`。更换账号不会继承原账号的独立密码。密码只通过交互输入，防止进入 shell 历史或进程参数。

CLI、TUI 和图形客户端各自保存凭据和课表删除记录。CLI 在当前系统用户的配置目录使用目录权限 `0700`、文件权限 `0600`，并拒绝符号链接或权限过宽的凭据文件。凭据是明文 JSON，包含教务密码和可选的独立教学云密码，请勿上传、共享、同步到公共位置或提交到 Git。

- macOS 凭据文件位于 `~/Library/Application Support/Where To Study/cli-credentials.json`
- Linux 凭据文件位于 `${XDG_CONFIG_HOME:-~/.config}/where-to-study/cli-credentials.json`
- 课程删除记录位于凭据同目录的 `cli-course-deletions-<opaque-scope>.json`，按账号作用域和学期隔离，文件中无账号密码。退出登录后新账号作用域不会继承旧记录
- CLI 和 TUI 共用的收藏为 `where-to-study/favorite-events.json`，配置根在 macOS 为 `~/Library/Application Support/`，Linux 为 `${XDG_CONFIG_HOME:-~/.config}/`
- 好友课表为同一配置根下的 `where-to-study/shared-timetables-v1.json`，含本地备注和已导入的明文课表

多人共用主机时应为每位用户使用独立的系统账号。需要清除本客户端的凭据时，可单独运行 `where-to-study-cli logout`，桌面版和 TUI 的账号保持原样。

## 设计

- `where-to-study-core` 复用 `src-tauri/src` 中的 `schedule`、`classrooms`、`holidays`、`auth`、`config`、`models`、`error` 等共享模块，使用与桌面版同源的解析、校验和账号缓存作用域。
- CLI 独立存储凭据，支持没有 Secret Service、GNOME Keyring 或 macOS Keychain 会话的命令行环境。共享核心使用 Rustls 发起 HTTPS 请求。
- 节假日与桌面版共用离线兜底，含 2026 年内置数据。班车及重要事件使用固定 HTTPS 接口，限制响应大小并禁用重定向。
- 重要事件优先使用 Contest DDL 及校内通知，公开活动可使用 Where To Study 的镜像和备用接口。本地收藏保存完整快照，因此远程列表暂不可用时仍可查阅。
- 输出支持人类可读格式和 `--json`，便于终端使用和脚本消费。
- 空教室的公共回退及校园开放信息无需传送教务凭据。自定义日程和 QMplus 分别由明确的环境变量配置来源，QMplus 只读取本地快照。

## 测试

在仓库根目录运行 CLI 和共享核心的测试。

```bash
cargo test --manifest-path wts-cli/Cargo.toml --locked
cargo test --manifest-path where-to-study-core/Cargo.toml --locked
```

## 许可与数据来源

项目采用 [GPL-3.0-only](../LICENSE)。北邮教务与教学云、班车、Contest DDL、节假日等服务及第三方许可见[第三方声明](../THIRD_PARTY_NOTICES.md)、[第三方许可证](../THIRD_PARTY_LICENSES.html)和[隐私政策](../PRIVACY.md)。
