# Where To Study 可视化终端

在终端中浏览北邮个人课表、考试、作业、空教室、班车和重要事件。启动命令为 `where-to-study-tui`。TUI 复用图形客户端的 Rust 核心，无需图形桌面环境。

## 安装

**已发布版**　从 [GitHub Release v0.4.0](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.0) 下载 Linux 压缩包。以下以 x86_64 为例，ARM64 请将 `x86_64` 改为 `aarch64`。

```bash
(
  download_dir="$(mktemp -d)" || exit
  cd "$download_dir" || exit
  curl -fLO https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/where-to-study-tui-linux-x86_64.tar.gz &&
    tar -xzf where-to-study-tui-linux-x86_64.tar.gz &&
    mkdir -p ~/.local/bin &&
    test ! -e ~/.local/bin/where-to-study-tui &&
    test ! -L ~/.local/bin/where-to-study-tui &&
    install -m 0755 where-to-study-tui ~/.local/bin/where-to-study-tui
)
```

安装命令遇到同名文件会停止，避免覆盖已有版本。将 `~/.local/bin` 加入 `PATH`。本文介绍正式版。切周浏览、作业提醒和免登录空教室等功能见 [0.4.1 开发版说明](https://github.com/Nemoyuzx/where_to_study/tree/codex/v0.4.1/wts-tui)。

**源码版**　安装 Rust 1.89+ 及系统 C 构建工具，在仓库根目录执行 `cargo install --path wts-tui --locked`。默认安装到 `~/.cargo/bin`。如已装过预编译包，用 `command -v where-to-study-tui` 确认当前执行的是哪一份。

如需在仓库中直接构建和运行，在仓库根目录执行以下命令。产物默认位于 `wts-tui/target/release/`。

```bash
cargo build --manifest-path wts-tui/Cargo.toml --release --locked
./wts-tui/target/release/where-to-study-tui
```

## 开始使用

```bash
where-to-study-tui
```

程序启动在「概览」。正式版查询个人课表和当天空教室前需保存教务凭据。
要获取个人课表，按 `6` 进入设置，再按 `Enter` 或 `e` 编辑账号和教务密码。用 `Tab` 或方向键切到第三个输入框，可选填独立教学云密码。最后一个输入框按 `Enter` 保存，也可以按 `Esc` 结束编辑后按 `l` 保存。回到课表页按 `r` 获取数据。

## 页面与按键

| 页面 | 内容 |
| --- | --- |
| 概览 | 今日课程和考试、教学周、节假日和快捷键帮助 |
| 课表 | 本周课程网格，今天高亮，底部可浏览考试及待定安排 |
| 空教室 | 西土城和沙河的当天空教室，按教学楼、节次筛选 |
| 日历 | 月历及节假日，标记课程、会议和其它重要事件 |
| 查询 | 班车、重要事件、成绩、考试和课程作业 |
| 设置 | 账号、教务密码、可选教学云密码、颜色主题与本地数据状态 |

状态栏显示北京时间日期、教学周和加载状态。错误与成功提示互斥。

| 页面或场景 | 按键 |
| --- | --- |
| 通用 | `Tab` 切页，`1`–`6` 跳页，`r` 刷新，`q` 退出。设置输入模式下，`q` 可作为普通字符输入 |
| 课表 | `↑↓`、`PgUp/PgDn` 滚动网格下方的考试及待定安排 |
| 日历 | `←→` 切换月份，空格回到今天 |
| 今日空教室 | `←→` 切校区，`↑↓` 选择教学楼，空格切换选中，`PgUp/PgDn` 滚动结果，`a` 全选节次，`c` 清空 |
| 查询 | `←→` 切换班车、事件、成绩、考试和作业，`↑↓`、`PgUp/PgDn` 浏览结果 |
| 成绩 / 考试 / 作业 | `r` 查询，`s` 打开账号设置。成绩页 `t` 切学期，`p` 切最好／首次／全部记录，`a` 查所有学期 |
| 重要事件 | `/` 搜索，`x` 清空，`t` 切类型，`c` 切分类，`p` 切来源，`e` 显示已结束，`v` 仅看收藏，`f` 切换收藏 |
| 设置 | `Enter` 或 `e` 编辑，`Tab` 切换输入框，`Esc` 结束编辑。退出输入后 `l` 保存凭据，`o` 清除凭据，`t` 打开主题编辑器 |

保存教务凭据后，在「空教室」页按 `r` 刷新当天数据。当前源码进入此页时会自动查询选中校区，切回已加载的校区会复用当天结果。用 `←→` 切校区，`↑↓` 选教学楼，空格切换选中。正式版的 `1`–`6` 会跳页，可用 `7`–`9`、`0`、`-`、`=`、`[`、`]` 单独切换第 7–14 节，或按 `a` 查看全部节次。班车和重要事件无需登录。

### 成绩、考试与校园消息

- **成绩**　在「查询 → 成绩」按 `r` 获取学校当前学期和可选学期，默认显示最好成绩。用 `t` 切学期，`p` 切记录类型，`a` 查全部学期。零分、文字成绩和未公布成绩分别显示，绩点只采用学校返回值。最多缓存 12 组学期／记录类型结果，仅在内存保留。
- **考试**　刷新个人课表时同时获取考试，也可在「查询 → 考试」按 `r` 单独查。考试按学校给出的真实日期和时间显示，教学周以外仍可见。时间待定的考试出现在安排中，不占用具体节次。只隐藏实际冲突的单次课程，原始课表保留。刷新失败时只可能复用同账号、同学期的考试记录，并标注旧数据。成功返回空结果时清除旧考试安排。
- **教学周与节假日**　状态栏同时显示可用的教学周信息。月历用「休」标记休假、「班」标记调休上班。节假日查询失败时，2026 年可使用内置数据。
- **班车和重要事件**　班车页显示今日状态和生效时刻表。启动时在后台获取重要事件，首次进入查询页时也会后台加载班车。当次已获取的结果可在子页间切换查看，按 `r` 可主动刷新。公共查询的请求缓存有效期为 5 分钟。重要事件来自 Contest DDL 公开活动及校内竞赛通知，默认隐藏已结束条目并按截止时间升序。月历以「会／事」标记。
- **作业**　在「查询 → 作业」按 `r` 查询教学云课程作业截止时间及学校提供的提交状态。考试和作业结果保留在内存，刷新失败时会提示正在显示此前结果。保存凭据或退出登录会清除这些数据并让旧请求失效。

### 本地课程管理

获取课表后，在概览、课表、日历或设置按 `m`。用 `↑↓` 选课、`←→` 切日期、`PgUp/PgDn` 切周。`x` 删除单次课，`d` 隐藏本学期整门课，`y` 确认，`n` 或 `Esc` 取消。按 `u` 查看本地删除记录，选中后按 `Enter` 恢复。

删除记录保存在凭据目录下的 `course-deletions-<账号作用域>.json`，按账号和学期隔离。课表刷新后会重新应用删除记录。删除只影响本地显示，学校的选课、作业和已导出的日历事件仍在原处。退出登录后新建的账号作用域不会继承旧删除记录。

### 颜色主题

默认参考终端的 `COLORFGBG` 判断浅／深色。可在启动前指定 `WTS_TUI_THEME=light` 或 `WTS_TUI_THEME=dark`。下例演示启动方式。

```bash
WTS_TUI_THEME=dark where-to-study-tui
```

设置页按 `t` 打开主题编辑器。可选择默认青绿、海洋蓝、鸢尾紫、暖琥珀、玫瑰等 10 款预设，也可自定义主色、强调色及选中日期色。颜色用六位 RGB，可带 `#`。`Tab` 或 `↑↓` 切字段，预设字段按 `←→` 切主题，`Ctrl+U` 清空当前颜色。更改会实时预览，`Enter` 保存，`Esc` 取消。按 `F2` 选择默认主题，再按 `Enter` 保存，原自定义颜色仍可保留。

非默认主题会统一调整背景、卡片、输入框、导航和文字。配色保存在凭据目录中的 `theme.json`，与账号数据独立。保存主题不会刷新课表或改变当前月历。配置损坏时回退到可用主题。

## 凭据与隐私

密码输入不回显，使用同一账号时，留空密码框会保留已保存的值。成绩、考试和个人课表使用移动教务密码。教学云使用同一学号，可另设密码，未设置时沿用教务密码。退出设置输入模式后按 `u`，再按 `l` 保存，可清除独立教学云密码。更换账号时须重新输入该账号的密码。

TUI 使用专用本地凭据文件。[CLI](../wts-cli/README.md) 和图形客户端各自保管凭据，TUI 不读取或迁移系统密码库中的记录。Unix 系统使用目录权限 `0700` 和文件权限 `0600`，凭据文件内仍是明文，请勿上传、共享或提交到 Git。在设置页按 `o` 退出登录并清除 TUI 凭据。

| 系统 | 默认凭据文件 |
| --- | --- |
| macOS | `~/Library/Application Support/where-to-study/wts-tui/credentials.json` |
| Linux | `${XDG_CONFIG_HOME:-~/.config}/where-to-study/wts-tui/credentials.json` |
| Windows 源码构建 | `%LOCALAPPDATA%\where-to-study\wts-tui\credentials.json` |

课表、空教室、节假日及私人查询结果由应用在内存中保留。重要事件收藏是单独的本地快照，与 CLI 共用。即使远程条目下线，也可用「仅看收藏」查到该快照。收藏文件在 Linux 默认为 `${XDG_CONFIG_HOME:-~/.config}/where-to-study/favorite-events.json`，macOS 为 `~/Library/Application Support/where-to-study/favorite-events.json`。

班车和重要事件使用项目预置的 HTTPS 地址，请求客户端限制响应大小并拒绝重定向。个人查询通过学校的对应服务使用保存的凭据。

## 测试

在仓库根目录运行以下测试。

```bash
cargo test --manifest-path wts-tui/Cargo.toml --locked
```

## 许可与数据来源

终端界面使用 Ratatui 和 Crossterm。项目采用 [GPL-3.0-only](../LICENSE)。北邮教务与教学云、班车、Contest DDL、节假日等服务及第三方许可见[第三方声明](../THIRD_PARTY_NOTICES.md)、[第三方许可证](../THIRD_PARTY_LICENSES.html)和[隐私政策](../PRIVACY.md)。
