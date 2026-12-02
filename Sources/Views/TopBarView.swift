import SwiftUI

struct TopBarView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Left: Brand + Status
                HStack(spacing: 12) {
                    Text("CHRONIK")
                        .font(.system(size: 14, weight: .bold, design: .default))
                        .tracking(2.8)
                        .foregroundStyle(SwissPalette.ink)

                    if sizeClass == .regular {
                        SwissVerticalRule()
                            .frame(height: 16)
                        statusPill
                    }
                }
                .padding(.leading, sizeClass == .regular ? 24 : 14)

                Spacer(minLength: 12)

                // Center: Crisp Swiss Top Switcher
                HStack(spacing: sizeClass == .regular ? 28 : 14) {
                    ForEach(AppTab.allCases) { tab in
                        tabButton(for: tab)
                    }
                }

                Spacer(minLength: 12)

                // Right: Theme + GitHub Settings
                HStack(spacing: 4) {
                    Button {
                        store.themeMode = store.themeMode.next
                    } label: {
                        Image(systemName: store.themeMode.iconName)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(SwissPalette.ink)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .help("切换浅色 / 深色 / 自动主题（当前：\(store.themeMode.label)）")

                    Button {
                        store.showSettingsSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(connectionDotColor)
                                .frame(width: 7, height: 7)
                            if sizeClass == .regular {
                                Text(store.connectedUser?.login ?? (store.hasToken ? "GITHUB" : "未连接"))
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .tracking(0.6)
                                    .foregroundStyle(SwissPalette.ink)
                                    .lineLimit(1)
                            }
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(SwissPalette.inkSoft)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .overlay(
                            Rectangle()
                                .strokeBorder(SwissPalette.line, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("GitHub 连接与仓库设置")
                }
                .padding(.trailing, sizeClass == .regular ? 24 : 14)
            }
            .frame(height: 56)
            .background(SwissPalette.paper)

            SwissRule(strong: false)
        }
    }

    private func tabButton(for tab: AppTab) -> some View {
        let isSelected = store.selectedTab == tab
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                store.selectedTab = tab
            }
            if tab == .archive && store.allPosts.isEmpty && !store.isLoadingArchive {
                Task { await store.refreshArchive(silent: true) }
            }
        } label: {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if sizeClass == .regular {
                        Text(tab.indexLabel)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(isSelected ? SwissPalette.accent : SwissPalette.inkSoft)
                    }
                    Text(tab.title)
                        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                        .tracking(0.5)
                        .foregroundStyle(isSelected ? SwissPalette.ink : SwissPalette.inkSoft)

                    if tab == .write && store.editingOriginalDate != nil {
                        Circle()
                            .fill(SwissPalette.accent)
                            .frame(width: 5, height: 5)
                    }
                }
                Spacer(minLength: 0)
                Rectangle()
                    .fill(isSelected ? SwissPalette.ink : Color.clear)
                    .frame(height: 2)
            }
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var statusPill: some View {
        switch store.deployState {
        case .idle:
            Text(store.hasToken ? "READY" : "SETUP REQUIRED")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(store.hasToken ? SwissPalette.inkSoft : SwissPalette.signal)

        case .publishing(let step):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(step)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SwissPalette.ink)
            }

        case .deploying(_, let label):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SwissPalette.accent)
            }

        case .live:
            Button {
                store.selectedTab = .read
                store.webReloadToken = UUID()
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(SwissPalette.ok)
                        .frame(width: 6, height: 6)
                    Text("LIVE · 点击刷新首页")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(SwissPalette.ok)
                }
            }
            .buttonStyle(.plain)

        case .failed:
            HStack(spacing: 5) {
                Circle()
                    .fill(SwissPalette.signal)
                    .frame(width: 6, height: 6)
                Text("DEPLOY ERROR")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(SwissPalette.signal)
            }
        }
    }

    private var connectionDotColor: Color {
        if let user = store.connectedUser {
            return user.hasPushAccess ? SwissPalette.ok : SwissPalette.signal
        }
        return store.hasToken ? SwissPalette.accent : SwissPalette.signal
    }
}
