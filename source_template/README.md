# 为 jinsb 自建软件源

软件源就是放在网页服务器上的一个文件夹。用这个模板来构建：

    cp -r source_template my_source          # 然后编辑 source.json 和 tweaks/
    tools/make_source.py my_source -o public
    # 把 "public" 文件夹放到网页服务器上（GitHub Pages 也可以），再在 App 的「软件源」标签页中添加它的地址

`tweaks/` 中的每个文件夹是一个插件：`package.json`（App 中显示的内容，以及插件的设置）、`tweak.js`
（插件本体）和可选的 `icon.png`。`source.json` 和 `icon.png` 描述软件源本身。

发布前想先试一下脚本，可以用启动参数 `inject cmd` 打开 App，再往它的 `Documents/rl_cmd.txt` 里写一行
`js <code>`；结果会出现在日志中。

## tweak.js

插件用 JavaScript 编写。它在 SpringBoard 中运行，操作 SpringBoard 的对象：jinsb 在那里启动它，关闭 jinsb 后它仍继续运行，直到下次注销。（若设置中关掉了「关闭 jinsb 后继续运行」，或该方式无效，jinsb 会自己运行它并转发每次调用。脚本无需关心是哪种情况。）

| | |
|---|---|
| `cls("Name")` | SpringBoard 的一个类，没有则为 `null` |
| `obj.setAlpha_(0.5)` | 发送一条消息；`_` 代表 `:`（`setFrame_`、`insertSubview_atIndex_`），名称本身的下划线会保留（`sbh_removeGlass()`）。`obj.call("setAlpha:", 0.5)` 效果相同 |
| `views("Name")` | SpringBoard 窗口中该类的所有视图 |
| `hook("Name", "selector:", (self, orig, ...args) => {})` | 替换一个方法；类方法用 `"+Name"`。方法有返回值时要返回一个值 |
| `after(seconds, fn)`、`every(seconds, fn)` | 定时器；`every` 返回一个可停止它的函数 |
| `pref("key")`、`onPrefs(fn)` | `package.json` 中的设置，以及设置变化时的回调 |
| `setPref("key", value)` | 修改一个设置，就像用户自己改的一样（也会调用 `onPrefs`） |
| `onSwitch(on => {})` | 插件在 App 中被打开或关闭：撤销你做的修改，或重新应用 |
| `whenGone(obj, "setHidden:", 0)` | App 消失时 SpringBoard 会自己发送的一条消息（整数参数）。只在 jinsb 运行脚本时重要：驻留在 SpringBoard 中的脚本会保留 |
| `traffic()` | `[received, sent]`：设备启动以来经 Wi-Fi、移动数据和线缆传输的字节数 |
| `post("name")` | 发送 Darwin 通知（`notify_post`） |
| `log(...)` | 在 App 日志中写一行 |
| `device` | `{ model, system, width, height, scale, duo }` |

值：字符串、数字、布尔值、数组和字典会双向复制。其他对象留在 SpringBoard 中，你持有的是引用。结构体是其数字组成的扁平数组：`CGRect` 是
`[x, y, width, height]`，`CGPoint` 是 `[x, y]`，`UIEdgeInsets` 是 `[top, left, bottom, right]`。

限制：hook 在 SpringBoard 于其主线程调用该方法时运行，耗时约一毫秒，所以不要 hook 每秒运行数千次的方法。消息抛出的异常只有在脚本驻留在 SpringBoard 中时才能用 `try`/`catch` 捕获；其他情况下它会结束 SpringBoard。脚本无法把 block 传给 SpringBoard。
一个方法最多可有 8 个整数参数和 8 个浮点参数。插件关闭时，它的 hook 仍保留，但只是把调用原样转发。

## 面向 App 的插件

在 `package.json` 中加入 `"app": "<bundle id>"`，例如 `"app": "com.facebook.Facebook"`。这样插件会在该
App 中运行，而不是 SpringBoard：它会列在「应用」标签页中，由用户选择 App 后点「注入（Inject）」。上文的一切
同样适用于该 App 的对象。效果持续到该 App 被关闭为止。完整示例见
[FacebookPlusLite](../source/tweaks/FacebookPlusLite)。

`always("Name", "selector:", 0)` 让一个方法什么都不做并返回 0 / `NO` / `nil`，传 `1` 则返回 1 / `YES`。它在
每个线程上都有效且几乎没有开销，所以不需要做判断时优先用它。它返回一个函数：`turn(false)` 恢复原方法，
`turn(true)` 再次替换。`hook` 只在主线程被调用；其他线程上运行的是原方法。

`filter("Name", "selector:", 0, "condition")` 在原方法运行前，只保留数组参数（0 表示第一个参数）中满足
条件的项，条件是 `NSPredicate` 格式。它在每个线程上都有效，并像 `always` 一样返回 `turn(on)`。如果条件
向某一项索取它没有的东西，App 会退出，所以要先确认项的类型：
`NOT (SELF.description BEGINSWITH "<Post:") OR SELF.sponsor == nil`。该参数必须是数组。

想在 App 里探查，可以用 `inject cmd` 启动 jinsb，再往 `Documents/rl_cmd.txt` 写这些行：
`apps`（各 bundle id）、`enter <bundle id>`、`app <code>`（在该 App 中运行 JavaScript）、`apphooks`（每个
hook 的调用次数和耗时）。`cls("Name")._shortMethodDescription()` 列出一个类的方法，`obj._ivarDescription()`
列出它的变量。

## package.json

`id`（字母、数字、`.`、`-`、`_`；永不改变）、`name`、`version`，以及可选的 `author`、
`description`、`section`、`prefs` 和 `only`：`"duo"` 表示专为 iPhone Duo 制作的插件，`"bar"` 表示为其他所有
设备制作的插件（App 只在相应设备上提供它；不写 `only` 则适用于全部设备）。脚本中可用 `device.duo`
判断运行在哪种设备上。一项设置是 `{ "key", "title", "kind", "default" }`，其中 `kind` 是
`switch`、`slider`（`min`、`max`、`step`）、`text`、`choice`（`options`）、`note`（只有 `title`）之一。
