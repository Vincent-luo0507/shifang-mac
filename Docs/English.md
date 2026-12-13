# Shifang for macOS

Shifang holds files, folders, images, web links and text while you switch windows. Start dragging in Finder, drop the items on the shelf, then drag them out when the destination is ready. Press **Right Option + L** to show or hide it manually. The shelf also lives in the menu bar.

![Shifang shelf](items.png)

## Everyday use

- Drag multiple files together to create a stack. Select items with Command-click, combine them with Command-G or split a stack with Shift-Command-G.
- Press Space to preview, Command-F to find items and Command-P to pin a selection.
- Hold Shift when starting an outgoing drag to keep the selection on the shelf. Hold Option to drag a text snippet or URL as a file.
- Command-S saves copies. Command-Z undoes a change to shelf records. It cannot undo external file operations.
- Drag the title bar to change the shelf position. The settings menu lets you limit automatic display to the screen edge and exclude specific apps.

By default, outgoing drags request a copy. Removing a reference leaves the original file in place. The optional Finder move setting lets a destination move originals. Back up important files separately.

## Build

Use Apple silicon, macOS 14 or later and Apple Command Line Tools with Swift 6.2 or later. The executable depends on system frameworks only. Local builds use an ad hoc signature. Downloaded builds are not notarized by Apple.

```sh
git clone https://github.com/Vincent-luo0507/shifang-mac.git
cd shifang-mac
./build.sh release
open .build/拾放.app
./build.sh test
```

Run `Tests/run-ui.sh` in a desktop session for isolated UI tests. Run `./build.sh module` to build the static library. The [AppKit integration example](../README.md#嵌入其他-appkit-应用) shows the three public methods. Embedded mode starts hidden and does not add a status item. It shares the standalone app's local data and yields to a running standalone instance. This integration targets local Mac apps without App Sandbox.

## Privacy

The app stores file references, bookmarks and snippets in `~/Library/Application Support/local.shifang.DropShelf/`. The data is local and not separately encrypted. Imported attachments that are no longer referenced and whose directories have not changed for 24 hours can be cleaned up on the next launch. The app reads the general clipboard only for an explicit paste. There is no clipboard history, analytics or cloud service.

[MIT license](../LICENSE) · [中文说明](../README.md)
