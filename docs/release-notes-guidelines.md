# 更新说明写法

之后每次更新说明按平台分别列出，不将不同客户端的改动堆成一个列表。

固定顺序建议：iOS/iPadOS、macOS、Android、HarmonyOS、Windows、Linux（Debian、AppImage、Arch Linux）、CLI/TUI。

每节写本平台的实际改动、版本／构建号、安装包／渠道状态和未完成边界。源码完成、编译成功、上传成功、可安装及审核通过是不同状态；未完成安装包不能用旧文件替代。

仅移动端或桌面端的特性不得扩写成全平台。共享功能在相关平台各自简要说明，依赖／许可证放工程节。中英说明保持相同分组；测试夹具、计划中功能及既有布局不能写成本轮已发布的新功能。

Linux 发布时同时核对 x86_64 的 `where-to-study-<版本>-1-x86_64.pkg.tar.zst` 和两个架构的 DEB、AppImage。Arch 包的[构建与发布流程](../packaging/archlinux/README.md)包含主仓 Actions 不可用时的处理方式。
