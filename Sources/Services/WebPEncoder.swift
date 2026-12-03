import CoreGraphics
import Foundation
import libwebp

enum WebPEncoderError: LocalizedError {
    case invalidConfig
    case bitmapFailed
    case importFailed
    case encodeFailed(Int)

    var errorDescription: String? {
        switch self {
        case .invalidConfig: return "WebP 编码参数无效。"
        case .bitmapFailed: return "无法为 WebP 编码准备像素数据。"
        case .importFailed: return "WebP 编码器导入像素失败。"
        case .encodeFailed(let code): return "WebP 编码失败（错误码 \(code)）。"
        }
    }
}

/// Lossy WebP encoder backed by libwebp.
/// Parameters mirror the site's `scripts/optimize-images.mjs` sharp pipeline:
/// `webp({ quality, alphaQuality: 90, effort: 6, smartSubsample: true })`, sRGB output, metadata stripped.
enum WebPEncoder {
    static func encode(_ image: CGImage, quality: Float) throws -> Data {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              width <= Int(WEBP_MAX_DIMENSION), height <= Int(WEBP_MAX_DIMENSION) else {
            throw WebPEncoderError.bitmapFailed
        }

        let hasAlpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            hasAlpha = false
        default:
            hasAlpha = true
        }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: UInt32 = hasAlpha
            ? CGImageAlphaInfo.premultipliedLast.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue

        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw WebPEncoderError.bitmapFailed }

        if hasAlpha {
            // Unpremultiply semi-transparent pixels for libwebp's straight-alpha RGBA input.
            var i = 0
            while i < pixels.count {
                let a = pixels[i + 3]
                if a > 0 && a < 255 {
                    let alpha = Int(a)
                    pixels[i] = UInt8(min(255, (Int(pixels[i]) * 255 + alpha / 2) / alpha))
                    pixels[i + 1] = UInt8(min(255, (Int(pixels[i + 1]) * 255 + alpha / 2) / alpha))
                    pixels[i + 2] = UInt8(min(255, (Int(pixels[i + 2]) * 255 + alpha / 2) / alpha))
                }
                i += 4
            }
        }

        var config = WebPConfig()
        guard WebPConfigInit(&config) != 0 else { throw WebPEncoderError.invalidConfig }
        config.quality = max(0, min(100, quality))
        config.method = 6
        config.alpha_quality = 90
        config.use_sharp_yuv = 1
        guard WebPValidateConfig(&config) != 0 else { throw WebPEncoderError.invalidConfig }

        var picture = WebPPicture()
        guard WebPPictureInit(&picture) != 0 else { throw WebPEncoderError.invalidConfig }
        picture.use_argb = 1
        picture.width = Int32(width)
        picture.height = Int32(height)
        defer { WebPPictureFree(&picture) }

        let imported: Int32 = pixels.withUnsafeBufferPointer { buffer -> Int32 in
            if hasAlpha {
                return WebPPictureImportRGBA(&picture, buffer.baseAddress, Int32(bytesPerRow))
            } else {
                return WebPPictureImportRGBX(&picture, buffer.baseAddress, Int32(bytesPerRow))
            }
        }
        guard imported != 0 else { throw WebPEncoderError.importFailed }

        let writer = UnsafeMutablePointer<WebPMemoryWriter>.allocate(capacity: 1)
        WebPMemoryWriterInit(writer)
        defer {
            WebPMemoryWriterClear(writer)
            writer.deallocate()
        }
        picture.writer = WebPMemoryWrite
        picture.custom_ptr = UnsafeMutableRawPointer(writer)

        guard WebPEncode(&config, &picture) != 0 else {
            throw WebPEncoderError.encodeFailed(Int(picture.error_code.rawValue))
        }
        guard let memory = writer.pointee.mem, writer.pointee.size > 0 else {
            throw WebPEncoderError.encodeFailed(-1)
        }
        return Data(bytes: memory, count: writer.pointee.size)
    }
}
