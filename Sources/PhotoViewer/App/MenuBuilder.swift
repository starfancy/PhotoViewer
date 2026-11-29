import AppKit

enum MenuBuilder {

    static func install() {
        let mainMenu = NSMenu()

        mainMenu.addItem(appMenu())
        mainMenu.addItem(fileMenu())
        mainMenu.addItem(viewMenu())
        mainMenu.addItem(windowMenu())

        NSApp.mainMenu = mainMenu
    }

    private static func appMenu() -> NSMenuItem {
        let menu = NSMenu()
        menu.addItem(
            withTitle: "关于 PhotoViewer",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "隐藏 PhotoViewer",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = menu.addItem(
            withTitle: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(
            withTitle: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "退出 PhotoViewer",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static func fileMenu() -> NSMenuItem {
        let menu = NSMenu(title: "文件")
        menu.addItem(
            withTitle: "打开…",
            action: #selector(ViewerWindowController.openDocument(_:)),
            keyEquivalent: "o"
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static func viewMenu() -> NSMenuItem {
        let menu = NSMenu(title: "显示")

        menu.addItem(
            withTitle: "适应窗口",
            action: #selector(ViewerWindowController.fitToWindowAction(_:)),
            keyEquivalent: "0"
        )
        menu.addItem(
            withTitle: "实际大小（100%）",
            action: #selector(ViewerWindowController.actualSizeAction(_:)),
            keyEquivalent: "1"
        )
        menu.addItem(
            withTitle: "放大",
            action: #selector(ViewerWindowController.zoomInAction(_:)),
            keyEquivalent: "="
        )
        menu.addItem(
            withTitle: "缩小",
            action: #selector(ViewerWindowController.zoomOutAction(_:)),
            keyEquivalent: "-"
        )
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "上一张",
            action: #selector(ViewerWindowController.previousPhoto(_:)),
            keyEquivalent: ""
        )
        menu.addItem(
            withTitle: "下一张",
            action: #selector(ViewerWindowController.nextPhoto(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "向左旋转 90°",
            action: #selector(ViewerWindowController.rotateLeftAction(_:)),
            keyEquivalent: "l"
        )
        menu.addItem(
            withTitle: "向右旋转 90°",
            action: #selector(ViewerWindowController.rotateRightAction(_:)),
            keyEquivalent: "r"
        )
        let resetRotation = menu.addItem(
            withTitle: "复位旋转",
            action: #selector(ViewerWindowController.resetRotationAction(_:)),
            keyEquivalent: "0"
        )
        resetRotation.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "显示 / 隐藏信息面板",
            action: #selector(ViewerWindowController.toggleInfoPanelAction(_:)),
            keyEquivalent: "i"
        )
        menu.addItem(
            withTitle: "显示 / 隐藏缩略条",
            action: #selector(ViewerWindowController.toggleThumbnailStripAction(_:)),
            keyEquivalent: ""
        )
        let slideshow = menu.addItem(
            withTitle: "幻灯片播放",
            action: #selector(ViewerWindowController.startSlideshowAction(_:)),
            keyEquivalent: "P"
        )
        slideshow.keyEquivalentModifierMask = [.command, .shift]

        let intervalItem = NSMenuItem(title: "幻灯片间隔", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu(title: "幻灯片间隔")
        intervalMenu.addItem(withTitle: "3 秒", action: #selector(ViewerWindowController.startSlideshow3sAction(_:)), keyEquivalent: "")
        intervalMenu.addItem(withTitle: "5 秒", action: #selector(ViewerWindowController.startSlideshow5sAction(_:)), keyEquivalent: "")
        intervalMenu.addItem(withTitle: "10 秒", action: #selector(ViewerWindowController.startSlideshow10sAction(_:)), keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        menu.addItem(withTitle: "暂停 / 继续幻灯片", action: #selector(ViewerWindowController.toggleSlideshowPauseAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "停止幻灯片", action: #selector(ViewerWindowController.stopSlideshowAction(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "在 Finder 中显示",
            action: #selector(ViewerWindowController.revealInFinderAction(_:)),
            keyEquivalent: "O"
        )
        menu.addItem(.separator())

        let fullScreen = menu.addItem(
            withTitle: "进入全屏",
            action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f"
        )
        fullScreen.keyEquivalentModifierMask = [.command, .control]

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static func windowMenu() -> NSMenuItem {
        let menu = NSMenu(title: "窗口")
        menu.addItem(
            withTitle: "最小化",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        menu.addItem(
            withTitle: "缩放",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )

        NSApp.windowsMenu = menu

        let item = NSMenuItem()
        item.submenu = menu
        return item
    }
}
