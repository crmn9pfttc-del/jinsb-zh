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

## 让插件持续运行

来自源的插件是脚本。启动后它们驻留在 SpringBoard 本身，或对应的 App 中，不再需要 jinsb：关闭 jinsb 后仍继续运行，直到注销、重新启动或该 App 结束。下次注入会找到它们并继续。「关闭 jinsb 后继续运行」（日志标签页的齿轮，默认开启）可关掉这一点；对此无效的脚本则像其他插件一样在 jinsb 中运行。

jinsb 自带的插件中，2nd、NetHUD（顶部那行）、ClipLog、RealActionButton 和 Themes 也是如此。Cylinder 的效果也会保留到注销为止。其余插件在 jinsb 内运行：没有额外设置时，关闭 jinsb 就会停止。所有插件都不会在注销后保留。还有三个开关用于此，默认都关闭：

| 开关 | 功能 |
|---|---|
| 让插件持续运行 | 在 App 切换器中划掉 jinsb 只是移除它的卡片：它仍在后台运行。若 jinsb 还是结束了，以及注销之后，它会在后台回来并再次注入 |
| iPhone 重新启动后也如此 | 重新启动后同样如此，iPhone 解锁后执行 |
| 有插件的 App 不能被划掉 | 在「应用」标签页中选过的 App 会保留其插件，直到它因其他原因结束 |

- 需要为 jinsb 开启「后台 App 刷新」（设置 > 通用）；低电量模式可能会关掉它。
- jinsb 结束后回来约需十几秒，注销后约需半分钟，最坏几分钟。在 jinsb 中运行的插件在此期间关闭；其余插件只在注销后关闭。
- 每次启动都是一次完整注入，风险与点「注入」相同。启动中或启动后一分钟内崩溃、没有一小时安静间隔的四次此类启动之后、以及一小时内第二次重新启动 iPhone 之后，jinsb 会等你手动处理。
- 在 jinsb 中注销是关掉插件的方法：它们会保持关闭，直到下次注入。
- App 被关闭后，其插件不会重新启动。请在「应用」标签页中操作。

工作原理见 `jinsb/resident.js`、`jinsb/Resident.m` 和 `jinsb/KeepRunning.m` 顶部。

## 编译

    TEAM=<team id> BID=<bundle id> ./build.sh
    tools/make_stay.py                                                      # before a build in Xcode: jinsb/stay.json (build.sh does it)
    tools/make_fat.sh build/Build/Products/Debug-iphoneos/jinsb.app out     # one app for every device

注：CI 构建的是未签名 IPA，安装前需自行签名（并保留 arm64e）。

## 许可证

terminus 采用 GPL-3.0。其第三方组件和插件源码保留各自的许可证。`jinsb/Cylinder` 来自 [ios-cylinder](https://github.com/vishalvinjapuri/ios-cylinder)（AGPL-3.0），包含 Lua（MIT）以及 Cylinder 与 Cylinder Reborn 的特效脚本（MIT）；许可证文本在该文件夹中。
