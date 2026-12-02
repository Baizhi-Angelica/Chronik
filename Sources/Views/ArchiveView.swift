import SwiftUI

struct ArchiveView: View {
    @EnvironmentObject private var store: AppStore

    @State private var selectedYear: Int? = nil // nil = ALL
    @State private var searchText: String = ""
    @State private var postToDelete: JournalPostEntry? = nil

    private var filteredPosts: [JournalPostEntry] {
        let base = store.allPosts.filter { post in
            if let y = selectedYear, post.year != y { return false }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if query.isEmpty { return true }
            return post.isoDate.localizedCaseInsensitiveContains(query)
                || post.lead.localizedCaseInsensitiveContains(query)
                || post.body.localizedCaseInsensitiveContains(query)
                || post.images.contains(where: { $0.alt.localizedCaseInsensitiveContains(query) })
        }
        return base
    }

    var body: some View {
        VStack(spacing: 0) {
            // Swiss Filter & Search Strip
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    yearChip(label: "全部", year: nil)
                    ForEach(store.availableYears, id: \.self) { year in
                        yearChip(label: "\(year)", year: year)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(SwissPalette.inkSoft)
                    TextField("搜索日期或文字…", text: $searchText)
                        .font(.system(size: 13))
                        .frame(width: 200)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SwissPalette.paperInput)
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))

                Button {
                    Task { await store.refreshArchive(silent: false) }
                } label: {
                    HStack(spacing: 5) {
                        if store.isLoadingArchive {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12))
                        }
                        Text("同步")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(SwissOutlineButtonStyle())
                .disabled(store.isLoadingArchive)
            }
            .padding(.horizontal, 24)
            .frame(height: 54)
            .background(SwissPalette.paperRaised)

            SwissRule()

            if store.isLoadingArchive && store.allPosts.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    SwissLabel(text: "LOADING ARCHIVE FROM GITHUB…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.archiveError, store.allPosts.isEmpty {
                VStack(spacing: 14) {
                    Text("无法同步日志目录")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(SwissPalette.inkSoft)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("重试") {
                        Task { await store.refreshArchive(silent: false) }
                    }
                    .buttonStyle(SwissPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredPosts.isEmpty {
                VStack(spacing: 12) {
                    SwissLabel(text: "NO MATCHING ENTRIES")
                    Text("没有找到符合条件的日志。")
                        .font(.system(size: 14))
                        .foregroundStyle(SwissPalette.inkSoft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // Table column header
                        HStack {
                            SwissLabel(text: "DATE")
                                .frame(width: 118, alignment: .leading)
                            SwissLabel(text: "ENTRY · \(filteredPosts.count) 篇")
                            Spacer()
                            SwissLabel(text: "ACTION")
                                .frame(width: 148, alignment: .trailing)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(SwissPalette.paper)

                        SwissRule(strong: true)

                        ForEach(filteredPosts) { post in
                            ArchiveRowView(
                                post: post,
                                siteURL: store.repoConfig.siteURL,
                                isBeingEdited: store.editingOriginalDate == post.isoDate,
                                onEdit: {
                                    store.loadPostForEditing(post)
                                },
                                onDelete: {
                                    postToDelete = post
                                }
                            )
                            SwissRule()
                        }
                    }
                    .frame(maxWidth: 1040)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(SwissPalette.paper)
        .confirmationDialog(
            "删除 \(postToDelete?.isoDate ?? "") 的日志？",
            isPresented: Binding(
                get: { postToDelete != nil },
                set: { if !$0 { postToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = postToDelete {
                Button("删除日志并清理仅本篇使用的图片", role: .destructive) {
                    postToDelete = nil
                    Task { await store.deletePost(target, deleteUnreferencedImages: true) }
                }
                Button("仅删除文字条目（保留仓库图片）", role: .destructive) {
                    postToDelete = nil
                    Task { await store.deletePost(target, deleteUnreferencedImages: false) }
                }
                Button("取消", role: .cancel) {
                    postToDelete = nil
                }
            }
        }
    }

    private func yearChip(label: String, year: Int?) -> some View {
        let active = selectedYear == year
        return Button {
            selectedYear = year
        } label: {
            Text(label)
                .font(.system(size: 12, weight: active ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(active ? SwissPalette.paper : SwissPalette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? SwissPalette.ink : Color.clear)
                .overlay(Rectangle().strokeBorder(active ? SwissPalette.ink : SwissPalette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct ArchiveRowView: View {
    let post: JournalPostEntry
    let siteURL: URL
    let isBeingEdited: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            // Column 1: Date & photo count
            VStack(alignment: .leading, spacing: 5) {
                Text(post.displayDate)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isBeingEdited ? SwissPalette.accent : SwissPalette.ink)
                Text("\(post.images.count) 张照片")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SwissPalette.inkSoft)
            }
            .frame(width: 100, alignment: .leading)

            // Column 2: Thumbnail (if present)
            if let firstImage = post.images.first,
               let url = URL(string: firstImage.url, relativeTo: siteURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Rectangle().fill(SwissPalette.paperRaised)
                    }
                }
                .frame(width: 74, height: 54)
                .clipped()
                .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
            }

            // Column 3: Excerpt & alt caption
            VStack(alignment: .leading, spacing: 5) {
                if let firstAlt = post.images.first?.alt, !firstAlt.isEmpty {
                    Text(firstAlt)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SwissPalette.ink)
                        .lineLimit(1)
                }
                Text(post.excerpt.isEmpty ? "（无正文）" : post.excerpt)
                    .font(.system(size: 13))
                    .foregroundStyle(SwissPalette.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Column 4: Actions
            HStack(spacing: 8) {
                Button("编辑", action: onEdit)
                    .buttonStyle(SwissOutlineButtonStyle(accentBorder: true))

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(SwissPalette.signal)
                        .frame(width: 34, height: 34)
                        .overlay(Rectangle().strokeBorder(SwissPalette.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .background(isBeingEdited ? SwissPalette.accent.opacity(0.06) : SwissPalette.paper)
    }
}
