import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let mainWindowAutosaveName = NSWindow.FrameAutosaveName("MacoolMainWindow")
    private static let customMainMenuIdentifier = NSUserInterfaceItemIdentifier("io.github.ximmmi.macool.mainMenu")
    /// FourCharCode constants from `AppleEvents.h` / `AERegistry.h` (avoids importing Carbon).
    private static let kAEOpenApplicationCode: AEEventID = 0x6F617070        // 'oapp'
    private static let keyAEPropDataCode: AEKeyword = 0x70726474             // 'prdt'
    private static let keyAELaunchedAsLogInItemCode: AEKeyword = 0x6C676974  // 'lgit'
    private static let typeBooleanCode: DescType = 0x626F6F6C                // 'bool'
    private static let typeFalseCode: DescType = 0x66616C73                  // 'fals'

    private var mainWindowController: NSWindowController?
    private var texturePurgeWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenuIfNeeded()

        AppState.shared.openMainWindowHandler = { [weak self] in
            self?.openMainWindow()
        }

        if Self.wasLaunchedAsLoginItem() {
            // Silent accessory boot on Login Item launch: no window, no Dock icon flash.
            if NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        } else {
            openMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        texturePurgeWorkItem?.cancel()
        texturePurgeWorkItem = nil
        AppState.shared.handleApplicationWillTerminate()
    }

    // MARK: - Mode C Dynamic Dock & Programmatic Main Window Lifecycle

    func openMainWindow() {
        texturePurgeWorkItem?.cancel()
        texturePurgeWorkItem = nil

        let wasAccessory = (NSApp.activationPolicy() != .regular)
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }

        installMainMenuIfNeeded()

        if mainWindowController == nil {
            let hostingController = NSHostingController(rootView: MainWindowView(appState: AppState.shared))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1020, height: 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Macool"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isMovableByWindowBackground = false
            window.minSize = NSSize(width: 920, height: 660)
            window.isReleasedWhenClosed = false
            window.contentViewController = hostingController
            window.delegate = self

            if !window.setFrameUsingName(Self.mainWindowAutosaveName) {
                window.setContentSize(NSSize(width: 1020, height: 740))
                window.center()
            }
            window.setFrameAutosaveName(Self.mainWindowAutosaveName)

            mainWindowController = NSWindowController(window: window)
        }

        AppState.shared.notifyMainWindowOpenChanged(true)

        if let window = mainWindowController?.window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            mainWindowController?.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
        }

        NSApp.activate(ignoringOtherApps: true)

        // macOS 14/15/26 `.accessory -> .regular` transition completes asynchronously on WindowServer;
        // re-assert activation and key window on the next RunLoop tick so focus & menu bar draw reliably.
        if wasAccessory {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let window = self.mainWindowController?.window else { return }
                    self.installMainMenuIfNeeded()
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow,
              closingWindow === mainWindowController?.window
        else { return }

        closingWindow.saveFrame(usingName: Self.mainWindowAutosaveName)
        closingWindow.delegate = nil
        closingWindow.contentViewController = nil
        mainWindowController = nil

        AppState.shared.notifyMainWindowOpenChanged(false)

        // Reclaim procedural 3D textures after 15s idle window closure (cancelled if reopened promptly).
        texturePurgeWorkItem?.cancel()
        let purgeItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mainWindowController == nil else { return }
                Cooler3DTextureCache.purge()
                self.texturePurgeWorkItem = nil
            }
        }
        texturePurgeWorkItem = purgeItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0, execute: purgeItem)

        // Defer `.accessory` switch to the next main-queue turn so AppKit completes window teardown first.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mainWindowController == nil else { return }
                if NSApp.activationPolicy() != .accessory {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        // Intentionally stay in `.regular` while minimized so the window tile remains accessible in the Dock.
    }

    // MARK: - Login Item Detection

    private static func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplicationCode
        else {
            return false
        }
        // Standard macOS loginwindow / SMAppService Login Item signal:
        // kAEOpenApplication ('oapp') carries `keyAEPropData` ('prdt') with enum `keyAELaunchedAsLogInItem` ('lgit').
        if event.paramDescriptor(forKeyword: keyAEPropDataCode)?.enumCodeValue == keyAELaunchedAsLogInItemCode {
            return true
        }
        // Fallback if a direct 'lgit' parameter descriptor is present.
        if let direct = event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItemCode) {
            if direct.descriptorType == typeFalseCode {
                return false
            }
            return direct.descriptorType == typeBooleanCode ? direct.booleanValue : true
        }
        return false
    }

    // MARK: - Standard macOS App / Edit / Window Main Menu

    private func installMainMenuIfNeeded() {
        if NSApp.mainMenu?.identifier == Self.customMainMenuIdentifier {
            return
        }

        let mainMenu = NSMenu(title: "MainMenu")
        mainMenu.identifier = Self.customMainMenuIdentifier

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Macool")
        appMenu.addItem(
            withTitle: "关于 Macool",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "隐藏 Macool",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthersItem = appMenu.addItem(
            withTitle: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "退出 Macool",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (Responder Chain)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

@main
struct MacoolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var menuBarStatus = AppState.shared.menuBarStatus

    var body: some Scene {
        // Minimalist icon-only Menu Bar item — decoupled from AppState so body only recomputes on icon change.
        MenuBarExtra {
            MenuBarView(appState: AppState.shared)
        } label: {
            Image(systemName: menuBarStatus.symbolName)
                .symbolRenderingMode(.hierarchical)
                .help("Macool")
        }
        .menuBarExtraStyle(.window)
    }
}
