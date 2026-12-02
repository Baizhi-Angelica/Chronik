import Foundation

struct SavedDraftPhoto: Codable {
    let id: UUID
    let alt: String
    let originalFileName: String?
    let remoteURL: String?
    let localFileName: String?
    let suggestedExtension: String?
    let isHDRHEIC: Bool
    let pixelWidth: Int
    let pixelHeight: Int
}

struct SavedDraft: Codable {
    let isoDate: String
    let editingOriginalDate: String?
    let editingOriginalYear: Int?
    let lead: String
    let body: String
    let preserveHEIC: Bool
    let photos: [SavedDraftPhoto]
    let savedAt: Date
}

enum DraftStore {
    private static var draftDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("ChronikDraft", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var metadataURL: URL {
        draftDirectory.appendingPathComponent("draft.json")
    }

    static func save(
        isoDate: String,
        editingOriginalDate: String?,
        editingOriginalYear: Int?,
        lead: String,
        body: String,
        preserveHEIC: Bool,
        photos: [ComposerPhoto]
    ) {
        let dir = draftDirectory
        var savedPhotos: [SavedDraftPhoto] = []
        var activeFileNames = Set<String>()

        for photo in photos {
            switch photo.source {
            case .existing(let remoteURL):
                savedPhotos.append(SavedDraftPhoto(
                    id: photo.id,
                    alt: photo.alt,
                    originalFileName: photo.originalFileName,
                    remoteURL: remoteURL,
                    localFileName: nil,
                    suggestedExtension: nil,
                    isHDRHEIC: false,
                    pixelWidth: 0,
                    pixelHeight: 0
                ))
            case .local(let data, let ext, let isHDRHEIC, let w, let h):
                let fileName = "\(photo.id.uuidString).\(ext)"
                activeFileNames.insert(fileName)
                let fileURL = dir.appendingPathComponent(fileName)
                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    try? data.write(to: fileURL, options: .atomic)
                }
                savedPhotos.append(SavedDraftPhoto(
                    id: photo.id,
                    alt: photo.alt,
                    originalFileName: photo.originalFileName,
                    remoteURL: nil,
                    localFileName: fileName,
                    suggestedExtension: ext,
                    isHDRHEIC: isHDRHEIC,
                    pixelWidth: w,
                    pixelHeight: h
                ))
            }
        }

        // Prune orphaned draft photo binaries
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for item in contents where item != "draft.json" && !activeFileNames.contains(item) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(item))
            }
        }

        let payload = SavedDraft(
            isoDate: isoDate,
            editingOriginalDate: editingOriginalDate,
            editingOriginalYear: editingOriginalYear,
            lead: lead,
            body: body,
            preserveHEIC: preserveHEIC,
            photos: savedPhotos,
            savedAt: Date()
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            try? encoded.write(to: metadataURL, options: .atomic)
        }
    }

    static func load() -> (draft: SavedDraft, photos: [ComposerPhoto])? {
        guard let data = try? Data(contentsOf: metadataURL),
              let draft = try? JSONDecoder().decode(SavedDraft.self, from: data) else {
            return nil
        }

        let dir = draftDirectory
        var restoredPhotos: [ComposerPhoto] = []
        for item in draft.photos {
            if let remoteURL = item.remoteURL {
                restoredPhotos.append(ComposerPhoto(
                    id: item.id,
                    alt: item.alt,
                    source: .existing(remoteURL: remoteURL),
                    originalFileName: item.originalFileName
                ))
            } else if let localName = item.localFileName,
                      let imgData = try? Data(contentsOf: dir.appendingPathComponent(localName)) {
                restoredPhotos.append(ComposerPhoto(
                    id: item.id,
                    alt: item.alt,
                    source: .local(
                        data: imgData,
                        suggestedExtension: item.suggestedExtension ?? "jpg",
                        isHDRHEIC: item.isHDRHEIC,
                        pixelWidth: item.pixelWidth,
                        pixelHeight: item.pixelHeight
                    ),
                    originalFileName: item.originalFileName
                ))
            }
        }
        return (draft, restoredPhotos)
    }

    static func clear() {
        let dir = draftDirectory
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for item in contents {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(item))
            }
        }
    }
}
