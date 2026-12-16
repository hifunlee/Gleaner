import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Finder "Open With", files dropped on the Dock icon
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in AppViewModel.shared.importFiles(urls.filter(\.isFileURL)) }
    }

    /// Launched (or re-activated) by the share extension: pick up the hand-over
    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in AppViewModel.shared.processInbox() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct WeChatZipReaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var vm = AppViewModel.shared

    var body: some Scene {
        WindowGroup("拾文") {
            MainView(vm: vm)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开导出文件…", action: vm.presentOpenPanel)
                    .keyboardShortcut("o")
                Button("粘贴文本导入…") { vm.showPasteSheet = true }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            CommandMenu("导出") {
                Button("复制为文件", action: vm.copyAllAsFile)
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("复制文本 (Markdown)", action: vm.copyAllMarkdown)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("在访达中显示已复制的文件", action: vm.revealOutbox)
                Divider()
                Button("导出 Markdown 合集…", action: vm.exportCombinedMarkdown)
                Button("按篇导出 Markdown…", action: vm.exportMarkdownFolder)
                Button("导出 Excel…", action: vm.exportExcel)
                    .keyboardShortcut("e")
            }
        }
    }
}
