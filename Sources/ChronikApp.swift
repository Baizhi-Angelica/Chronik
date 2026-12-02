import SwiftUI

@main
struct ChronikApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建空白日志") {
                    store.resetComposer(clearSavedDraft: true)
                    store.selectedTab = .write
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("导航") {
                Button("01 首页") {
                    store.selectedTab = .read
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("02 写作") {
                    store.selectedTab = .write
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("03 目录") {
                    store.selectedTab = .archive
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("刷新站点首页") {
                    store.webReloadToken = UUID()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}
