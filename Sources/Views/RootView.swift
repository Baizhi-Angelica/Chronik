import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                TopBarView()

                ZStack {
                    // Keep WebView alive across tab switches so scroll position & loaded page stay instant
                    SiteReaderView()
                        .opacity(store.selectedTab == .read ? 1 : 0)
                        .allowsHitTesting(store.selectedTab == .read)
                        .accessibilityHidden(store.selectedTab != .read)

                    if store.selectedTab == .write {
                        ComposerView()
                            .transition(.opacity)
                    }

                    if store.selectedTab == .archive {
                        ArchiveView()
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = store.toast {
                toastBanner(toast)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(SwissPalette.paper.ignoresSafeArea())
        .preferredColorScheme(store.themeMode.colorScheme)
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheetView()
                .environmentObject(store)
                .presentationSizing(.page)
        }
    }

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(toast.isError ? SwissPalette.signal : SwissPalette.ok)
                .frame(width: 7, height: 7)
            Text(toast.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SwissPalette.paper)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(SwissPalette.ink)
        .overlay(Rectangle().strokeBorder(SwissPalette.lineStrong, lineWidth: 1))
    }
}
