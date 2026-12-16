# Where To Study

给北京邮电大学同学用的非官方校园工具。查西土城和沙河的空教室、看课表和作业截止时间，也能查班车和校园活动。

[在线使用](https://where-to-study.cn/) · [下载正式版](https://github.com/Nemoyuzx/where_to_study/releases/latest) · [反馈问题](https://github.com/Nemoyuzx/where_to_study/issues) · [隐私说明](./PRIVACY.md)

## 下载

以下下载对应 [v0.4.0 正式版](https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.0)。[0.4.1 开发分支](https://github.com/Nemoyuzx/where_to_study/tree/codex/v0.4.1) 支持免登录查空教室、教学日空教室推测和校园服务时间。[0.4.1.1 Beta](https://github.com/Nemoyuzx/where_to_study/tree/codex/v0.4.1.1-beta) 还支持课表分享。

| 平台 | 安装包 |
| --- | --- |
| Windows x64 | [安装程序](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-windows-x64-setup.exe) |
| macOS 13+ | [Universal DMG](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-native-macos-universal.dmg) |
| Android | [Universal APK](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-native-android-universal.apk) |
| Ubuntu/Debian Linux | [x86_64 DEB](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-linux-x86_64.deb) · [aarch64 DEB](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-linux-aarch64.deb) |
| 其他 Linux | [x86_64 AppImage](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-linux-x86_64.AppImage) · [aarch64 AppImage](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.0/Where-To-Study-v0.4.0-linux-aarch64.AppImage) |
| iPhone、iPad | [TestFlight 邀请](https://testflight.apple.com/join/yuzpAtDJ) |
| HarmonyOS NEXT | 在华为应用市场搜索 Where To Study，以商店可用版本为准 |
| Linux 终端 | [交互界面 TUI](./wts-tui/README.md) · [命令行 CLI](./wts-cli/README.md) |

Intel 和 AMD 64 位设备选 `x86_64`，ARM 64 位设备选 `aarch64`。GitHub 的 Windows 安装包未签名，macOS DMG 未经 Apple 公证。安装前请查看[文件验证说明](./docs/code-signing.md)。

## 常用功能

| 想做什么 | 在哪里操作 |
| --- | --- |
| 找自习室 | 在「设置」保存移动教务账号，再到「空教室」选择校区、教学楼和节次，查看当天的空闲教室。 |
| 查班车和活动 | 在「查询」选择班车或重要事件。公开信息无需登录，临时调整以学校通知为准。 |
| 查看个人课表 | 在「设置」保存移动教务账号并刷新。在教学日历查看课程、考试和截止时间。可[隐藏并恢复课程](./docs/course-management-v0.2.9.md)，只影响本机。 |
| 看成绩与考试 | 在「课程」查看成绩、考试时间和地点。时间待定的考试请以教务通知为准。 |
| 跟进作业 | 在「课程」展开教学云课程，查看作业和截止时间。国际学院同学可另行连接 [QMplus](./docs/qmplus-integration.md) 查看 EBU、BBC 课程与已发布的作业、测验。 |
| 记录重要日期 | 收藏活动，或订阅符合[自定义日程规范](./docs/custom-schedule-api.md)的公开 HTTPS 地址。部分平台还提供课程提醒、系统日历和小组件。 |

## 数据和账号

- **移动教务**　正式版查询个人课表、空教室、成绩和考试需要教务账号。请在客户端内填写凭据。
- **个人数据**　教学云可单独设置密码，未设置时使用教务密码。QMplus 有独立的官方登录会话，验证步骤由本人完成。缓存会保留上次采集时间，离线查看时请留意数据时效。
- **时间和来源**　日期和时间按北京时间显示。班车根据学校后勤通知整理。活动参考 [Contest DDL](https://nemoyuzx.github.io/contest-ddl/) 和校内通知，节假日参考 [holiday-calendar](https://github.com/cg-zhou/holiday-calendar)，天气、黄历参考 [UAPI](https://uapis.cn/) 和 [Timeless](https://api.timelessq.com/)。

## 终端与 MCP

[交互式 TUI](./wts-tui/README.md) 适合在终端中浏览课表和月历。[CLI](./wts-cli/README.md) 支持 JSON 输出，便于脚本调用。CLI、TUI 和图形客户端分别保存凭据。

[MCP 服务](https://github.com/Nemoyuzx/WTS-bupt-unOfficial-mcp) 提供只读校园和教务查询。部分扩展工具需要 0.4.1 开发分支的 CLI，具体见 MCP 项目说明。

## 本地开发

安装 Node.js、Rust 和 Tauri 所需的系统依赖后，在仓库根目录运行

```sh
npm ci
npm test
npm run tauri:dev
```

原生客户端构建说明见 [Apple](./native/apple/README.md)、[Android](./native/android/README.md) 和 [HarmonyOS](./native/harmony/README.md)。贡献前请阅读[贡献指南](./CONTRIBUTING.md)。

## 反馈与致谢

可提交 [Issue](https://github.com/Nemoyuzx/where_to_study/issues) 或加入 [QQ 交流群 873443704](./docs/assets/feedback-qq-group.jpg)。请先遮住个人信息，不要公开密码、令牌或完整课表。安全问题请按[安全报告流程](./SECURITY.md)反馈。

感谢 [bupt-api-collected](https://github.com/Yokumii/bupt-api-collected)、[open-empty-classroom](https://github.com/heimaolala/open-empty-classroom)、[EmptyClassroom](https://github.com/Jraaay/EmptyClassroom) 和 [YouXam/ucloud](https://github.com/YouXam/ucloud) 提供的接口资料和实现参考。

本项目采用 [GPL-3.0-only](./LICENSE)。另见[第三方声明](./THIRD_PARTY_NOTICES.md)与[第三方许可](./THIRD_PARTY_LICENSES.html)。
