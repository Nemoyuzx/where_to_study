# Where To Study 可视化终端

在终端中浏览北邮个人课表、考试、作业、空教室、班车和校园服务。启动命令为 `where-to-study-tui`。

## 安装

**已发布版**：从 [GitHub Release v0.4.0](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.0) 下载 Linux 压缩包。以下以 x86_64 为例，ARM64 请将 `x86_64` 改为 `aarch64`。

```bash
mkdir -p ~/.local/bin
curl -fLO https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/where-to-study-tui-linux-x86_64.tar.gz
tar -xzf where-to-study-tui-linux-x86_64.tar.gz
install -m 0755 where-to-study-tui ~/.local/bin/
```

将 `~/.local/bin` 加入 `PATH`。已发布的 v0.4.0 查询当天空教室需要登录。下文的免登录空教室、服务时间、指定日期空教室、教学云同步、天气黄历、QMplus 离线面板和自定义日程对应当前源码版本。

**源码版**：安装 Rust 1.89+ 及系统 C 构建工具，在仓库根目录执行 `cargo install --path wts-tui --locked`。默认安装到 `~/.cargo/bin`。如已装过预编译包，用 `command -v where-to-study-tui` 确认当前执行的是哪一份。

## 页面与按键

| 页面或场景 | 按键 |
| --- | --- |
| 通用 | `Tab` / `Shift+Tab` 切页，`Alt+1`–`Alt+6` 跳页，`r` 刷新，`q` 退出 |
| 概览 | `↑↓`、`PgUp/PgDn` 浏览今日作业 |
| 课表 | `←→` 切周，`空格` 回本周，`[` / `]` 选星期，`↑↓`、`PgUp/PgDn` 选节次。窄屏显示所选日。按 `Enter` 查看该节完整排课，`a` 查看这一周作业与考试，`Esc` 返回课表格 |
| 日历 | `←→` 切月，`空格` 回到今天，`↑↓`、`PgUp/PgDn` 浏览，`u` 手动刷新当月自定义日程 |
| 今日空教室 | `←→` 切校区，`↑↓` 选择教学楼，`空格` 切换选中，`PgUp/PgDn` 滚动结果 |
| 今日空教室节次 | `1`–`9`、`0`、`-`、`=`、`[`、`]` 对应第 1–14 节，`a` 全选，`c` 清空，`p` 排除已过节次，`f` 按本地个人课表排除忙碌节次 |
| 查询 | `←→` 切换班车、事件、成绩、考试、作业、服务时间、教室，`↑↓` 浏览结果 |
| 成绩 / 考试 / 作业 | `r` 查询，`s` 打开账号设置。成绩页 `t` 切学期，`p` 切最好／首次／全部记录，`a` 查所有学期 |
| 重要事件 | `/` 搜索，`x` 清空，`t` 切类型，`c` 切分类，`p` 切来源，`e` 显示已结束，`v` 仅看收藏，`f` 切换收藏 |
| 服务时间 / 指定日期空教室 | `c` 切校区，`[` / `]` 选日期，`/` 搜索，`x` 清空。服务时间用 `t` 改北京时间、`o` 仅看参考开放。教室用 `t` / `T` 切节次、`p` 切换排除当天已过节次 |
| 天气与黄历 | `w` 打开，`←→` 切换校园天气，`r` 刷新，`Esc` 返回 |
| QMplus 离线快照 | `b` 打开，`o` 切换是否显示其它学期，`↑↓` 或 `PgUp/PgDn` 浏览，`Esc` 返回 |
| 设置 | `Enter` 或 `e` 编辑，`Tab` 切换输入框，`Esc` 结束编辑。退出输入后 `l` 保存凭据，`o` 清除凭据，`t` 打开主题编辑器 |

空教室页的数字键用于节次。其它主页面也可以按 `1`–`6` 跳页。今天的空教室免登录，保存教务凭据后优先查学校接口，失败回退至 Where To Study 公共服务。指定日期的查询会标出真实数据与推测。只有当前日期和目标日期在同一学期教学周内，才可查未来最多 7 天的推测。

### 教学云课程与作业

保存账号后，到「查询 → 作业」按 `r` 首次同步。按 `c` 在本学期教学云课程和作业之间切换。今日概览、周课表和月历显示作业截止时间，月历用「作」标记。发现新作业时，状态栏提示，作业页按 `n` 标为已读。

首次主动查询后，教学云在本次 TUI 运行期间每 15 分钟同步一次。未来 24 小时内有未提交作业时缩短至 10 分钟。作业页按 `a` 切换自动刷新。更新失败时保留上次课程和截止时间、标注上次成功时间，提交状态标记为待更新。认证未完成时暂停自动刷新，处理后按 `r` 重试。

### 自定义日程

启动前将 `WTS_CUSTOM_SCHEDULE_URL` 设为公开可访问、不含凭据的 HTTPS JSON 日程源。进入日历后按 `u` 获取所选月份的条目。月历用「自」标记，窄窗口显示 `*`，下方可浏览明细。数据格式见[自定义日程接口](../docs/custom-schedule-api.md)。

### QMplus 离线快照

在 Tauri 客户端的「课程」页同步后，选择「导出 QMplus 快照」。下载 JSON 文件，或用「查看 JSON」全选复制并以 UTF-8 保存。文件含课程和作业明文，请存放在仅自己可读的目录。每次需要新数据时重新导出，离线快照不显示提交状态。

```bash
WTS_QMPLUS_SNAPSHOT="$HOME/.config/where-to-study/qmplus.json" where-to-study-tui
```

将路径换成你有权查看的 QMplus JSON 业务快照（版本 1、不超过 512 KiB 的普通文件）。面板显示采集时间，默认列出本学期及学期未确认的 EBU/BBC 课程与已发布的作业、测验。TUI 只读取快照，不登录 QMplus 或生成快照。

### 课程管理与主题

- 在概览、课表、日历或设置按 `m` 打开课程管理。用 `↑↓` 选课、`←→` 切日期、`PgUp/PgDn` 切周。`x` 删除单次课，`d` 隐藏本学期整门课，`y` 确认。`u` 查看本地删除记录，选中后按 `Enter` 恢复。操作只修改本地课表。
- 用 `WTS_TUI_THEME=light` 或 `WTS_TUI_THEME=dark` 选择浅色或深色。设置页按 `t` 编辑预设及主色、强调色、选中日期色。`Tab` 切字段，`←→` 切预设，`Ctrl+U` 清空当前颜色，`F2` 选择默认主题，`Enter` 保存，`Esc` 取消。主题保存到凭据目录的 `theme.json`。

## 凭据与隐私

在设置页保存账号和教务密码后，回课表页按 `r` 获取个人课表。密码输入不回显，同账号留空可保留已保存密码。教学云密码可独立填写，未设置时沿用教务密码。在设置页退出输入模式后按 `u`，再按 `l` 保存，可清除独立教学云密码。

TUI 与 CLI、图形客户端分别保存凭据。默认文件如下，Unix 权限为目录 `0700`、文件 `0600`。凭据仍是明文，请勿上传、共享或提交到 Git。退出登录会删除 TUI 的凭据文件。

- macOS：`~/Library/Application Support/where-to-study/wts-tui/credentials.json`
- Linux：`${XDG_CONFIG_HOME:-~/.config}/where-to-study/wts-tui/credentials.json`

## 许可与数据来源

终端界面使用 Ratatui 和 Crossterm。项目采用 [GPL-3.0-only](../LICENSE)。北邮教务与教学云、班车、Contest DDL、节假日、天气与黄历等服务及第三方许可见[第三方声明](../THIRD_PARTY_NOTICES.md)、[第三方许可证](../THIRD_PARTY_LICENSES.html)和[隐私政策](../PRIVACY.md)。
