<div align="center">
<img src="docs/icon.png" width="128" alt="Sunmao">

# Sunmao 榫卯

**一个小巧的 app，装下 Mac 上所有的小工具。**<br>
系统权限只授权一次，剩下的交给插件：自己写，或者让 AI 写。

<a href="https://github.com/shinyypig/Sunmao/releases"><img src="https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-macOS_%E7%89%88-447a72?style=for-the-badge&logo=apple&logoColor=white" alt="下载 macOS 版"></a>

<img src="https://img.shields.io/badge/macOS-26%2B-447a72?style=flat-square" alt="macOS: 26+">
<img src="https://img.shields.io/badge/Swift-6.2%2B-f05138?style=flat-square" alt="Swift: 6.2+">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2f4550?style=flat-square" alt="MIT"></a>

[English](README.md) · 简体中文

</div>

![剪贴板卡片和插件面板](docs/images/zh/hero.jpg)

截图、剪贴板历史、窗口贴边、触控板模拟中键……这些小功能通常各是一个 app，各占一个菜单栏图标，各要一遍权限。在 Sunmao 里，它们都是插件：一个文件夹，几十行 JavaScript，看得懂、改得动，也可以用一句话让 AI 写出来。

名字取自榫卯：不用钉子，靠形状咬合。

> [!NOTE]
> 目前是早期预览版，难免有不完善的地方，欢迎反馈。

## 特点

- **权限只给一次**：辅助功能和屏幕录制授权给 Sunmao，而不是十几个 app。
- **每个插件由你决定**：插件要列出需要什么、能访问哪些网站。以后想要更多权限，得先经你同意。
- **为 AI 而设计**：全部接口都在[一份类型定义](docs/sunmao.d.ts)里，运行前还能用脚本检查错误。
- **立即生效**：保存文件，插件就重新加载，不用编译。
- **原生、轻量**：Swift、AppKit 和 SwiftUI，没有第三方依赖。开着四个插件，空闲时实测约占 25 MB 内存，几乎不耗 CPU。
- **简体中文和英文**，浅色和深色。

## 看看插件

### 剪贴板历史

按 <kbd>⇧</kbd><kbd>⌘</kbd><kbd>V</kbd> 打开。图片里的文字也能搜到，识别全程在本机完成。

![剪贴板历史卡片](docs/images/zh/shelf.jpg)

### 窗口贴边

在标题栏上双指滑动，会先显示窗口要去的位置，松手后才移动。

![把窗口滑到左半屏，再最大化](docs/images/zh/snap.gif)

### 截图

按 <kbd>⇧</kbd><kbd>⌘</kbd><kbd>2</kbd>，双击窗口直接复制，单击则可以先批注。

<img src="docs/images/zh/editor.jpg" width="720" alt="在截图上批注">

### 全部插件

| 插件 | 功能 | 安装时填写 |
| --- | --- | --- |
| **剪贴板历史** | 复制过的文字、图片和文件，以卡片展示，可搜索 | [`shinyypig/sunmao-plugin-clipboard-history`](https://github.com/shinyypig/sunmao-plugin-clipboard-history) |
| **截图** | 截取窗口或区域，批注后保存或复制 | [`shinyypig/sunmao-plugin-screenshot`](https://github.com/shinyypig/sunmao-plugin-screenshot) |
| **窗口贴边** | 在标题栏上滑动，让窗口贴边、最大化或最小化 | [`shinyypig/sunmao-plugin-window-snap`](https://github.com/shinyypig/sunmao-plugin-window-snap) |
| **中键点击** | 三指轻点当作鼠标中键 | [`shinyypig/sunmao-plugin-middle-click`](https://github.com/shinyypig/sunmao-plugin-middle-click) |
| **自动切换输入法** | 换 app 时自动切换中英文输入法 | [`shinyypig/sunmao-plugin-auto-input`](https://github.com/shinyypig/sunmao-plugin-auto-input) |
| **一键入会** | 复制腾讯会议、飞书或 Zoom 邀请，点一下就加入 | [`shinyypig/sunmao-plugin-join-meeting`](https://github.com/shinyypig/sunmao-plugin-join-meeting) |
| **索尼 WH-1000XM6** | 在菜单栏查看耳机电量，切换降噪和均衡器 | [`shinyypig/sunmao-plugin-sony-xm6`](https://github.com/shinyypig/sunmao-plugin-sony-xm6) |
| **菜单栏天气** | 在菜单栏显示气温 | [`shinyypig/sunmao-plugin-menubar-weather`](https://github.com/shinyypig/sunmao-plugin-menubar-weather) |
| **你好** | 最小的插件，适合当起点 | [`shinyypig/sunmao-plugin-hello`](https://github.com/shinyypig/sunmao-plugin-hello) |

## 安装

需要 macOS 26 或更高版本，以及 Apple 芯片的 Mac。

1. 从 [Releases](https://github.com/shinyypig/Sunmao/releases) 下载 `Sunmao-<版本号>.dmg`。
2. 打开后，把 Sunmao 拖到 Applications（应用程序）。
3. 从“应用程序”里打开 Sunmao。**第一次会被 macOS 拦住**，因为预览版没有经过苹果公证。点**完成**，再到“系统设置 → 隐私与安全性”，往下滚动，点 Sunmao 旁边的**仍要打开**。

每次下载新版本，只需要这样操作一次。如果不想信任网上下载的文件，可以[自己编译](#自己编译)。想核对文件，就把 `shasum -a 256 Sunmao-<版本号>.dmg` 的结果和发布页里的 `.sha256` 文件对比。

第一次启动时，Sunmao 会列出它用得到的权限：

| 权限 | 用途 |
| --- | --- |
| 辅助功能 | 模拟按键和点击、移动窗口、读取选中的文字 |
| 屏幕录制 | 截图 |

蓝牙权限只在有插件用到时才会询问。

### 自己编译

需要 Swift 6.2 工具链。装好苹果的命令行工具（`xcode-select --install`）就够了，不需要 Xcode。

```bash
git clone https://github.com/shinyypig/Sunmao.git
cd Sunmao
Scripts/build-app.sh
open build/Sunmao.app
```

<details>
<summary><b>重新编译后不丢失权限</b></summary>

macOS 的授权跟着 app 的签名走。没有证书时使用临时签名，每次编译后都要重新授权。在“钥匙串访问”里创建一个名为 `Sunmao Dev` 的证书（证书助理 → 创建证书，类型选“代码签名”）即可避免，也可以用已有的证书：

```bash
SUNMAO_SIGN_IDENTITY="My Certificate" Scripts/build-app.sh
```

</details>

## 使用

1. 点菜单栏图标，再点齿轮。
2. 点列表下方的 **+**，填写插件的仓库名，例如 `shinyypig/sunmao-plugin-window-snap`，或选择一个文件夹。
3. 看过插件需要的权限后，打开开关。

之后在面板里点插件图标，就能开启或关闭它。界面语言可以在设置的“通用”页切换。

<p>
<img src="docs/images/zh/review.jpg" width="49%" alt="插件能做什么">
<img src="docs/images/zh/settings.jpg" width="49%" alt="插件的设置">
</p>

## 写一个插件

插件由 `manifest.json` 和 `main.js` 组成。下面这个可以识别屏幕上任意位置的文字：

```json
{
  "id": "grab-text",
  "name": "Grab Text",
  "version": "1.0.0",
  "apiVersion": 1,
  "permissions": ["clipboardWrite", "hotkey", "ocr", "screenshot", "ui"],
  "settings": [
    { "key": "hotkey", "type": "hotkey", "title": "Grab text", "default": "ctrl+alt+t" }
  ]
}
```

```js
sunmao.settings.bindHotkey("hotkey", async () => {
  const image = await sunmao.screenshot.select();
  if (!image) return;
  const { text } = await sunmao.ocr.recognize(image);
  sunmao.image.release(image);
  sunmao.clipboard.writeText(text);
  sunmao.ui.hud("Copied");
});
```

想让 AI 来写，就把 [docs/PLUGINS.md](docs/PLUGINS.md)、[docs/sunmao.d.ts](docs/sunmao.d.ts)（英文）和你的需求一起给它。把写好的文件夹放进`~/Library/Application Support/Sunmao/Plugins/`，设置里就会出现。

## 常见问题

**安装别人的插件安全吗？**
插件不能直接访问文件、进程或网络，只能通过 Sunmao，而 Sunmao 只放行你同意过的权限。但在这个范围内它仍可能作恶：能读剪贴板又能联网的插件，就能把你复制的内容发到它声明的网站。请看清权限列表，也看看代码，反正不长。

**Sunmao 自己会联网吗？**
只在你要求的时候：从 GitHub 安装插件，或在“关于”页点“检查更新”。它不会自动检查。

**插件没有反应？**
设置里的“日志”页会说明原因，最常见的是缺少系统权限。

**为什么不上架 App Store？**
Sunmao 做的大部分事情，沙盒都不允许。

**系统更新会影响它吗？**
有可能。触控板手势用到私有框架 MultitouchSupport；识别窗口（`_AXUIElementGetWindow`）和中断卡死的脚本（`JSContextGroupSetExecutionTimeLimit`）用到私有函数。

**怎么卸载？**
退出 Sunmao，删除 app、`~/Library/Application Support/Sunmao` 和 `~/Library/Logs/Sunmao`。如果先在设置里移除插件，它们存在钥匙串里的密码也会一并删除。

## 参与贡献

欢迎提交 issue 和 pull request，插件也一样：插件源码在 [plugins/](plugins/)，由`Scripts/publish-plugins.sh` 同步到各自的仓库。提交前请先运行：

```bash
swift build
node Scripts/check-plugins.js        # 需要 Node.js 和 TypeScript
python3 Scripts/check-translations.py
```

## 许可证

[MIT](LICENSE)

## 友情链接

[LINUX DO](https://linux.do)
