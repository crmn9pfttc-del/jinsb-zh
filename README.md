# jinsb

适用于 iOS 27.0 - 27.2.1。

<img src="docs/duo_home.jpg" width="320" alt="iPhone Duo 主屏幕，启用了 Atria、NetHUD 和 2nd">

![iPhone Duo 上的状态栏组合](docs/duo_cluster.png)

![iPad 上的 MilkyWay](docs/milkyway_ipad.jpg)

![iPad 上的 NetHUD](docs/nethud_ipad_zoom.png)

## 内置插件

| 插件 | 功能 |
|---|---|
| NetHUD | 在状态栏显示上传和下载速度 |
| 2nd | 在状态栏时钟下方显示日期 |
| MilkyWay | 以浮动窗口打开 App，在 App 切换器中长按即可 |
| Atria | 主屏幕布局；默认关闭 |
| Dock5 | iPhone Duo 的 Dock 栏放五个图标 |
| DuoMirror | 为左手使用 iPhone Duo 而设：Dock 栏移到左边缘，并支持便捷访问 |
| Cylinder | 主屏幕翻页特效 |

## 内置软件源中的插件

| 插件 | 功能 |
|---|---|
| ClearDock | 移除 Dock 栏后面的玻璃效果 |
| LabelFade | 淡化或隐藏图标下方的名称 |
| NoPageDots | 隐藏页面指示点 |

自建软件源：见 `source_template/`。

## 选择应用注入与 .deb 插件（实验性）

底部新增「应用」标签页：

- **选哪个注入哪个**：列表拉取手机已安装的 App（名称、Bundle ID、图标），可搜索；点选一个设为注入目标，再点一次切回桌面 SpringBoard。注入前先打开目标 App 让它在后台运行，再到日志页点「注入」；目标进程靠进程名匹配，没在运行会注入失败并在日志里说明。
- **导入 .deb 插件**：点右上角「导入 .deb」可多选导入。支持未压缩和 gzip 压缩的 .deb；xz/bz2/zst 压缩的会明确报错，请先在电脑上转成 gzip。只提取 `Library/MobileSubstrate/DynamicLibraries/` 下的 dylib 与 Filter plist，存放在 App 容器 `Documents/DebPlugins/<包名>/`。
- **多个插件与移除**：每个 .deb 有独立开关，按当前目标 App 分组保存，可多个同时启用；左滑一行、确认后即可移除该插件（文件和开关记录一并删除）。

限制（如实说明）：.deb 的 dylib 真正执行是**实验性**的。注入时 jinsb 会通过远程调用通道在目标进程里尝试 `dlopen` 已启用的 dylib，但 dylib 位于 jinsb 自己的容器里，目标 App 的沙盒大概率读不到这个路径，代码签名/库校验也可能拒绝加载；失败时日志会写明 `dlerror` 原因。也就是说，选目标、导入、开关、移除都可用，但 .deb 插件能否真正在目标 App 里跑起来不保证——要稳定执行，还需要把 dylib 放到目标能读到的位置并解决签名校验，这超出了当前实现。内置桌面插件与软件源脚本插件不受影响。

## 编译

    TEAM=<team id> BID=<bundle id> ./build.sh

## 用 GitHub Actions 打包 IPA

仓库带有工作流 `.github/workflows/build-ipa.yml`：把本仓库推到你自己的 GitHub 后，推送到 `main` 分支或在 Actions 页面手动运行（Run workflow），就会在 macOS runner 上构建并产出 `jinsb-zh-unsigned.ipa`，在该次运行的 Artifacts 中下载。

Atria 和 MilkyWay 在主屏幕内的编辑器界面也已汉化；GitHub 打包时工作流会自动克隆 Theos，并用 `tools/add_tweak.sh` 从 `tweak_sources/` 重新生成这两个插件的汇编（`jinsb/Tweaks/Atria`、`jinsb/Tweaks/MilkyWay`），这一步失败会让整个构建报错，不会悄悄用回英文版。本地用 Xcode 编译时若想用上汉化编辑器，也需先装好 Theos 并手动运行同样的两条命令。

注意：这是**未签名 IPA**，不能直接安装。下载后需用 AltStore、SideStore、Sideloadly 等工具，用你自己的 Apple ID 签名后安装到设备上。用免费 Apple ID 签名的 App 7 天后过期，需要重新签名安装（AltStore/SideStore 可自动续签）。

## 许可证

terminus 采用 GPL-3.0。其第三方组件和插件源码保留各自的许可证。`jinsb/Cylinder` 来自 [ios-cylinder](https://github.com/vishalvinjapuri/ios-cylinder)（AGPL-3.0），包含 Lua（MIT）以及 Cylinder 与 Cylinder Reborn 的特效脚本（MIT）；许可证文本在该文件夹中。
