# jinsb

适用于 iOS 27.0 - 27.2.1，以及 27.0 beta 3 到 27.2 的各 beta 版。

**不能在 LiveContainer 中运行**（它会把 App 转成 arm64）。请直接安装 IPA，并使用能保留 arm64e 的签名工具签名。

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
| Dock5 | Dock 栏放五个图标；仅限 iPhone Duo |
| DuoMirror | 为左手使用而设：Dock 栏移到左边缘，并支持便捷访问（Reachability）；仅限 iPhone Duo |
| Cylinder | 主屏幕翻页特效 |
| RealActionButton | 操作按钮按一下、按两下分别执行你选择的操作；长按仍按 iOS 中的设置 |
| ClipLog | 已复制文字和图片的历史记录，在键盘上向上滑动打开 |
| Themes | SnowBoard / Anemone 格式的图标主题，放在「文件」App 的 jinsb/Themes 中 |
| Fonts | 为 SpringBoard 换一个字体：可用 iOS 自带的，也可用「文件」App 中 jinsb/Fonts 里的自备字体 |
| KeyboardStyle | 在所有 App 中使用黑色键盘，或在按键后显示图片/颜色；图片放在「文件」App 的 jinsb/Keyboard 中 |

## 内置软件源中的插件

| 插件 | 功能 |
|---|---|
| ClearDock | 移除浮动 Dock 栏后面的玻璃效果（iPhone Duo、iPad） |
| LabelFade | 淡化或隐藏图标下方的名称 |
| NoPageDots | 隐藏页面指示点 |

## 面向 App 的插件

在「应用」标签页中选择 App，再点「注入（Inject）」。效果持续到该 App 被关闭为止。

| 插件 | 功能 |
|---|---|
| Facebook Plus Lite | 帖子和 Reels 无广告，匿名查看快拍，隐藏标签页 |
| YouTube Lite | 无广告，支持后台播放 |
| X Lite | 无推广帖子 |
| TikTok Lite | 「为你推荐」无广告 |

自建软件源：见 `source_template/`。

## 编译

    TEAM=<team id> BID=<bundle id> ./build.sh
    tools/make_fat.sh build/Build/Products/Debug-iphoneos/jinsb.app out     # 一个适用于所有设备的 App

注：CI 构建的是未签名 IPA，安装前需自行签名（并保留 arm64e）。

## 许可证

terminus 采用 GPL-3.0。其第三方组件和插件源码保留各自的许可证。`jinsb/Cylinder` 来自 [ios-cylinder](https://github.com/vishalvinjapuri/ios-cylinder)（AGPL-3.0），包含 Lua（MIT）以及 Cylinder 与 Cylinder Reborn 的特效脚本（MIT）；许可证文本在该文件夹中。
