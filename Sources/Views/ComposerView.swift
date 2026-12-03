import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    @EnvironmentObject private var store: AppStore

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter: Bool = false
    @State private var showPreviewSheet: Bool = false
    @State private var showClearConfirm: Bool = false

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 860

            VStack(spacing: 0) {
                composerHeaderBar

                SwissRule()

                if isWide {
                    HStack(spacing: 0) {
                        ScrollView {
                            leftColumn
                                .padding(24)
                        }
                        .frame(width: min(410, geo.size.width * 0.40))

                        SwissVerticalRule()

                        ScrollView {
                            rightColumn
                                .padding(28)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            leftColumn
                            SwissRule()
                            rightColumn
                        }
                        .padding(20)
                    }
                }
            }
            .background(SwissPalette.paper)
        }
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let batch = newItems
            pickerItems = []
            Task {
                await store.addPickedPhotos(batch)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image, .heic, .jpeg, .png],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await store.addImportedFiles(urls) }
            case .failure(let error):
                store.showToast("打开文件失败：\(error.localizedDescription)", isError: true)
            }
        }
        .sheet(isPresented: $showPreviewSheet) {
            ComposerPreviewSheet(
                isoDate: store.composerISODate,
                photos: store.composerPhotos,
                lead: store.composerLead,
                bodyText: store.composerBody,
                siteURL: store.repoConfig.siteURL
            )
        }
        .confirmationDialog("清空当前草稿？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空并新建空白日志", role: .destructive) {
                store.resetComposer(clearSavedDraft: true)
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Sub-Header Action Bar

    private var composerHeaderBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                if let editingDate = store.editingOriginalDate {
                    SwissLabel(text: "EDITING ENTRY · \(editingDate)", color: SwissPalette.accent)
                } else {
                    SwissLabel(text: "NEW ENTRY · AUTO-SAVED DRAFT")
                }
            }

            Spacer()

            Button {
                showPreviewSheet = true
            } label: {
                Label("排版预览", systemImage: "eye")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(SwissOutlineButtonStyle())

            Button {
                showClearConfirm = true
            } label: {
                Text(store.editingOriginalDate != nil ? "退出编辑" : "清空")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(SwissOutlineButtonStyle())

            Button {
                if !store.hasToken {
                    store.showSettingsSheet = true
                    return
                }
                Task { await store.publishCurrentPost() }
            } label: {
                HStack(spacing: 7) {
                    if store.isPublishing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(SwissPalette.paper)
                    }
                    Text(publishButtonTitle)
                }
            }
            .buttonStyle(SwissPrimaryButtonStyle())
            .disabled(store.hasToken && !store.canPublish)
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
        .background(SwissPalette.paperRaised)
    }

    private var publishButtonTitle: String {
        if !store.hasToken {
            return "先连接 GitHub"
        }
        if case .publishing(let step) = store.deployState {
            return step
        }
        return store.editingOriginalDate != nil ? "保存修改并发布" : "发布到站点"
    }

    // MARK: - Left Column: Date & Photos

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Date Block
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SwissLabel(text: "01 / 日期 · DATE")
                    Spacer()
                    Text(store.composerISODate.replacingOccurrences(of: "-", with: "·"))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SwissPalette.ink)
                }

                HStack {
                    DatePicker(
                        "日志日期",
                        selection: $store.composerDate,
                        displayedComponents: [.date]
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .environment(\.locale, Locale(identifier: "zh_CN"))

                    Spacer()

                    Button("今天") {
                        store.composerDate = Date()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwissPalette.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))

                if let conflict = store.conflictingPostForCurrentDate {
                    HStack(alignment: .center, spacing: 10) {
                        Text("日期 \(conflict.isoDate) 已有日志")
                            .font(.system(size: 12))
                            .foregroundStyle(SwissPalette.signal)
                        Spacer()
                        Button("载入并编辑") {
                            store.loadPostForEditing(conflict)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .overlay(Rectangle().strokeBorder(SwissPalette.lineStrong, lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(SwissPalette.signal.opacity(0.08))
                    .overlay(Rectangle().strokeBorder(SwissPalette.signal.opacity(0.4), lineWidth: 1))
                }
            }

            SwissRule()

            // Photos Block
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SwissLabel(text: "02 / 照片 · PHOTOS (\(store.composerPhotos.count)/2)")
                    Spacer()
                    if store.composerPhotos.count == 2 {
                        Button {
                            store.swapPhotoOrder()
                        } label: {
                            Label("互换顺序", systemImage: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(SwissPalette.inkSoft)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // HEIC HDR preservation switch
                Toggle(isOn: $store.preserveHEIC) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("保留 HEIC 原图（HDR）")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(SwissPalette.ink)
                        Text("关闭则按原尺寸转为 WebP（不缩放分辨率，保持 ≥ 2 MB 画质底线，≤ 2 MB 保留原图）")
                            .font(.system(size: 11))
                            .foregroundStyle(SwissPalette.inkSoft)
                    }
                }
                .tint(SwissPalette.accent)
                .padding(12)
                .background(SwissPalette.paperRaised)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))

                // Existing / Selected Photo Cards
                ForEach(Array(store.composerPhotos.enumerated()), id: \.element.id) { index, photo in
                    PhotoSlotCard(
                        index: index,
                        photo: photo,
                        siteURL: store.repoConfig.siteURL,
                        isProcessing: store.isProcessingPhotos,
                        altBinding: Binding(
                            get: {
                                store.composerPhotos.first(where: { $0.id == photo.id })?.alt ?? ""
                            },
                            set: { newValue in
                                if let idx = store.composerPhotos.firstIndex(where: { $0.id == photo.id }) {
                                    store.composerPhotos[idx].alt = newValue
                                }
                            }
                        ),
                        onConvertToWeb: {
                            Task { await store.convertLocalPhotoToWebFormat(id: photo.id) }
                        },
                        onRemove: {
                            store.removePhoto(id: photo.id)
                        }
                    )
                }

                // Add Photo Controls (shown while count < 2)
                if store.composerPhotos.count < 2 {
                    HStack(spacing: 10) {
                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: max(1, 2 - store.composerPhotos.count),
                            matching: .images,
                            preferredItemEncoding: .current
                        ) {
                            HStack(spacing: 8) {
                                if store.isProcessingPhotos {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "photo.on.rectangle.angled")
                                        .font(.system(size: 13))
                                }
                                Text(store.isProcessingPhotos ? "处理图片中…" : "从相册选取")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(SwissPalette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(SwissPalette.paperInput)
                            .overlay(
                                Rectangle()
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                    .foregroundStyle(SwissPalette.lineStrong)
                            )
                        }
                        .disabled(store.isProcessingPhotos)

                        Button {
                            showFileImporter = true
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 13))
                                Text("文件")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(SwissPalette.ink)
                            .frame(width: 68, height: 48)
                            .background(SwissPalette.paperInput)
                            .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isProcessingPhotos)
                    }
                }
            }

            // Pre-flight validation feedback
            if !store.composerValidationErrors.isEmpty {
                SwissRule()
                VStack(alignment: .leading, spacing: 6) {
                    SwissLabel(text: "发布前检查", color: SwissPalette.signal)
                    ForEach(store.composerValidationErrors, id: \.self) { err in
                        Text("· \(err)")
                            .font(.system(size: 12))
                            .foregroundStyle(SwissPalette.signal)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SwissPalette.signal.opacity(0.06))
                .overlay(Rectangle().strokeBorder(SwissPalette.signal.opacity(0.35), lineWidth: 1))
            }
        }
    }

    // MARK: - Right Column: Lead & Body Editors

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 24) {
            // Lead Paragraph
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SwissLabel(text: "03 / 导语 · LEAD PARAGRAPH")
                    Spacer()
                    Text("桌面端排在照片右侧")
                        .font(.system(size: 11))
                        .foregroundStyle(SwissPalette.inkSoft)
                }

                ZStack(alignment: .topLeading) {
                    if store.composerLead.isEmpty {
                        Text("写下这张照片最想先说的一句话或一段开场白…")
                            .font(.system(size: 16))
                            .foregroundStyle(SwissPalette.inkSoft.opacity(0.55))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $store.composerLead)
                        .font(.system(size: 16))
                        .lineSpacing(6)
                        .foregroundStyle(SwissPalette.ink)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .frame(minHeight: 116)
                }
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
            }

            // Body Markdown
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SwissLabel(text: "04 / 正文 · BODY MARKDOWN")
                    Spacer()
                    Text("\(totalCharacterCount) 字")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(SwissPalette.inkSoft)
                }

                // Minimalist Markdown Helper Strip
                HStack(spacing: 6) {
                    markdownChip("### 小标题") {
                        appendSnippet("\n\n### 小标题\n\n")
                    }
                    markdownChip("加粗") {
                        appendSnippet("**文字**")
                    }
                    markdownChip("引用") {
                        appendSnippet("\n\n> ")
                    }
                    markdownChip("链接") {
                        appendSnippet("[说明文字](https://)")
                    }
                    markdownChip("列表") {
                        appendSnippet("\n- ")
                    }
                    Spacer()
                }

                ZStack(alignment: .topLeading) {
                    if store.composerBody.isEmpty {
                        Text("后续正文排在照片下方。支持普通 Markdown（强调、引用、链接、列表、### 三级小标题）。")
                            .font(.system(size: 15))
                            .foregroundStyle(SwissPalette.inkSoft.opacity(0.55))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $store.composerBody)
                        .font(.system(size: 15))
                        .lineSpacing(7)
                        .foregroundStyle(SwissPalette.ink)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .frame(minHeight: 340)
                }
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
            }
        }
    }

    private var totalCharacterCount: Int {
        store.composerLead.trimmingCharacters(in: .whitespacesAndNewlines).count +
            store.composerBody.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private func markdownChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(SwissPalette.ink)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(SwissPalette.paperRaised)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func appendSnippet(_ snippet: String) {
        if store.composerBody.isEmpty {
            store.composerBody = snippet.trimmingCharacters(in: .newlines)
        } else {
            store.composerBody += snippet
        }
    }
}

// MARK: - Photo Slot Card

private struct PhotoSlotCard: View {
    let index: Int
    let photo: ComposerPhoto
    let siteURL: URL
    let isProcessing: Bool
    @Binding var altBinding: String
    let onConvertToWeb: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                thumbnailView
                    .frame(maxWidth: .infinity)
                    .frame(height: 176)
                    .clipped()
                    .background(SwissPalette.paperRaised)

                HStack(spacing: 6) {
                    Text(String(format: "0%d", index + 1))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(SwissPalette.paper)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(SwissPalette.ink.opacity(0.82))

                    Spacer()

                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(SwissPalette.paper)
                            .frame(width: 26, height: 26)
                            .background(SwissPalette.ink.opacity(0.82))
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
            }

            HStack(spacing: 8) {
                Text(photo.badgeText)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SwissPalette.inkSoft)

                Spacer()

                if case .local(_, _, let isHDRHEIC, _, _) = photo.source, isHDRHEIC {
                    Button("转为 WebP") {
                        onConvertToWeb()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(SwissPalette.accent)
                    .buttonStyle(.plain)
                    .disabled(isProcessing)
                }
            }

            TextField("简短的照片说明（alt）", text: $altBinding)
                .font(.system(size: 13))
                .foregroundStyle(SwissPalette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
        }
        .padding(12)
        .background(SwissPalette.paperRaised)
        .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
    }

    @ViewBuilder
    private var thumbnailView: some View {
        switch photo.source {
        case .local(let data, _, _, _, _):
            if let uiImage = LocalThumbnailCache.thumbnail(
                for: photo.id,
                data: data,
                maxPixelSize: CGFloat(ImageRenditions.composerCard)
            ) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(SwissPalette.line)
            }
        case .existing(let remoteURL):
            if let fullURL = URL(string: remoteURL, relativeTo: siteURL)?.absoluteURL {
                CachedRemoteImage(
                    url: fullURL,
                    maxPixelSize: ImageRenditions.composerCard,
                    contentMode: .fill
                ) { failed in
                    if failed {
                        VStack(spacing: 6) {
                            Image(systemName: "photo")
                                .foregroundStyle(SwissPalette.inkSoft)
                            Text(remoteURL)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(SwissPalette.inkSoft)
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
        }
    }
}

// MARK: - Editorial Preview Sheet

private struct ComposerPreviewSheet: View {
    let isoDate: String
    let photos: [ComposerPhoto]
    let lead: String
    let bodyText: String
    let siteURL: URL

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SwissLabel(text: "EDITORIAL PREVIEW · \(isoDate)")
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(SwissOutlineButtonStyle())
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background(SwissPalette.paper)

            SwissRule()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(isoDate)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(SwissPalette.inkSoft)

                    if !photos.isEmpty {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(photos) { photo in
                                VStack(alignment: .leading, spacing: 6) {
                                    previewImage(photo)
                                        .frame(maxWidth: .infinity)
                                        .frame(maxHeight: 340)
                                        .clipped()
                                    if !photo.alt.isEmpty {
                                        Text(photo.alt)
                                            .font(.system(size: 12))
                                            .foregroundStyle(SwissPalette.inkSoft)
                                    }
                                }
                            }
                        }
                    }

                    if !lead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(lead)
                            .font(.system(size: 18, weight: .medium))
                            .lineSpacing(8)
                            .foregroundStyle(SwissPalette.ink)
                    }

                    if !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        SwissRule()
                        Text(bodyText)
                            .font(.system(size: 15))
                            .lineSpacing(8)
                            .foregroundStyle(SwissPalette.ink)
                    }

                    SwissRule()

                    VStack(alignment: .leading, spacing: 8) {
                        SwissLabel(text: "GENERATED MARKDOWN")
                        Text(generatedPreviewMarkdown)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(SwissPalette.inkSoft)
                            .textSelection(.enabled)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SwissPalette.paperRaised)
                            .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
                    }
                }
                .padding(32)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(SwissPalette.paper)
        }
    }

    private var generatedPreviewMarkdown: String {
        let refs = photos.enumerated().map { idx, p -> JournalImageRef in
            switch p.source {
            case .existing(let url):
                return JournalImageRef(alt: p.alt, url: url)
            case .local(_, let ext, _, _, _):
                let year = JournalMarkdown.year(from: isoDate) ?? 2026
                let compact = isoDate.replacingOccurrences(of: "-", with: "")
                return JournalImageRef(alt: p.alt, url: "/images/\(year)/\(compact)-0\(idx + 1).\(ext)")
            }
        }
        return JournalMarkdown.formatPost(isoDate: isoDate, images: refs, lead: lead, body: bodyText)
    }

    @ViewBuilder
    private func previewImage(_ photo: ComposerPhoto) -> some View {
        switch photo.source {
        case .local(let data, _, _, _, _):
            if let img = LocalThumbnailCache.thumbnail(
                for: photo.id,
                data: data,
                maxPixelSize: CGFloat(ImageRenditions.preview)
            ) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
            }
        case .existing(let remoteURL):
            if let url = URL(string: remoteURL, relativeTo: siteURL)?.absoluteURL {
                CachedRemoteImage(
                    url: url,
                    maxPixelSize: ImageRenditions.preview,
                    contentMode: .fit
                ) { _ in
                    Rectangle().fill(SwissPalette.paperRaised).frame(height: 180)
                }
            }
        }
    }
}
