import SwiftUI
import UIKit

struct SettingsSheetView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var tokenInput: String = ""
    @State private var showQRScanner: Bool = false
    @State private var showRepoAdvanced: Bool = false
    @State private var ownerInput: String = ""
    @State private var repoInput: String = ""
    @State private var branchInput: String = ""
    @State private var siteURLInput: String = ""

    private let patCreateURL = URL(string: "https://github.com/settings/personal-access-tokens/new")!

    var body: some View {
        VStack(spacing: 0) {
            // Swiss Header
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    SwissLabel(text: "CONFIGURATION · GITHUB")
                    Text("连接你的摄影日志仓库")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                }
                Spacer()
                Button("完成") {
                    applyRepoEditsIfChanged()
                    dismiss()
                }
                .buttonStyle(SwissOutlineButtonStyle())
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .background(SwissPalette.paper)

            SwissRule()

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    // Section 1: Current Status
                    statusSection

                    SwissRule()

                    // Section 2: Fine-grained PAT Guide & Input
                    tokenSection

                    SwissRule()

                    // Section 3: Repository Parameters
                    repoSection

                    SwissRule()

                    // Section 4: Local Cache
                    cacheSection
                }
                .padding(28)
            }
            .background(SwissPalette.paper)
        }
        .onAppear {
            ownerInput = store.repoConfig.owner
            repoInput = store.repoConfig.repo
            branchInput = store.repoConfig.branch
            siteURLInput = store.repoConfig.siteURLString
            store.refreshCacheUsage()
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheetView { scanned in
                tokenInput = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private var statusSection: some View {
        HStack(alignment: .center, spacing: 14) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 3) {
                if let user = store.connectedUser {
                    Text("已连接 @\(user.login)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                    Text(user.hasPushAccess
                         ? "目标仓库 \(store.repoConfig.repoDisplayName)（读写正常，令牌已加密存于钥匙串）"
                         : "该令牌缺少仓库写入权限，请确认已开启 Contents: Read and write")
                        .font(.system(size: 12))
                        .foregroundStyle(user.hasPushAccess ? SwissPalette.inkSoft : SwissPalette.signal)
                } else if store.hasToken {
                    Text("本地已保存令牌")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                    Text("点右侧可重新验证连接状态。")
                        .font(.system(size: 12))
                        .foregroundStyle(SwissPalette.inkSoft)
                } else {
                    Text("尚未连接 GitHub")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                    Text("配置一次 Fine-grained PAT 后即可永久免登录发布日志与图片。")
                        .font(.system(size: 12))
                        .foregroundStyle(SwissPalette.inkSoft)
                }
            }

            Spacer()

            if store.hasToken {
                Button("断开") {
                    store.disconnectToken()
                }
                .buttonStyle(SwissOutlineButtonStyle())
            }
        }
        .padding(16)
        .background(SwissPalette.paperRaised)
        .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
    }

    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SwissLabel(text: "01 / FINE-GRAINED PERSONAL ACCESS TOKEN")

            VStack(alignment: .leading, spacing: 6) {
                guideStep(number: "1", text: "点击下方按钮前往 GitHub 创建 Fine-grained Token（有效期建议 90 天或 1 年）。")
                guideStep(number: "2", text: "Repository access 选「Only select repositories」→ 仅勾选 \(store.repoConfig.repo)。")
                guideStep(number: "3", text: "Repository permissions 勾选：Contents → Read and write，Actions → Read-only。")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SwissPalette.paperRaised)
            .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))

            HStack(spacing: 10) {
                Button {
                    openURL(patCreateURL)
                } label: {
                    Label("前往 GitHub 创建令牌", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(SwissOutlineButtonStyle(accentBorder: true))

                Button {
                    if let clip = UIPasteboard.general.string {
                        tokenInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(SwissOutlineButtonStyle())

                Button {
                    showQRScanner = true
                } label: {
                    Label("扫二维码", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(SwissOutlineButtonStyle())
            }

            SecureField("粘贴 github_pat_... 或 ghp_...", text: $tokenInput)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.lineStrong, lineWidth: 1))

            if let error = store.authError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(SwissPalette.signal)
            }

            HStack {
                Button {
                    applyRepoEditsIfChanged()
                    Task {
                        let ok = await store.saveAndVerifyToken(tokenInput)
                        if ok {
                            tokenInput = ""
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if store.isVerifyingAuth {
                            ProgressView()
                                .controlSize(.small)
                                .tint(SwissPalette.paper)
                        }
                        Text(store.isVerifyingAuth ? "正在验证…" : "验证并存入钥匙串")
                    }
                }
                .buttonStyle(SwissPrimaryButtonStyle())
                .disabled(store.isVerifyingAuth || tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()

                Text("仅保存在本机 Keychain，不经过任何第三方服务器")
                    .font(.system(size: 11))
                    .foregroundStyle(SwissPalette.inkSoft)
            }
        }
    }

    private var repoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showRepoAdvanced.toggle()
                }
            } label: {
                HStack {
                    SwissLabel(text: "02 / 仓库与站点地址（已默认填好）")
                    Spacer()
                    Image(systemName: showRepoAdvanced ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11))
                        .foregroundStyle(SwissPalette.inkSoft)
                }
            }
            .buttonStyle(.plain)

            if showRepoAdvanced {
                VStack(spacing: 12) {
                    labeledField("GITHUB OWNER", text: $ownerInput)
                    labeledField("REPOSITORY", text: $repoInput)
                    labeledField("BRANCH", text: $branchInput)
                    labeledField("SITE URL", text: $siteURLInput)
                }
                .padding(.top, 4)
            } else {
                Text("\(store.repoConfig.repoDisplayName) (\(store.repoConfig.branch)) · \(store.repoConfig.siteURLString)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SwissPalette.inkSoft)
            }
        }
    }

    private var cacheSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SwissLabel(text: "03 / 本地缓存 · CACHE")

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已占用 \(formattedCacheSize)")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SwissPalette.ink)
                    Text("包含 03 目录图片缩略图、目录索引快照与内嵌网页缓存，不会清除草稿或 GitHub 令牌。")
                        .font(.system(size: 12))
                        .foregroundStyle(SwissPalette.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                Button {
                    Task { await store.clearCaches() }
                } label: {
                    HStack(spacing: 6) {
                        if store.isClearingCache {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                        }
                        Text(store.isClearingCache ? "释放中…" : "释放缓存")
                    }
                }
                .buttonStyle(SwissOutlineButtonStyle(accentBorder: true))
                .disabled(store.isClearingCache)
            }
            .padding(14)
            .background(SwissPalette.paperRaised)
            .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
        }
    }

    private var formattedCacheSize: String {
        ByteCountFormatter.string(fromByteCount: store.cacheUsageBytes, countStyle: .file)
    }

    private func guideStep(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(SwissPalette.accent)
                .frame(width: 16, alignment: .leading)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(SwissPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func labeledField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SwissLabel(text: label)
            TextField("", text: text)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
        }
    }

    private func applyRepoEditsIfChanged() {
        let updated = RepoConfig(
            owner: ownerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.repoConfig.owner : ownerInput.trimmingCharacters(in: .whitespacesAndNewlines),
            repo: repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.repoConfig.repo : repoInput.trimmingCharacters(in: .whitespacesAndNewlines),
            branch: branchInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.repoConfig.branch : branchInput.trimmingCharacters(in: .whitespacesAndNewlines),
            siteURLString: siteURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.repoConfig.siteURLString : siteURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if updated != store.repoConfig {
            store.repoConfig = updated
        }
    }

    private var statusDotColor: Color {
        if let user = store.connectedUser {
            return user.hasPushAccess ? SwissPalette.ok : SwissPalette.signal
        }
        return store.hasToken ? SwissPalette.accent : SwissPalette.signal
    }
}
