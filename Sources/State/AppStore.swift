import Combine
import Foundation
import PhotosUI
import SwiftUI
import WebKit

@MainActor
final class AppStore: ObservableObject {
    // MARK: - Navigation & Chrome
    @Published var selectedTab: AppTab = .read
    @Published var themeMode: AppThemeMode = .system {
        didSet {
            guard themeMode != oldValue else { return }
            // Theme is pushed into the page via JS (data-theme), so no WebView reload is needed.
            UserDefaults.standard.set(themeMode.rawValue, forKey: Self.themeKey)
        }
    }
    @Published var showSettingsSheet: Bool = false
    @Published var toast: ToastMessage?

    // MARK: - WebView Control Signals
    @Published var webReloadToken: UUID = UUID()
    @Published var webHomeToken: UUID = UUID()

    // MARK: - Repo & Auth
    @Published var repoConfig: RepoConfig = RepoConfig() {
        didSet { saveRepoConfig() }
    }
    @Published var hasToken: Bool = false
    @Published var connectedUser: ConnectedUser?
    @Published var isVerifyingAuth: Bool = false
    @Published var authError: String?

    // MARK: - Archive Index
    @Published var yearDocuments: [Int: YearDocument] = [:] {
        didSet {
            allPosts = yearDocuments.values
                .flatMap { $0.posts }
                .sorted { $0.isoDate > $1.isoDate }
        }
    }
    /// Cached, date-sorted posts (recomputed only when `yearDocuments` changes).
    @Published private(set) var allPosts: [JournalPostEntry] = []
    @Published var availableYears: [Int] = []
    @Published var isLoadingArchive: Bool = false
    @Published var archiveError: String?

    // MARK: - Cache
    @Published var cacheUsageBytes: Int64 = 0
    @Published var isClearingCache: Bool = false

    // MARK: - Composer State
    @Published var composerDate: Date = Date() { didSet { scheduleDraftSave() } }
    @Published var editingOriginalDate: String? = nil { didSet { scheduleDraftSave() } }
    @Published var editingOriginalYear: Int? = nil { didSet { scheduleDraftSave() } }
    @Published var composerPhotos: [ComposerPhoto] = [] { didSet { scheduleDraftSave() } }
    @Published var composerLead: String = "" { didSet { scheduleDraftSave() } }
    @Published var composerBody: String = "" { didSet { scheduleDraftSave() } }
    @Published var preserveHEIC: Bool = true { didSet { scheduleDraftSave() } }
    @Published var isProcessingPhotos: Bool = false

    // MARK: - Publish & Deploy State
    @Published var deployState: DeployState = .idle

    let github = GitHubService()

    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var draftSaveTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var suppressDraftSave: Bool = false

    private static let configKey = "chronik_repo_config_v1"
    private static let themeKey = "chronik_theme_mode_v1"
    private static let archivePrefetchLimit = 60

    init() {
        if let rawTheme = UserDefaults.standard.string(forKey: Self.themeKey),
           let savedTheme = AppThemeMode(rawValue: rawTheme) {
            self.themeMode = savedTheme
        }
        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           var decoded = try? JSONDecoder().decode(RepoConfig.self, from: data) {
            let trimmedSite = decoded.siteURLString
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if trimmedSite == "https://baizhi-angelica.github.io"
                || trimmedSite == "https://baizhi-angelica.github.io/" {
                decoded.siteURLString = "https://blog.expn.tech/"
                self.repoConfig = decoded
                saveRepoConfig()
            } else {
                self.repoConfig = decoded
            }
        }

        self.hasToken = KeychainStore.loadToken() != nil
        restoreDraftIfPresent()
        restoreArchiveSnapshot()

        Task {
            await verifyStoredTokenIfNeeded()
            await refreshArchive(silent: true)
        }
    }

    // MARK: - Computed Helpers

    var composerISODate: String {
        JournalMarkdown.dateString(from: composerDate)
    }

    var allExistingDates: Set<String> {
        Set(allPosts.map { $0.isoDate })
    }

    var composerValidationErrors: [String] {
        JournalMarkdown.validate(
            isoDate: composerISODate,
            imagesCount: composerPhotos.count,
            lead: composerLead,
            body: composerBody,
            existingDates: allExistingDates,
            editingOriginalDate: editingOriginalDate
        )
    }

    var conflictingPostForCurrentDate: JournalPostEntry? {
        guard editingOriginalDate != composerISODate else { return nil }
        return allPosts.first { $0.isoDate == composerISODate }
    }

    var isPublishing: Bool {
        if case .publishing = deployState { return true }
        return false
    }

    var canPublish: Bool {
        hasToken && !isPublishing && !isProcessingPhotos && composerValidationErrors.isEmpty
    }

    // MARK: - Auth

    func saveAndVerifyToken(_ rawToken: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            authError = "请输入 GitHub Fine-grained PAT 令牌。"
            return false
        }

        isVerifyingAuth = true
        authError = nil
        defer { isVerifyingAuth = false }

        do {
            let user = try await github.verifyConnection(token: trimmed, config: repoConfig)
            try KeychainStore.saveToken(trimmed)
            self.hasToken = true
            self.connectedUser = user
            if !user.hasPushAccess {
                self.authError = "已登录 @\(user.login)，但该令牌对 \(repoConfig.repoDisplayName) 没有写入权限，请在 GitHub 令牌设置中开启 Contents: Read and write。"
                return false
            }
            showToast("已连接 GitHub（@\(user.login)）")
            await refreshArchive(silent: true)
            return true
        } catch {
            self.authError = error.localizedDescription
            return false
        }
    }

    func verifyStoredTokenIfNeeded() async {
        guard let token = KeychainStore.loadToken() else {
            hasToken = false
            connectedUser = nil
            return
        }
        hasToken = true
        do {
            let user = try await github.verifyConnection(token: token, config: repoConfig)
            self.connectedUser = user
        } catch {
            // Keep token stored in case device is temporarily offline
            self.authError = error.localizedDescription
        }
    }

    func disconnectToken() {
        KeychainStore.deleteToken()
        hasToken = false
        connectedUser = nil
        authError = nil
        showToast("已清除本地 GitHub 令牌")
    }

    // MARK: - Archive Sync

    func refreshArchive(silent: Bool = false) async {
        isLoadingArchive = true
        archiveError = nil
        defer { isLoadingArchive = false }

        let token = KeychainStore.loadToken()
        let config = repoConfig
        let github = self.github
        do {
            let years = try await github.fetchAvailableYears(token: token, config: config)
            // Fetch every year file in parallel instead of one-by-one.
            let texts: [Int: String] = try await withThrowingTaskGroup(of: (Int, String?).self) { group in
                for year in years {
                    group.addTask {
                        let text = try await github.fetchFileText(
                            path: "content/\(year).md",
                            ref: config.branch,
                            token: token,
                            config: config
                        )
                        return (year, text)
                    }
                }
                var collected: [Int: String] = [:]
                for try await (year, text) in group {
                    if let text { collected[year] = text }
                }
                return collected
            }
            applyArchive(years: years, texts: texts)
            ArchiveSnapshotStore.save(repoKey: config.snapshotKey, years: years, texts: texts)
            prefetchArchiveThumbnails()
        } catch {
            self.archiveError = error.localizedDescription
            if !silent {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func applyArchive(years: [Int], texts: [Int: String]) {
        var loaded: [Int: YearDocument] = [:]
        for (year, text) in texts {
            loaded[year] = JournalMarkdown.parse(source: text, year: year)
        }
        self.availableYears = years
        self.yearDocuments = loaded
    }

    private func restoreArchiveSnapshot() {
        guard let snapshot = ArchiveSnapshotStore.load(repoKey: repoConfig.snapshotKey) else { return }
        var texts: [Int: String] = [:]
        for (key, value) in snapshot.texts {
            if let year = Int(key) { texts[year] = value }
        }
        applyArchive(years: snapshot.years, texts: texts)
    }

    /// Downloads small archive thumbnails in the background so 03 目录 renders instantly next time.
    private func prefetchArchiveThumbnails() {
        let site = repoConfig.siteURL
        let urls: [URL] = allPosts
            .prefix(Self.archivePrefetchLimit)
            .compactMap { $0.images.first }
            .compactMap { URL(string: $0.url, relativeTo: site)?.absoluteURL }
        guard !urls.isEmpty else { return }
        prefetchTask?.cancel()
        prefetchTask = Task.detached(priority: .background) {
            await RemoteImageCache.shared.prefetch(urls: urls, maxPixelSize: ImageRenditions.archiveThumbnail)
        }
    }

    // MARK: - Cache Management

    func refreshCacheUsage() {
        Task { [weak self] in
            let size = await Task.detached(priority: .utility) { () -> Int64 in
                RemoteImageCache.shared.diskUsageBytes()
                    + ArchiveSnapshotStore.diskUsageBytes()
                    + Int64(URLCache.shared.currentDiskUsage)
            }.value
            self?.cacheUsageBytes = size
        }
    }

    /// Releases image thumbnails, the archive snapshot, URL caches and the embedded site's web cache.
    /// The in-memory archive list and drafts are kept, so nothing visible disappears.
    func clearCaches() async {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }

        prefetchTask?.cancel()
        prefetchTask = nil
        await RemoteImageCache.shared.clearAll()
        LocalThumbnailCache.clear()
        ArchiveSnapshotStore.clear()
        URLCache.shared.removeAllCachedResponses()
        let webTypes: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache
        ]
        await WKWebsiteDataStore.default().removeData(ofTypes: webTypes, modifiedSince: .distantPast)

        cacheUsageBytes = 0
        refreshCacheUsage()
        showToast("缓存已释放")
    }

    // MARK: - Composer Actions

    func addPickedPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        let slotsLeft = max(0, 2 - composerPhotos.count)
        guard slotsLeft > 0 else {
            showToast("每篇日志最多 2 张照片", isError: true)
            return
        }

        isProcessingPhotos = true
        defer { isProcessingPhotos = false }

        for item in items.prefix(slotsLeft) {
            do {
                let processed = try await PhotoProcessor.process(pickerItem: item, preserveHEIC: preserveHEIC)
                composerPhotos.append(processed)
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func addImportedFiles(_ urls: [URL]) async {
        let slotsLeft = max(0, 2 - composerPhotos.count)
        guard slotsLeft > 0 else {
            showToast("每篇日志最多 2 张照片", isError: true)
            return
        }

        isProcessingPhotos = true
        defer { isProcessingPhotos = false }

        for url in urls.prefix(slotsLeft) {
            do {
                let processed = try await PhotoProcessor.process(fileURL: url, preserveHEIC: preserveHEIC)
                composerPhotos.append(processed)
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func convertLocalPhotoToWebFormat(id: UUID) async {
        guard let photo = composerPhotos.first(where: { $0.id == id }) else { return }
        isProcessingPhotos = true
        defer { isProcessingPhotos = false }
        do {
            let converted = try await PhotoProcessor.reprocessForWeb(photo: photo)
            if let idx = composerPhotos.firstIndex(where: { $0.id == id }) {
                composerPhotos[idx] = converted
            }
            if case .local(let data, let ext, _, _, _) = converted.source {
                let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                showToast("已转为 \(ext.uppercased())（\(size)）")
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func swapPhotoOrder() {
        guard composerPhotos.count == 2 else { return }
        composerPhotos.swapAt(0, 1)
    }

    func removePhoto(id: UUID) {
        composerPhotos.removeAll { $0.id == id }
    }

    func loadPostForEditing(_ post: JournalPostEntry) {
        suppressDraftSave = true
        if let parsedDate = JournalMarkdown.date(from: post.isoDate) {
            composerDate = parsedDate
        }
        editingOriginalDate = post.isoDate
        editingOriginalYear = post.year
        composerPhotos = post.images.map { img in
            ComposerPhoto(alt: img.alt, source: .existing(remoteURL: img.url), originalFileName: nil)
        }
        composerLead = post.lead
        composerBody = post.body
        suppressDraftSave = false
        scheduleDraftSave()
        selectedTab = .write
        showToast("已载入 \(post.isoDate)，修改后可直接更新发布")
    }

    func resetComposer(clearSavedDraft: Bool = true) {
        suppressDraftSave = true
        composerDate = Date()
        editingOriginalDate = nil
        editingOriginalYear = nil
        composerPhotos = []
        composerLead = ""
        composerBody = ""
        suppressDraftSave = false
        if clearSavedDraft {
            DraftStore.clear()
        }
    }

    // MARK: - Publish & Delete

    func publishCurrentPost() async {
        guard let token = KeychainStore.loadToken() else {
            showSettingsSheet = true
            showToast("请先配置 GitHub 令牌", isError: true)
            return
        }

        let errors = composerValidationErrors
        if let first = errors.first {
            showToast(first, isError: true)
            return
        }

        let targetDate = composerISODate
        guard let targetYear = JournalMarkdown.year(from: targetDate) else { return }

        deployState = .publishing(step: "拉取仓库最新状态…")

        do {
            // 1. Fetch latest HEAD + baseTreeSHA
            let head = try await github.fetchHeadCommitSHA(token: token, config: repoConfig)

            // 2. Fetch latest content/YYYY.md so PC edits are never clobbered
            let targetFilePath = "content/\(targetYear).md"
            let latestSource = try await github.fetchFileText(
                path: targetFilePath,
                ref: head.commitSHA,
                token: token,
                config: repoConfig
            )
            let targetDoc: YearDocument
            if let latestSource {
                targetDoc = JournalMarkdown.parse(source: latestSource, year: targetYear)
            } else {
                targetDoc = YearDocument(year: targetYear, filePath: targetFilePath, preamble: "# \(targetYear)", posts: [])
            }

            // Re-check date collision against fresh remote state
            if targetDoc.posts.contains(where: { $0.isoDate == targetDate }) && editingOriginalDate != targetDate {
                deployState = .idle
                showToast("远端已存在 \(targetDate) 的日志，已同步最新目录。", isError: true)
                await refreshArchive(silent: true)
                return
            }

            // 3. Prepare photo uploads (checking existing filenames in public/images/YYYY)
            var existingNames = try await github.fetchImageNames(
                year: targetYear,
                ref: head.commitSHA,
                token: token,
                config: repoConfig
            )

            var atomicChanges: [AtomicFileChange] = []
            var finalImages: [JournalImageRef] = []

            for (index, photo) in composerPhotos.prefix(2).enumerated() {
                switch photo.source {
                case .existing(let remoteURL):
                    finalImages.append(JournalImageRef(alt: photo.alt, url: remoteURL))

                case .local(let data, let ext, _, _, _):
                    let fileName = PhotoProcessor.uniqueFileName(
                        isoDate: targetDate,
                        slotIndex: index,
                        ext: ext,
                        existingNames: existingNames
                    )
                    existingNames.insert(fileName)
                    let repoPath = "public/images/\(targetYear)/\(fileName)"
                    let publicURL = "/images/\(targetYear)/\(fileName)"
                    atomicChanges.append(AtomicFileChange(path: repoPath, action: .upsertBinary(data)))
                    finalImages.append(JournalImageRef(alt: photo.alt, url: publicURL))
                }
            }

            // 4. Update target year Markdown
            let replacingInSameYear = (editingOriginalYear == targetYear) ? editingOriginalDate : nil
            let updatedTargetMarkdown = JournalMarkdown.upserting(
                postDate: targetDate,
                replacingDate: replacingInSameYear,
                images: finalImages,
                lead: composerLead,
                body: composerBody,
                into: targetDoc
            )
            atomicChanges.append(AtomicFileChange(path: targetFilePath, action: .upsertText(updatedTargetMarkdown)))

            // 5. If editing moved a post across years, remove it from the old year file too
            if let oldYear = editingOriginalYear,
               let oldDate = editingOriginalDate,
               oldYear != targetYear {
                let oldPath = "content/\(oldYear).md"
                if let oldSource = try await github.fetchFileText(
                    path: oldPath,
                    ref: head.commitSHA,
                    token: token,
                    config: repoConfig
                ) {
                    let oldDoc = JournalMarkdown.parse(source: oldSource, year: oldYear)
                    let cleanedOld = JournalMarkdown.deleting(date: oldDate, from: oldDoc)
                    atomicChanges.append(AtomicFileChange(path: oldPath, action: .upsertText(cleanedOld)))
                }
            }

            let commitMessage = editingOriginalDate != nil
                ? "journal: update \(targetDate)"
                : "journal: add \(targetDate)"

            // 6. Single atomic commit
            let newCommitSHA = try await github.commitAtomically(
                changes: atomicChanges,
                parentCommitSHA: head.commitSHA,
                baseTreeSHA: head.treeSHA,
                message: commitMessage,
                token: token,
                config: repoConfig
            ) { [weak self] step in
                Task { @MainActor in
                    self?.deployState = .publishing(step: step)
                }
            }

            // 7. Reset draft, refresh archive, and poll GitHub Pages deployment
            resetComposer(clearSavedDraft: true)
            deployState = .deploying(commitSHA: newCommitSHA, statusLabel: "部署排队中…")
            showToast("已提交至 GitHub，正在自动构建站点…")

            await refreshArchive(silent: true)
            startDeploymentPolling(commitSHA: newCommitSHA)
        } catch {
            deployState = .failed(message: error.localizedDescription)
            showToast(error.localizedDescription, isError: true)
        }
    }

    func deletePost(_ post: JournalPostEntry, deleteUnreferencedImages: Bool) async {
        guard let token = KeychainStore.loadToken() else {
            showSettingsSheet = true
            showToast("请先配置 GitHub 令牌", isError: true)
            return
        }

        deployState = .publishing(step: "正在删除 \(post.isoDate)…")

        do {
            let head = try await github.fetchHeadCommitSHA(token: token, config: repoConfig)
            let filePath = "content/\(post.year).md"
            guard let source = try await github.fetchFileText(
                path: filePath,
                ref: head.commitSHA,
                token: token,
                config: repoConfig
            ) else {
                deployState = .idle
                showToast("未找到 \(filePath)", isError: true)
                return
            }

            let doc = JournalMarkdown.parse(source: source, year: post.year)
            let updatedMarkdown = JournalMarkdown.deleting(date: post.isoDate, from: doc)

            var changes: [AtomicFileChange] = [
                AtomicFileChange(path: filePath, action: .upsertText(updatedMarkdown))
            ]

            if deleteUnreferencedImages {
                let remainingTexts = yearDocuments.values
                    .flatMap { $0.posts }
                    .filter { $0.isoDate != post.isoDate }
                    .map { $0.rawSection }
                    .joined(separator: "\n")

                for img in post.images {
                    if img.url.hasPrefix("/images/"), !remainingTexts.contains(img.url) {
                        let repoImagePath = "public" + img.url
                        changes.append(AtomicFileChange(path: repoImagePath, action: .delete))
                    }
                }
            }

            let newCommitSHA = try await github.commitAtomically(
                changes: changes,
                parentCommitSHA: head.commitSHA,
                baseTreeSHA: head.treeSHA,
                message: "journal: delete \(post.isoDate)",
                token: token,
                config: repoConfig
            ) { [weak self] step in
                Task { @MainActor in
                    self?.deployState = .publishing(step: step)
                }
            }

            if editingOriginalDate == post.isoDate {
                resetComposer(clearSavedDraft: true)
            }

            deployState = .deploying(commitSHA: newCommitSHA, statusLabel: "重新构建中…")
            showToast("已删除 \(post.isoDate)，站点重新构建中")
            await refreshArchive(silent: true)
            startDeploymentPolling(commitSHA: newCommitSHA)
        } catch {
            deployState = .failed(message: error.localizedDescription)
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Deployment Polling

    private func startDeploymentPolling(commitSHA: String) {
        pollTask?.cancel()
        let token = KeychainStore.loadToken()
        let config = repoConfig

        pollTask = Task { [weak self] in
            guard let self else { return }
            for attempt in 0..<45 {
                try? await Task.sleep(nanoseconds: attempt == 0 ? 4_000_000_000 : 5_000_000_000)
                if Task.isCancelled { return }

                if let run = await self.github.fetchWorkflowRun(forCommitSHA: commitSHA, token: token, config: config) {
                    switch run.status {
                    case "queued", "waiting", "pending":
                        self.deployState = .deploying(commitSHA: commitSHA, statusLabel: "部署排队中…")
                    case "in_progress":
                        self.deployState = .deploying(commitSHA: commitSHA, statusLabel: "Pages 构建中…")
                    case "completed":
                        if run.conclusion == "success" {
                            self.deployState = .live(commitSHA: commitSHA)
                            self.webReloadToken = UUID()
                            self.showToast("站点已更新上线")
                        } else {
                            self.deployState = .failed(message: "Pages 构建未成功（\(run.conclusion ?? "unknown")）")
                            self.showToast("Pages 构建失败，请在 GitHub Actions 查看日志", isError: true)
                        }
                        return
                    default:
                        break
                    }
                }
            }
            self.deployState = .live(commitSHA: commitSHA)
        }
    }

    // MARK: - Drafts & Persistence

    private func scheduleDraftSave() {
        guard !suppressDraftSave else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self, !Task.isCancelled else { return }
            let isBlankNew = self.editingOriginalDate == nil
                && self.composerPhotos.isEmpty
                && self.composerLead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && self.composerBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isBlankNew {
                DraftStore.clear()
            } else {
                DraftStore.save(
                    isoDate: self.composerISODate,
                    editingOriginalDate: self.editingOriginalDate,
                    editingOriginalYear: self.editingOriginalYear,
                    lead: self.composerLead,
                    body: self.composerBody,
                    preserveHEIC: self.preserveHEIC,
                    photos: self.composerPhotos
                )
            }
        }
    }

    private func restoreDraftIfPresent() {
        guard let restored = DraftStore.load() else { return }
        suppressDraftSave = true
        if let d = JournalMarkdown.date(from: restored.draft.isoDate) {
            composerDate = d
        }
        editingOriginalDate = restored.draft.editingOriginalDate
        editingOriginalYear = restored.draft.editingOriginalYear
        composerLead = restored.draft.lead
        composerBody = restored.draft.body
        preserveHEIC = restored.draft.preserveHEIC
        composerPhotos = restored.photos
        suppressDraftSave = false
    }

    private func saveRepoConfig() {
        if let data = try? JSONEncoder().encode(repoConfig) {
            UserDefaults.standard.set(data, forKey: Self.configKey)
        }
    }

    func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            toast = ToastMessage(text: text, isError: isError)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: isError ? 4_500_000_000 : 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                self?.toast = nil
            }
        }
    }
}
