import Foundation

/// Parses and serializes `content/YYYY.md` strictly matching `src/lib/journal.ts`.
enum JournalMarkdown {
    private static let headingRegex = try! NSRegularExpression(
        pattern: #"^##\s+(\d{4}-\d{2}-\d{2})\s*$"#,
        options: []
    )
    private static let imageLineRegex = try! NSRegularExpression(
        pattern: #"^!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)\s*$"#,
        options: []
    )
    private static let inlineImageRegex = try! NSRegularExpression(
        pattern: #"!\[[^\]]*\]\([^)]+\)"#,
        options: []
    )

    static let isoDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dateString(from date: Date) -> String {
        isoDateFormatter.string(from: date)
    }

    static func date(from isoString: String) -> Date? {
        isoDateFormatter.date(from: isoString)
    }

    static func year(from isoString: String) -> Int? {
        guard isoString.count >= 4 else { return nil }
        return Int(isoString.prefix(4))
    }

    /// Parses a year Markdown file, ignoring HTML comment blocks (`<!-- ... -->`) when locating `## YYYY-MM-DD`.
    static func parse(source: String, year: Int) -> YearDocument {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var inHTMLComment = false
        var headingIndices: [(lineIndex: Int, isoDate: String)] = []

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inHTMLComment {
                if trimmed.contains("-->") {
                    inHTMLComment = false
                }
                continue
            }
            if trimmed.hasPrefix("<!--") {
                if !trimmed.contains("-->") {
                    inHTMLComment = true
                }
                continue
            }
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            if let match = headingRegex.firstMatch(in: line, options: [], range: range),
               match.numberOfRanges >= 2 {
                let dateStr = nsLine.substring(with: match.range(at: 1))
                headingIndices.append((idx, dateStr))
            }
        }

        let filePath = "content/\(year).md"

        guard let firstHeading = headingIndices.first else {
            let preamble = normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "# \(year)"
                : normalized.trimmingCharacters(in: .newlines)
            return YearDocument(year: year, filePath: filePath, preamble: preamble, posts: [])
        }

        let preambleLines = Array(lines[0..<firstHeading.lineIndex])
        let preamble = preambleLines.joined(separator: "\n").trimmingCharacters(in: .newlines)

        var posts: [JournalPostEntry] = []
        for i in 0..<headingIndices.count {
            let start = headingIndices[i].lineIndex
            let end = (i + 1 < headingIndices.count) ? headingIndices[i + 1].lineIndex : lines.count
            let isoDate = headingIndices[i].isoDate
            let sectionLines = Array(lines[start..<end])
            let rawSection = sectionLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

            let parsed = parsePostSection(isoDate: isoDate, year: year, sectionLines: sectionLines, rawSection: rawSection)
            posts.append(parsed)
        }

        posts.sort { $0.isoDate > $1.isoDate }
        return YearDocument(year: year, filePath: filePath, preamble: preamble, posts: posts)
    }

    private static func parsePostSection(
        isoDate: String,
        year: Int,
        sectionLines: [String],
        rawSection: String
    ) -> JournalPostEntry {
        // Drop the `## YYYY-MM-DD` line
        let contentLines = Array(sectionLines.dropFirst())
        var cursor = 0

        // Skip leading blank lines
        while cursor < contentLines.count && contentLines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
            cursor += 1
        }

        // Collect leading consecutive image lines (allowing blank lines between 2 image paragraphs)
        var images: [JournalImageRef] = []
        while cursor < contentLines.count {
            let trimmed = contentLines[cursor].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                // Peek ahead to see if next non-empty line is another image
                var lookahead = cursor + 1
                while lookahead < contentLines.count && contentLines[lookahead].trimmingCharacters(in: .whitespaces).isEmpty {
                    lookahead += 1
                }
                if lookahead < contentLines.count, matchImage(line: contentLines[lookahead]) != nil {
                    cursor = lookahead
                    continue
                } else {
                    break
                }
            }
            if let img = matchImage(line: trimmed) {
                images.append(img)
                cursor += 1
            } else {
                break
            }
        }

        // Remaining text split into paragraphs (blank-line delimited)
        let remainingText = contentLines[cursor...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if remainingText.isEmpty {
            return JournalPostEntry(isoDate: isoDate, year: year, images: images, lead: "", body: "", rawSection: rawSection)
        }

        let blocks = splitParagraphBlocks(remainingText)
        let lead = blocks.first ?? ""
        let body = blocks.dropFirst().joined(separator: "\n\n")

        return JournalPostEntry(
            isoDate: isoDate,
            year: year,
            images: images,
            lead: lead,
            body: body,
            rawSection: rawSection
        )
    }

    private static func matchImage(line: String) -> JournalImageRef? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let ns = trimmed as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = imageLineRegex.firstMatch(in: trimmed, options: [], range: range),
              m.numberOfRanges >= 3 else {
            return nil
        }
        return JournalImageRef(
            alt: ns.substring(with: m.range(at: 1)),
            url: ns.substring(with: m.range(at: 2))
        )
    }

    private static func splitParagraphBlocks(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [String] = []
        var current: [String] = []

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    blocks.append(current.joined(separator: "\n"))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            blocks.append(current.joined(separator: "\n"))
        }
        return blocks
    }

    /// Formats a single post section strictly conforming to `src/lib/journal.ts`.
    static func formatPost(
        isoDate: String,
        images: [JournalImageRef],
        lead: String,
        body: String
    ) -> String {
        var parts: [String] = ["## \(isoDate)"]

        let cleanImages = images.prefix(2).map { img -> String in
            let safeAlt = img.alt
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "]", with: "）")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return "![\(safeAlt)](\(img.url))"
        }
        if !cleanImages.isEmpty {
            parts.append(cleanImages.joined(separator: "\n"))
        }

        let cleanLead = lead.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanLead.isEmpty {
            parts.append(cleanLead)
        }

        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBody.isEmpty {
            parts.append(cleanBody)
        }

        return parts.joined(separator: "\n\n")
    }

    /// Upserts a post into a `YearDocument`, preserving all other posts byte-for-byte.
    static func upserting(
        postDate: String,
        replacingDate: String?,
        images: [JournalImageRef],
        lead: String,
        body: String,
        into document: YearDocument
    ) -> String {
        let formatted = formatPost(isoDate: postDate, images: images, lead: lead, body: body)
        let newEntry = JournalPostEntry(
            isoDate: postDate,
            year: document.year,
            images: images,
            lead: lead,
            body: body,
            rawSection: formatted
        )

        var updatedPosts = document.posts.filter { entry in
            entry.isoDate != postDate && entry.isoDate != replacingDate
        }
        updatedPosts.append(newEntry)
        updatedPosts.sort { $0.isoDate > $1.isoDate }

        return renderDocument(preamble: document.preamble, year: document.year, posts: updatedPosts)
    }

    /// Removes a post from a `YearDocument`, preserving all other posts byte-for-byte.
    static func deleting(date isoDate: String, from document: YearDocument) -> String {
        let remaining = document.posts.filter { $0.isoDate != isoDate }
        return renderDocument(preamble: document.preamble, year: document.year, posts: remaining)
    }

    private static func renderDocument(preamble: String, year: Int, posts: [JournalPostEntry]) -> String {
        let basePreamble = preamble.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "# \(year)"
            : preamble.trimmingCharacters(in: .newlines)

        if posts.isEmpty {
            return basePreamble + "\n"
        }

        let sections = posts.map { $0.rawSection.trimmingCharacters(in: .whitespacesAndNewlines) }
        return basePreamble + "\n\n" + sections.joined(separator: "\n\n\n") + "\n"
    }

    /// Validates composer input against `src/lib/journal.ts` constraints before publishing.
    static func validate(
        isoDate: String,
        imagesCount: Int,
        lead: String,
        body: String,
        existingDates: Set<String>,
        editingOriginalDate: String?
    ) -> [String] {
        var errors: [String] = []

        if date(from: isoDate) == nil {
            errors.append("日期格式无效，必须为 YYYY-MM-DD。")
        }

        if imagesCount > 2 {
            errors.append("每篇日志最多允许 2 张图片。")
        }

        if existingDates.contains(isoDate) && editingOriginalDate != isoDate {
            errors.append("日期 \(isoDate) 已存在日志，请改选其他日期或点击上方转为编辑该篇。")
        }

        let combinedText = lead + "\n" + body
        let nsText = combinedText as NSString
        if inlineImageRegex.firstMatch(in: combinedText, options: [], range: NSRange(location: 0, length: nsText.length)) != nil {
            errors.append("正文和导语中不能插入 Markdown 图片语法，图片请通过左侧照片槽位上传。")
        }

        // Prevent accidental H2 (`## `) inside lead or body which `journal.ts` reserves exclusively for dates
        for line in combinedText.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                errors.append("正文不能使用二级标题（##），小标题请使用三级标题（###）。")
                break
            }
        }

        if imagesCount == 0 &&
            lead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("请至少添加照片或写一段文字。")
        }

        return errors
    }
}
