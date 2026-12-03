import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PhotoProcessorError: LocalizedError {
    case unreadableImage
    case encodingFailed
    case tooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "无法读取选中的图片文件。"
        case .encodingFailed:
            return "图片压缩编码失败，请尝试重新选择。"
        case .tooLarge(let bytes):
            let mb = String(format: "%.1f", Double(bytes) / (1024 * 1024))
            return "图片体积过大（\(mb) MB），超过单文件 25 MB 建议上限，请关闭「保留 HEIC 原图」进行压缩。"
        }
    }
}

/// Photo pipeline with full-resolution WebP compression and a 2 MB quality floor:
/// - HEIC/HEIF (when "保留 HEIC 原图" is on) is published unchanged to keep the HDR gain map.
/// - Web photos at or below 2 MB are kept as the original file.
/// - Larger photos are re-encoded to WebP at original pixel dimensions (never resized),
///   stepping quality `88 → 95 → 100` until the result is ≥ 2 MB and smaller than the original.
/// - If WebP would fall below 2 MB even at q100 (or exceed the original size), the original is kept unchanged.
enum PhotoProcessor {
    static let webPQualities: [Float] = [88, 95, 100]
    static let minWebBytes: Int = 2 * 1024 * 1024
    static let fallbackJPEGQuality: CGFloat = 0.92
    static let maxRecommendedBytes: Int = 25 * 1024 * 1024

    /// Loads a photo from `PhotosPickerItem`, optionally preserving raw HEIC/HEIF HDR data.
    static func process(pickerItem: PhotosPickerItem, preserveHEIC: Bool) async throws -> ComposerPhoto {
        let supportedTypes = pickerItem.supportedContentTypes
        let prefersRawHEIC = preserveHEIC && supportedTypes.contains(where: { $0 == .heic || $0 == .heif })

        guard let rawData = try await pickerItem.loadTransferable(type: Data.self) else {
            throw PhotoProcessorError.unreadableImage
        }

        let isHEICBytes = detectHEIC(in: rawData) || (prefersRawHEIC && !isWebCompatible(rawData))
        return try await runInBackground {
            try buildComposerPhoto(
                rawData: rawData,
                isHEICSource: isHEICBytes,
                preserveHEIC: preserveHEIC,
                originalFileName: nil
            )
        }
    }

    /// Loads a photo from a security-scoped file URL (Files app / SD card).
    static func process(fileURL: URL, preserveHEIC: Bool) async throws -> ComposerPhoto {
        let rawData: Data = try {
            let accessed = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { fileURL.stopAccessingSecurityScopedResource() }
            }
            return try Data(contentsOf: fileURL)
        }()
        let ext = fileURL.pathExtension.lowercased()
        let isHEIC = (ext == "heic" || ext == "heif") || detectHEIC(in: rawData)
        let fileName = fileURL.lastPathComponent
        return try await runInBackground {
            try buildComposerPhoto(
                rawData: rawData,
                isHEICSource: isHEIC,
                preserveHEIC: preserveHEIC,
                originalFileName: fileName
            )
        }
    }

    /// Re-encodes a preserved HEIC photo into a web format (original JPG ≤ 2 MB, otherwise WebP ≥ 2 MB).
    static func reprocessForWeb(photo: ComposerPhoto) async throws -> ComposerPhoto {
        guard case .local(let data, _, _, _, _) = photo.source else { return photo }
        let originalFileName = photo.originalFileName
        var updated = try await runInBackground {
            try buildComposerPhoto(
                rawData: data,
                isHEICSource: true,
                preserveHEIC: false,
                originalFileName: originalFileName
            )
        }
        updated.id = photo.id
        updated.alt = photo.alt
        return updated
    }

    private static func runInBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            try work()
        }.value
    }

    private static func buildComposerPhoto(
        rawData: Data,
        isHEICSource: Bool,
        preserveHEIC: Bool,
        originalFileName: String?
    ) throws -> ComposerPhoto {
        let dims = readPixelDimensions(from: rawData)

        // Path 1: Preserve native HEIC/HEIF bytes to keep Apple HDR Gain Map intact (site passthrough rule)
        if isHEICSource && preserveHEIC {
            if rawData.count > maxRecommendedBytes {
                throw PhotoProcessorError.tooLarge(rawData.count)
            }
            return ComposerPhoto(
                alt: "",
                source: .local(
                    data: rawData,
                    suggestedExtension: "HEIC",
                    isHDRHEIC: true,
                    pixelWidth: dims.width,
                    pixelHeight: dims.height
                ),
                originalFileName: originalFileName
            )
        }

        // Path 2: Web pipeline (keep original ≤ 2 MB, otherwise WebP with a 2 MB floor)
        let result = try encodeForWeb(rawData: rawData, isHEICSource: isHEICSource, dims: dims)
        if result.data.count > maxRecommendedBytes {
            throw PhotoProcessorError.tooLarge(result.data.count)
        }

        return ComposerPhoto(
            alt: "",
            source: .local(
                data: result.data,
                suggestedExtension: result.ext,
                isHDRHEIC: false,
                pixelWidth: result.width,
                pixelHeight: result.height
            ),
            originalFileName: originalFileName
        )
    }

    private struct EncodedPhoto {
        let data: Data
        let ext: String
        let width: Int
        let height: Int
    }

    private static func encodeForWeb(
        rawData: Data,
        isHEICSource: Bool,
        dims: (width: Int, height: Int)
    ) throws -> EncodedPhoto {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            throw PhotoProcessorError.unreadableImage
        }

        // Baseline = the "original" the site would keep. Non-web formats (HEIC with preservation off,
        // TIFF, …) become a full-resolution high-quality JPEG first.
        let baseline: EncodedPhoto
        var fullImage: CGImage?
        if !isHEICSource, let ext = webExtension(for: source) {
            baseline = EncodedPhoto(data: rawData, ext: ext, width: dims.width, height: dims.height)
        } else {
            let image = try fullResolutionOrientedImage(from: source, dims: dims)
            fullImage = image
            baseline = EncodedPhoto(
                data: try encodeJPEG(image, quality: fallbackJPEGQuality),
                ext: "jpg",
                width: image.width,
                height: image.height
            )
        }

        // Rule: ≤ 2 MB keeps the original; existing WebP files are never re-encoded.
        if baseline.data.count <= minWebBytes || baseline.ext == "webp" {
            return baseline
        }

        // Always keep original pixel dimensions (no downscaling); only step WebP quality.
        let image: CGImage
        if let existing = fullImage {
            image = existing
        } else {
            image = try fullResolutionOrientedImage(from: source, dims: dims)
        }

        for quality in webPQualities {
            let webp = try autoreleasepool {
                try WebPEncoder.encode(image, quality: quality)
            }
            if webp.count >= minWebBytes && webp.count < baseline.data.count {
                return EncodedPhoto(data: webp, ext: "webp", width: image.width, height: image.height)
            }
        }

        // WebP would fall below the 2 MB floor (or exceed the original size): keep the original unchanged.
        return baseline
    }

    private static func webExtension(for source: CGImageSource) -> String? {
        guard let type = CGImageSourceGetType(source) as String? else { return nil }
        switch type {
        case UTType.jpeg.identifier: return "jpg"
        case UTType.png.identifier: return "png"
        case UTType.webP.identifier: return "webp"
        default: return nil
        }
    }

    private static func isWebCompatible(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return webExtension(for: source) != nil
    }

    private static func detectHEIC(in data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let header = data.prefix(24)
        guard let ftypRange = header.range(of: Data("ftyp".utf8)) else { return false }
        let brandStart = ftypRange.upperBound
        guard brandStart + 4 <= header.count else { return false }
        let brand = String(data: header[brandStart..<(brandStart + 4)], encoding: .ascii)?.lowercased() ?? ""
        return ["heic", "heix", "hevc", "hevx", "mif1", "msf1", "heis", "heim"].contains(brand)
    }

    private static func readPixelDimensions(from data: Data) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let rawW = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawH = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        // Orientations 5, 6, 7, 8 swap width and height
        if orientation >= 5 && orientation <= 8 {
            return (rawH, rawW)
        }
        return (rawW, rawH)
    }

    /// Decodes the image at its exact original pixel dimensions with EXIF orientation baked in.
    private static func fullResolutionOrientedImage(
        from source: CGImageSource,
        dims: (width: Int, height: Int)
    ) throws -> CGImage {
        let currentMax = max(dims.width, dims.height)
        if currentMax > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: currentMax
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return cgImage
            }
        }
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PhotoProcessorError.unreadableImage
        }
        return cgImage
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) throws -> Data {
        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outData as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw PhotoProcessorError.encodingFailed
        }

        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoProcessorError.encodingFailed
        }
        return outData as Data
    }

    /// Generates a UIImage preview thumbnail safely from local photo bytes.
    static func makeThumbnail(from data: Data, maxPixelSize: CGFloat = 900) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize)
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    /// Generates a collision-free filename under `public/images/YYYY/`.
    static func uniqueFileName(
        isoDate: String,
        slotIndex: Int,
        ext: String,
        existingNames: Set<String>
    ) -> String {
        let compactDate = isoDate.replacingOccurrences(of: "-", with: "")
        let cleanExt = ext.isEmpty ? "jpg" : ext
        let lowerExisting = Set(existingNames.map { $0.lowercased() })

        for counter in 1..<1000 {
            let suffix = String(format: "%02d", slotIndex + counter)
            let candidate = "\(compactDate)-\(suffix).\(cleanExt)"
            if !lowerExisting.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return "\(compactDate)-\(UUID().uuidString.prefix(6)).\(cleanExt)"
    }
}
