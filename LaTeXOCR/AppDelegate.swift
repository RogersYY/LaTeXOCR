//
//  AppDelegate.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2024/11/5.
//
import SwiftUI
import AppKit
import Carbon.HIToolbox

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var contentWindow: NSWindow?
    private var screenshotHotKey: GlobalHotKey?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
              // 创建状态栏图标
              statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
              // if let button = statusItem.button {
              //     button.image = NSImage(systemSymbolName: "function", accessibilityDescription: "LaTeX OCR")
              //     button.action = #selector(togglePopover(_:))
              // }
              statusItem.button?.image=NSImage(systemSymbolName: "function", accessibilityDescription: "LaTeX OCR")
              // 状态栏功能列表
              setupMeauList()
        
              // 设置主窗口
              setupMainWindow()
        
              // 设置全局事件监听
              setupGlobalMonitor()
    }
    
    func setupMainWindow() {
        //        let contentView = ContentView()
        let contentView = MainBoardView()
        let hostingController = NSHostingController(rootView: contentView)
        
        contentWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        contentWindow?.center()
        contentWindow?.setFrameAutosaveName("Main Window")
        contentWindow?.contentViewController = hostingController
        contentWindow?.makeKeyAndOrderFront(nil)
        contentWindow?.isReleasedWhenClosed = false  // 重要：防止窗口关闭时被释放
        contentWindow?.minSize = NSSize(width: 700, height: 400)
    }
    
    func setupMeauList() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "功能1",
                                action: #selector(function1(_:)),
                                keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "功能2",
                                action: #selector(function2(_:)),
                                keyEquivalent: ""))
        // 3. 添加分割线
        menu.addItem(NSMenuItem.separator())
        // 4. 带子菜单的菜单项
        let submenu = NSMenu()
        submenu.addItem(NSMenuItem(title: "子功能1",
                                   action: #selector(subFunction1(_:)),
                                   keyEquivalent: ""))
        submenu.addItem(NSMenuItem(title: "子功能2",
                                   action: #selector(subFunction2(_:)),
                                   keyEquivalent: ""))
        
        let subMenuItem = NSMenuItem(title: "更多功能",
                                     action: nil,
                                     keyEquivalent: "")
        subMenuItem.submenu = submenu
        menu.addItem(subMenuItem)
        
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "设置",
                                action: #selector(openSettings(_:)),
                                keyEquivalent: ","))
        
        // 5. 退出程序的菜单项
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
        
        // 将菜单设置给状态栏项
        statusItem.menu = menu
    }
    
    // 菜单项对应的动作方法
    @objc func function1(_ sender: Any?) {
        print("功能1被点击")
    }
    
    @objc func function2(_ sender: Any?) {
        print("功能2被点击")
    }
    
    @objc func subFunction1(_ sender: Any?) {
        print("子功能1被点击")
    }
    
    @objc func subFunction2(_ sender: Any?) {
        print("子功能2被点击")
    }
    
    @objc func openSettings(_ sender: Any?) {
        if #available(macOS 13.0, *) {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: sender)
        } else {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: sender)
        }
    }
    
    @objc func togglePopover(_ sender: Any?) {
        if let contentWindow = contentWindow {
            if contentWindow.isVisible {
                contentWindow.orderOut(nil)
            } else {
                contentWindow.makeKeyAndOrderFront(nil)
            }
        }
    }
    
    private func setupGlobalMonitor() {
        // 用 Carbon 注册系统级热键：⌘⇧A 会被本应用独占，不再传给前台应用或系统「服务」
        // （例如终端的「Search man Page Index in Terminal」默认也是 ⌘⇧A）
        screenshotHotKey = GlobalHotKey(
            keyCode: UInt32(kVK_ANSI_A),
            modifiers: UInt32(cmdKey | shiftKey)
        ) {
            NotificationCenter.default.post(name: Notification.Name("TriggerScreenshot"), object: nil)
        }
        if screenshotHotKey == nil {
            NSLog("LaTeXOCR: 注册全局快捷键 ⌘⇧A 失败，可能已被其他应用占用")
        }
    }
    
    // 处理点击dock图标事件
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            contentWindow?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

/// 通过 Carbon `RegisterEventHotKey` 注册的全局热键。
/// 与 `NSEvent.addGlobalMonitorForEvents` 不同，按键会被本应用独占，不会再分发给前台应用；
/// 也不需要「辅助功能」权限，且按住不放时不会重复触发。
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void

    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue().action()
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
        guard installStatus == noErr else { return nil }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4C54_5843) /* 'LTXC' */, id: 1)
        let registerStatus = RegisterEventHotKey(
            keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef
        )
        guard registerStatus == noErr else {
            if let handlerRef { RemoveEventHandler(handlerRef) }
            handlerRef = nil
            return nil
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
