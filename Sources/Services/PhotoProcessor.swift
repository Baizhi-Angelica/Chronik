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

enum PhotoProcessor {
    static let maxLongEdge: CGFloat = 3200
    static let jpegQuality: CGFloat = 0.90
    static let maxRecommendedBytes: Int = 25 * 1024 * 1024

    /// Loads a photo from `PhotosPickerItem`, optionally preserving raw HEIC/HEIF HDR data.
    static func process(pickerItem: PhotosPickerItem, preserveHEIC: Bool) async throws -> ComposerPhoto {
        let supportedTypes = pickerItem.supportedContentTypes
        let prefersRawHEIC = preserveHEIC && supportedTypes.contains(where: { $0 == .heic || $0 == .heif })

        guard let rawData = try await pickerItem.loadTransferable(type: Data.self) else {
            throw PhotoProcessorError.unreadableImage
        }

        let isHEICBytes = detectHEIC(in: rawData) || prefersRawHEIC
        return try buildComposerPhoto(
            rawData: rawData,
            isHEICSource: isHEICBytes,
            preserveHEIC: preserveHEIC,
            originalFileName: nil
        )
    }

    /// Loads a photo from a security-scoped file URL (Files app / SD card).
    static func process(fileURL: URL, preserveHEIC: Bool) throws -> ComposerPhoto {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
        }
        let rawData = try Data(contentsOf: fileURL)
        let ext = fileURL.pathExtension.lowercased()
        let isHEIC = (ext == "heic" || ext == "heif") || detectHEIC(in: rawData)
        return try buildComposerPhoto(
            rawData: rawData,
            isHEICSource: isHEIC,
            preserveHEIC: preserveHEIC,
            originalFileName: fileURL.lastPathComponent
        )
    }

    /// Re-encodes an existing local photo (e.g., if user toggles HEIC HDR <-> JPEG).
    static func reprocessToJPEG(photo: ComposerPhoto) throws -> ComposerPhoto {
        guard case .local(let data, _, _, _, _) = photo.source else { return photo }
        var updated = try buildComposerPhoto(
            rawData: data,
            isHEICSource: false,
            preserveHEIC: false,
            originalFileName: photo.originalFileName
        )
        updated.id = photo.id
        updated.alt = photo.alt
        return updated
    }

    private static func buildComposerPhoto(
        rawData: Data,
        isHEICSource: Bool,
        preserveHEIC: Bool,
        originalFileName: String?
    ) throws -> ComposerPhoto {
        let dims = readPixelDimensions(from: rawData)

        // Path 1: Preserve native HEIC/HEIF bytes to keep Apple HDR Gain Map intact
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

        // Path 2: High-quality JPEG resized to <= 3200px long edge with EXIF orientation baked in
        let encoded = try encodeOrientedJPEG(from: rawData, maxLongEdge: maxLongEdge, quality: jpegQuality)
        if encoded.data.count > maxRecommendedBytes {
            throw PhotoProcessorError.tooLarge(encoded.data.count)
        }

        return ComposerPhoto(
            alt: "",
            source: .local(
                data: encoded.data,
                suggestedExtension: "jpg",
                isHDRHEIC: false,
                pixelWidth: encoded.width,
                pixelHeight: encoded.height
            ),
            originalFileName: originalFileName
        )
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

    private static func encodeOrientedJPEG(
        from data: Data,
        maxLongEdge: CGFloat,
        quality: CGFloat
    ) throws -> (data: Data, width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw PhotoProcessorError.unreadableImage
        }

        let dims = readPixelDimensions(from: data)
        let currentMax = max(dims.width, dims.height)
        let targetMax = currentMax > 0 ? min(CGFloat(currentMax), maxLongEdge) : maxLongEdge

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(targetMax)
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PhotoProcessorError.unreadableImage
        }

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
        CGImageDestinationAddImage(destination, cgImage, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoProcessorError.encodingFailed
        }

        return (outData as Data, cgImage.width, cgImage.height)
    }

    /// Generates a UIImage preview thumbnail safely from local photo bytes.
    static func makeThumbnail(from data: Data, maxPixelSize: CGFloat = 900) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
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
