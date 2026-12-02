import SwiftUI
import UIKit
import WebKit

@MainActor
final class SiteWebController: ObservableObject {
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var currentURL: URL?

    weak var webView: WKWebView?

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func reload() {
        webView?.reloadFromOrigin()
    }

    func goHome(_ url: URL) {
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        webView?.load(req)
    }

    func syncTheme(_ mode: AppThemeMode, systemScheme: ColorScheme) {
        let resolved: String
        switch mode {
        case .light: resolved = "light"
        case .dark: resolved = "dark"
        case .system: resolved = (systemScheme == .dark) ? "dark" : "light"
        }
        let js = """
        try {
          localStorage.setItem('journal-theme', '\(resolved)');
          document.documentElement.dataset.theme = '\(resolved)';
        } catch (e) {}
        """
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

struct SiteReaderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.openURL) private var openURL
    @StateObject private var controller = SiteWebController()

    var body: some View {
        VStack(spacing: 0) {
            // Minimalist Swiss browser micro-bar
            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    microIconButton(systemName: "chevron.left", disabled: !controller.canGoBack) {
                        controller.goBack()
                    }
                    microIconButton(systemName: "chevron.right", disabled: !controller.canGoForward) {
                        controller.goForward()
                    }
                    microIconButton(systemName: "house", disabled: false) {
                        controller.goHome(store.repoConfig.siteURL)
                    }
                    microIconButton(systemName: "arrow.clockwise", disabled: false) {
                        controller.reload()
                    }
                }

                SwissVerticalRule()
                    .frame(height: 14)

                Text(displayURLText)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(SwissPalette.inkSoft)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button {
                    store.selectedTab = .write
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("写新日志")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(SwissPalette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(Rectangle().strokeBorder(SwissPalette.lineStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)

                microIconButton(systemName: "safari", disabled: false) {
                    openURL(controller.currentURL ?? store.repoConfig.siteURL)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(SwissPalette.paperRaised)

            // Razor-thin progress rule
            ZStack(alignment: .leading) {
                SwissRule()
                if controller.isLoading {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(SwissPalette.accent)
                            .frame(width: geo.size.width * max(0.08, controller.estimatedProgress), height: 2)
                            .animation(.easeOut(duration: 0.18), value: controller.estimatedProgress)
                    }
                    .frame(height: 2)
                }
            }

            JournalWebViewRepresentable(
                initialURL: store.repoConfig.siteURL,
                themeMode: store.themeMode,
                systemScheme: systemScheme,
                controller: controller
            )
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(SwissPalette.paper)
        .onChange(of: store.webReloadToken) { _, _ in
            controller.syncTheme(store.themeMode, systemScheme: systemScheme)
            controller.reload()
        }
        .onChange(of: store.webHomeToken) { _, _ in
            controller.goHome(store.repoConfig.siteURL)
        }
        .onChange(of: store.themeMode) { _, newMode in
            controller.syncTheme(newMode, systemScheme: systemScheme)
        }
        .onChange(of: systemScheme) { _, newScheme in
            controller.syncTheme(store.themeMode, systemScheme: newScheme)
        }
    }

    private var displayURLText: String {
        let url = controller.currentURL ?? store.repoConfig.siteURL
        let host = url.host ?? ""
        let path = url.path == "/" ? "" : url.path
        return host + path
    }

    private func microIconButton(systemName: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(disabled ? SwissPalette.inkSoft.opacity(0.35) : SwissPalette.ink)
                .frame(width: 30, height: 28)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

private struct JournalWebViewRepresentable: UIViewRepresentable {
    let initialURL: URL
    let themeMode: AppThemeMode
    let systemScheme: ColorScheme
    let controller: SiteWebController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, themeMode: themeMode, systemScheme: systemScheme)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        // Pull-to-refresh on iPadOS
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handleRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        context.coordinator.bind(webView: webView)
        controller.webView = webView

        let req = URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.load(req)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.themeMode = themeMode
        context.coordinator.systemScheme = systemScheme
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: SiteWebController
        var themeMode: AppThemeMode
        var systemScheme: ColorScheme
        private var observations: [NSKeyValueObservation] = []
        private weak var webView: WKWebView?

        init(controller: SiteWebController, themeMode: AppThemeMode, systemScheme: ColorScheme) {
            self.controller = controller
            self.themeMode = themeMode
            self.systemScheme = systemScheme
        }

        func bind(webView: WKWebView) {
            self.webView = webView
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.canGoBack = wv.canGoBack }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.canGoForward = wv.canGoForward }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.isLoading = wv.isLoading }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.estimatedProgress = wv.estimatedProgress }
                },
                webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.controller.currentURL = wv.url }
                }
            ]
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            webView?.reloadFromOrigin()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                sender.endRefreshing()
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller.syncTheme(themeMode, systemScheme: systemScheme)
            }
        }
    }
}
