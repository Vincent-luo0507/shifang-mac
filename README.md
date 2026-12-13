<p align="center">
  <img src="Resources/Shifang.png" width="108" height="108" alt="拾放的青绿色文件口袋">
</p>

<h1 align="center">拾放 · Shifang</h1>

<p align="center">把文件放下，切好窗口再拿走。<br>A native drag-and-drop shelf for macOS.</p>

<p align="center">
  <a href="#开始使用">开始使用</a> · <a href="#从源码构建">构建</a> · <a href="#嵌入其他-appkit-应用">嵌入应用</a> · <a href="Docs/English.md">English</a> · <a href="LICENSE">MIT</a>
</p>

<p align="center">
  <img src="Docs/empty.png" width="300" alt="空的暂存架，可选择文件或粘贴">
  &nbsp;&nbsp;
  <img src="Docs/items.png" width="300" alt="暂存架中的文件、链接和固定文字">
</p>

## 开始使用

在访达里选中文件并开始拖动，拾放会出现在屏幕边缘。把文件放进去，松开鼠标，切到目标文件夹或聊天窗口，再把文件拖出去。

- **右 Option + L** 可以手动显示或隐藏暂存架。也可以点菜单栏里的托盘图标。
- 同时拖入多个文件时默认合为一组。双击或按空格预览，方向键切换。右键可以拆分、固定或保存副本。
- 拖入文字和网址后，可以直接拖到编辑器里。按住 Option 开始拖出，可以把单条文字或链接变成文件。
- 窗口挡住工作区时，点击箭头收起。拖动标题栏可以改变高度或换到另一侧。在“…”菜单里可改成靠近边缘才出现、忽略指定应用、选择快捷键或设置登录启动。

默认拖出时请求复制。目标应用报告接收成功后，拾放才移除未固定的记录。按住 Shift 开始拖出可临时保留。只有主动允许访达移动原件后，拖出才会提供移动选项。

## 键盘操作

| 操作 | 快捷键 |
| --- | --- |
| 在任何应用中显示或隐藏暂存架 | 右 Option + L |
| 添加文件或文件夹，粘贴内容 | ⌘O，⌘V |
| 查找文件名、链接或文字，切换匹配项 | ⌘F，回车或 ⇧回车 |
| 快速查看，打开单个项目，在访达中显示 | 空格，回车，⌘R |
| 复制内容，复制路径，保存副本 | ⌘C，⌥⌘C，⌘S |
| 固定或取消固定，合并，拆分 | ⌘P，⌘G，⇧⌘G |
| 移除记录，撤销，重做 | Delete，⌘Z，⇧⌘Z |

除全局快捷键外，上述操作在暂存架获得焦点时使用。撤销只影响暂存记录，不会撤销目标应用里的文件移动或复制。

## 存储和隐私

原文件只保存位置和 macOS 文件书签。删除暂存记录不会删除原件。暂存架无法代替源文件备份，原件被删除或外接盘断开后，可能无法访问内容。

记录位于 `~/Library/Application Support/local.shifang.DropShelf/`。截图、文字、链接以及来源应用提供的临时文件保存在 `Attachments` 子目录。应用启动时只会清理带有本应用标记、已不再引用且最后修改超过 24 小时的附件目录。需要长期保留的内容可用 ⌘S 保存副本。

自动显示使用系统拖放板。只有主动粘贴时才读取通用剪贴板。拾放没有云同步、遥测或剪贴板历史。文件名和暂存内容在本机以未单独加密的形式保存。打开链接会交给系统默认浏览器。

## 从源码构建

适用于 Apple 芯片 Mac，部署目标为 macOS 14 及以上。构建需要 Apple Command Line Tools 和 Swift 6.2 或更新版本。开发验证使用 Swift 6.4.2。应用只依赖系统框架，构建脚本不需要下载第三方软件。

```sh
git clone https://github.com/Vincent-luo0507/shifang-mac.git
cd shifang-mac
./build.sh release
open .build/拾放.app
```

也可以从 [Releases](https://github.com/Vincent-luo0507/shifang-mac/releases) 查看发布版本。本地构建使用临时签名。预编译包未经 Apple 公证，其他 Mac 可能无法直接打开。遇到此情况可用上面的命令从源码构建。

### 开发和测试

```sh
./build.sh test
Tests/run-ui.sh
./build.sh bench
```

第一条命令运行数据读写、拖放格式、文件保护和宿主集成测试。第二条会短暂显示测试窗口，使用合成数据和单独的临时目录。第三条测量生成书签和保存索引所需的时间。性能取决于本机磁盘、文件类型和数量。

## 嵌入其他 AppKit 应用

运行 `./build.sh module` 可在 `.build` 里生成静态库和 Swift 模块。编译宿主时加入 `-I .build -L .build -lShifangKit`，并将 `Resources/Shifang.png` 和 MIT 许可证拷入应用资源目录。宿主可以在自己的应用代理里持有以下对象。

```swift
import AppKit
import ShifangKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let shelf = ShifangFeature()

    func applicationDidFinishLaunching(_ notification: Notification) {
        shelf.start()
    }

    @objc func showShelf() {
        shelf.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shelf.stop()
    }
}
```

内置模式不会主动弹窗、创建第二个菜单栏图标或改写宿主菜单。请在宿主菜单中保留一个可调用 `showShelf()` 的入口，便于快捷键冲突或关闭自动显示时唤出。内置模式与独立版使用同一份本机记录，独立版运行时优先使用独立版。该集成方式面向未启用 App Sandbox 的本地应用。

## 许可

代码和随附的原创资源采用 [MIT License](LICENSE)。图标使用图像生成工具创作，再由 `Tools/PackIcon.swift` 封装成 macOS 图标。界面中的系统符号和文件图标由 macOS 在运行时提供。
