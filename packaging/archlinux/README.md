# Arch Linux x86_64 发布包

用户安装步骤见 [README](../../README.md#arch-linux)。正式包名为 `where-to-study`，可执行文件为 `/usr/bin/where-to-study`。[社区维护的开发版](https://github.com/86zZh/where-to-study-arch) 跟踪上游 main，包名为 `where-to-study-git`。两者不能同时安装。

## 构建与检查

在有 Docker、Git、jq 和 sha256sum 的 x86_64 Linux 主机上检出待发布提交，然后运行

```sh
./scripts/archlinux-package.sh
```

脚本只打包 Git HEAD 中的文件。它把源码归档的 SHA-256 和 package.json 中的版本写入临时 PKGBUILD，用普通用户运行 makepkg，再在新的 Arch 容器里用 pacman 安装。检查涵盖软件包版本、ELF 架构、动态库、桌面入口、图标、许可文件和 HTTPS 接口。生成的包和校验文件位于 `release-artifacts/`。更新容器摘要后应重新做完整安装测试。

## 发布

[Build Linux](../../.github/workflows/build-linux.yml) 在源码变更、版本标签和手动运行时生成独立构件 `where-to-study-archlinux-x86_64`。主仓正式 Release 发布时，工作流使用标签对应的提交构建并验证 [GitHub 来源证明](../../docs/code-signing.md)，随后仅上传 `.pkg.tar.zst`。预发布、拉取请求和测试仓库没有此上传步骤。遇到同名附件，先核对现有摘要，保留已发布的文件。

若主仓 Actions 不可用，或发布工具没有触发 Release 事件，可从已授权的测试仓库手动运行同一工作流。将测试分支快进到正式标签指向的提交，用 GitHub CLI 核对该次运行的 headSha、Arch 任务成功状态和构件摘要。在维护者本机使用新的空目录解压并核对校验文件及包内 `.PKGINFO`，确认版本和架构匹配。经核准后从本机将这个包添加到同一版本 Release，在 GitHub 复核文件的 SHA-256 与大小。不要把主仓的写入凭据配置到测试仓库，也不要把分支构建标为标签来源证明已验证。
