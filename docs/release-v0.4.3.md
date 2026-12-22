# Where To Study v0.4.3

0.4.3 将原生应用里的「服务时间」改为和官网一样的彩色时间轴。绿色表示分餐供应，蓝色表示连续开放，斜纹表示自助时段。竖线标出查询时刻，条下保留每段的起止时间，页面底部的「查看官网」统一为带外链图标的圆角按钮。开放情况按常规时段估算，临时调整以现场和学校通知为准。

## iOS / iPadOS

- 0.4.3（127）支持按日期查看食堂、商铺和场馆的开放时段。当前时段加深显示，待确认时显示灰色参考时段。
- 分类和时间可在窄屏上换行。横屏、分屏及大字号下会按可用宽度调整刻度。

## macOS

- 0.4.3（127）在同一时间尺度下展示各地点的开放时段，窗口缩放时自动调整刻度。提供支持 Apple 芯片与 Intel 的通用 DMG。

## Android

- 0.4.3（74）支持彩色时间轴和大字号换行。所有匹配地点均待确认时，暂时停用「仅看开放」，保留可查的常规时段。

## HarmonyOS

- 0.4.3（1002053）支持手机及宽屏时间轴，补上图书馆分类。切换日期和分类时，状态文字与时间轴同步更新。

## Windows / Linux / CLI / TUI

- 版本同步至 0.4.3。Windows 和 Linux 保留原有时间轴，命令行与终端界面保留文字时段查询。
- Arch Linux x86_64 可[下载 0.4.3 安装包](https://github.com/Nemoyuzx/where_to_study/releases/download/v0.4.3/where-to-study-0.4.3-1-x86_64.pkg.tar.zst)，在下载目录执行 `sudo pacman -U ./where-to-study-0.4.3-1-x86_64.pkg.tar.zst`。也可按[社区 PKGBUILD 安装指南](https://github.com/Nemoyuzx/where_to_study#arch-linux)从 `main` 构建。
