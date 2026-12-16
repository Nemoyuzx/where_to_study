# Where To Study 命令行客户端 (`where-to-study-cli`)

纯命令行版本的北邮课表、空教室与校园信息查询工具，与桌面版共享 Rust 核心逻辑。

## 功能

- `login` / `logout`：通过隐藏终端输入保存/清除 CLI 独立凭据，支持无
  Secret Service 桌面会话的 Linux 服务器
- `schedule`：显示服务返回学期内的指定日期（默认今天，上海时区）个人课程
- `week`：显示本周课程
- `grade-terms`：查询学校实际提供的成绩学期；`grades` 查询当前或指定学期，
  支持最好／首次／全部记录及 `--all-terms`；`exams` 查看真实考试与日期、时间待定安排
- `courses`：列出本学期可见课程及删除所需 ID；`course-delete` 支持单次和整门课程，
  `course-deletions` 查看删除记录，`course-restore` 恢复
- `assignments`：使用同学号及可选独立教学云平台密码，查询指定日期的课程作业 DDL
- `assignment-list`：查询全部课程作业 DDL，包含课程、截止时间及提交状态，按截止时间排序
- `classrooms`：按校区、教学楼、节次筛选查询当天空教室。未登录时使用 Where To Study 公共服务。
  保存教务凭据后优先查询学校，失败时回退至公共服务。
- `classroom-forecast`：按校区、日期、节次和教室名称查询空教室，无需登录。同一学期的教学周内可查未来 7 天
- `service-hours`：按校区、日期、时间和地点查询食堂及校园服务开放安排，无需登录，可查至未来第 6 天
- `holidays`：显示中国法定节假日与调休（支持离线兜底数据）
- `shuttle`：显示当天班车状态和当前生效时刻表
- `events`：查询、搜索、分类筛选公开活动和校内竞赛通知，默认按 DDL 升序并隐藏
  已截止事件；支持共享本地收藏（不包含作业和自定义日程）
- 所有查询命令支持 `--json` 输出，方便脚本消费

课表刷新同时从学校获取考试。普通课程原始数据不混入考试；展示时只隐藏与真实考试
时间重叠的单次课程。考试按实际日期与分钟显示，超出教学周仍可查询；未定时间不会
占用虚构节次。成绩不写入磁盘缓存，文字成绩、零分和未公布值分别保留，平均学分绩点
仅在学校返回时展示。成绩及考试使用教务密码，不使用独立教学云密码。

## 离线分享与好友课表

先获取一份自己的可见课程快照，保存在私有目录中。之后的文本生成和好友管理均可离线运行。

```bash
where-to-study-cli courses --json > my-schedule.json
where-to-study-cli share export --from my-schedule.json > schedule.txt
where-to-study-cli share export --from my-schedule.json --course 数学 --course 英语 > selected.txt
where-to-study-cli share import --name '小林' < received.txt
where-to-study-cli share list
where-to-study-cli share enable '小林'
where-to-study-cli share show --date 2026-09-21 --json
where-to-study-cli share disable '小林'
where-to-study-cli share remove '小林'
where-to-study-cli share clear
```

`--course` 按精确课程名匹配，保留同名课程的所有排课。输出为一行 WTS1 明文，包含所选课程名、教师、教室和排课时间。导入会先展示预览，并在控制终端输入 `y` 后保存，好友备注只保存在当前机器。新导入的课表默认隐藏，运行 `share enable <备注>` 后才会叠加。CLI 与 TUI 使用同一份独立的好友列表，可通过 `share clear` 清除。

`share show` 无需登录，也不受本人学期限制。日程和周课表命令可加 `--with-shared`，在个人课程之外单独展示已启用好友的排课。

## 构建

```bash
cd wts-cli
cargo build --release
# 产物：target/release/where-to-study-cli
```

需要 Rust 1.89+。支持 macOS 与 Linux；共享核心使用 Rustls 发起 HTTPS 请求，
CLI 不依赖正在运行的 Secret Service、GNOME Keyring 或 macOS Keychain。

### Linux 拉取与安装

从 GitHub Release 安装（以 x86_64 为例）：

```bash
mkdir -p ~/.local/bin
curl -L -o where-to-study-cli.tar.gz \
  https://github.com/Nemoyuzx/where_to_study/releases/download/v0.2.8/where-to-study-cli-linux-x86_64.tar.gz
tar -xzf where-to-study-cli.tar.gz
install -m 0755 where-to-study-cli ~/.local/bin/where-to-study-cli
where-to-study-cli --version
```

ARM64 Linux 将文件名中的 `x86_64` 改为 `aarch64`。

从源码安装时，先安装 Rust 1.89+、Git 和系统 C/C++ 构建工具：

```bash
git clone https://github.com/Nemoyuzx/where_to_study.git
cd where_to_study
cargo install --path wts-cli --locked
where-to-study-cli --version
```

更新已有安装：

```bash
cd where_to_study
git pull --ff-only
cargo install --path wts-cli --locked --force
```

默认安装到 `~/.cargo/bin/where-to-study-cli`。若命令不可用，请将
`$HOME/.cargo/bin` 加入 `PATH`。

## 使用示例

```bash
# 保存账号（账号和密码均交互输入且不回显）
where-to-study-cli login

# 查看今天的课
where-to-study-cli schedule

# 查看指定日期的课
where-to-study-cli schedule --date 2026-06-01

# 查看本周课程（JSON 输出）
where-to-study-cli week --json

# 查询学校学期列表、当前学期最好成绩、全部学期成绩
where-to-study-cli grade-terms
where-to-study-cli grades
where-to-study-cli grades --all-terms --records best
where-to-study-cli grades --term 2026-2027-1 --records first --json
# --records all 表示该学期全部成绩记录；不等同于 --all-terms
where-to-study-cli exams

# 查看课程 ID，删除单次或本学期整门课程（终端会要求确认）
where-to-study-cli courses
where-to-study-cli course-delete COURSE_ID --date 2026-09-07
where-to-study-cli course-delete COURSE_ID --all-semester
where-to-study-cli course-deletions
where-to-study-cli course-restore DELETION_ID

# 查询教学云作业；login 会以隐藏输入询问可选独立教学云密码
where-to-study-cli assignments --date 2026-09-07 --json
where-to-study-cli assignment-list --json
where-to-study-cli login --use-academic-password

# 查询西土城 教1 楼 1-4 节的空教室
where-to-study-cli classrooms --campus 01 --building 教1 --slots 1-4

# 查询沙河 3-5,7 节的所有空教室（JSON 输出）
where-to-study-cli classrooms --campus 04 --slots 3-5,7 --json

# 查西土城 12:30 参考开放的食堂（以北京时间计算）
where-to-study-cli service-hours --campus 01 --time 12:30 --search 食堂 --open-only

# 查沙河教室的第 3、4 节，把日期换成今天或同一学期教学周内的未来 7 天
where-to-study-cli classroom-forecast --campus 04 --date YYYY-MM-DD --slots 3-4 --search 综合教学楼 --json

# 查看 2026 年节假日
where-to-study-cli holidays --year 2026

# 查看今天当前生效的班车时刻表
where-to-study-cli shuttle

# 搜索人工智能会议，按 DDL 升序输出 JSON
where-to-study-cli events --search 人工智能 --type conference --json

# 查看 API 返回的真实分类，并按类别筛选
where-to-study-cli events --category 人工智能

# 收藏/取消收藏（使用查询结果中稳定的 favorite_key）
where-to-study-cli events --favorite contest_ddl:conference-example
where-to-study-cli events --unfavorite contest_ddl:conference-example
where-to-study-cli events --favorites-only --include-ended

# 清除本地保存的凭据
where-to-study-cli logout
```

`login` 不带参数时会依次提示输入账号和密码，二者均不回显；同账号留空密码会保留
已保存密码。教务密码应填写能登录移动教务的密码，可能与统一身份认证密码不同；部分账号的初始密码可能是 8 位出生日期（YYYYMMDD），请以本人实际设置为准。教学云平台使用相同学号，通常填写统一身份认证密码；可选独立密码留空时保留同账号已保存值，
未设置则使用教务密码。`login --use-academic-password` 明确删除独立密码。
更换账号不会继承原账号的独立密码。为避免凭据出现在 shell 历史、进程参数或程序日志中，不提供命令行密码
选项。`logout` 只清除 CLI 自己的凭据文件，不会改动桌面端账号。

凭据以 JSON 保存在当前用户专属的配置目录中，并通过目录 `0700`、文件 `0600`
限制为当前用户可读写。CLI 会拒绝符号链接或权限过宽的凭据文件：

- macOS：`~/Library/Application Support/Where To Study/cli-credentials.json`
- Linux：`${XDG_CONFIG_HOME:-~/.config}/where-to-study/cli-credentials.json`

该文件包含明文教务密码及可选教学云平台密码，不应同步、备份到公共位置或提交到版本控制。多人共用主机
应为每位用户使用独立系统账号；不再需要凭据时运行 `where-to-study-cli logout`。

课程删除记录在凭据同目录的 `cli-course-deletions-<opaque-scope>.json` 中独立保存，
按账号作用域和学期隔离；不含账号密码。课表每次查询后重新应用删除记录，因此刷新
不会恢复已删除课程。整门课程依源课程 ID 匹配，旧数据缺 ID 时按课程名和教师匹配；
单次删除额外限定上海日期和节次。`--yes` 可明确跳过删除的交互确认。
这些操作只改变本地显示，不会退选学校课程、删除作业或已导出的系统日历事件。
CLI、TUI 与图形客户端各自保存凭据和课表删除记录；退出登录后的新账号作用域不会继承旧记录。

## 设计

- 复用 `src-tauri/src` 的纯逻辑模块（`schedule`、`classrooms`、
  `holidays`、`auth`、`config`、`models`、`error`），与桌面版使用相同的数据源、
  解析、校验和账号缓存作用域
- CLI 凭据独立存放在用户配置目录，不依赖图形桌面密码库
- 节假日离线兜底与桌面版相同（2026 年内置数据）
- 班车和重要事件使用固定 HTTPS 接口、禁用重定向并限制响应大小；CLI 不接受用户
  指定的替代 URL。公开活动主源不可用时才使用 `where-to-study.cn` 备用接口。
- 重要事件收藏保存完整本地快照，因此远程项目下线后仍可查看。收藏文件由 CLI/TUI
  共享：`${XDG_CONFIG_HOME:-~/.config}/where-to-study/favorite-events.json`（macOS
  位于 `~/Library/Application Support/where-to-study/`）。
  `events --unfavorite` 可离线执行，并显示剩余的本地收藏。
- `service-hours` 的开放状态和时间仅供参考，学校或现场通知优先。
  `classroom-forecast` 按教学楼列出教室并标注「推测」或「真实数据」，JSON 的 `sources` 分别使用 `estimated` 和 `observed`。
  使用 `--slots` 时每一节都须显示空闲才会列出该教室。非教学周可查今天已有的真实数据。
- `classrooms` 和 `classroom-forecast` 均可加 `--skip-past` 排除今天北京时间已经结束的节次。正在进行的节次和其它日期照常显示。
- 输出支持人类可读表格与 `--json` 两种格式

## 测试

```bash
cd wts-cli
cargo test
```
