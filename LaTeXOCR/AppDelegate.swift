//
//  AppDelegate.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2024/11/5.
//
import SwiftUI
import AppKit
import Carbon.HIToolbox
import Combine

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var contentWindow: NSWindow?
    private var screenshotHotKey: GlobalHotKey?
    let githubStore = GitHubStore()
    private var githubStoreObserver: AnyCancellable?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
              // 创建状态栏图标与统计面板
              setupStatusItem()
        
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
    
    /// 状态栏图标：旁边显示今日贡献数，点击弹出统计面板
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.make()
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover(_:))

        let hostingController = NSHostingController(rootView: ContributionPanelView(store: githubStore))
        hostingController.sizingOptions = .preferredContentSize
        popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = hostingController

        // objectWillChange 在数值改变之前触发，等到下一次主循环再读取新值
        githubStoreObserver = githubStore.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItemTitle() }

        // 单元测试会启动整个应用，此时不读取钥匙串，也不访问网络
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            githubStore.start()
        }
    }

    private func updateStatusItemTitle() {
        let title = githubStore.menuBarTitle
        statusItem.button?.title = title.map { " \($0)" } ?? ""
        statusItem.button?.toolTip = title.map { "今日 GitHub 贡献：\($0)" }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        Task { await githubStore.refreshIfStale() }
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
