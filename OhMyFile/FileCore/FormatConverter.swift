//
//  FormatConverter.swift
//  OhMyFile
//
//  文件格式转换：图片互转、图片 ↔ PDF、文本编码转换（T-66 v1）。
//

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import webp

enum ImageFormat: String, CaseIterable, Sendable {
    case heic
    case jpeg
    case png
    case webp
    case gif
    case bmp
    case tiff

    var utType: UTType {
        switch self {
        case .heic:
            return .heic
        case .jpeg:
            return .jpeg
        case .png:
            return .png
        case .webp:
            return .webP
        case .gif:
            return .gif
        case .bmp:
            return .bmp
        case .tiff:
            return .tiff
        }
    }

    var fileExtension: String {
        switch self {
        case .heic:
            return "heic"
        case .jpeg:
            return "jpg"
        case .png:
            return "png"
        case .webp:
            return "webp"
        case .gif:
            return "gif"
        case .bmp:
            return "bmp"
        case .tiff:
            return "tiff"
        }
    }
}

enum TextEncodingOption: String, CaseIterable, Sendable {
    case utf8
    case utf16
    case gb18030

    var encoding: String.Encoding {
        switch self {
        case .utf8:
            return .utf8
        case .utf16:
            return .utf16
        case .gb18030:
            return String.Encoding(rawValue: 0x80000632)
        }
    }
}

enum FormatConverterError: Error, Equatable {
    case invalidImage
    case unsupportedFormat
    case conversionFailed
    case invalidPDF
    case invalidText
}

enum FormatConverter {
    nonisolated static func convertImage(data: Data, to format: ImageFormat) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = orientedImage(from: source) else {
            throw FormatConverterError.invalidImage
        }

        if format == .webp {
            return try encodeWebP(image)
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw FormatConverterError.unsupportedFormat
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FormatConverterError.conversionFailed
        }

        return output as Data
    }

    nonisolated private static func orientedImage(from source: CGImageSource) -> CGImage? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value,
              orientation != 1 else {
            return image
        }

        let ciImage = CIImage(cgImage: image).oriented(forExifOrientation: Int32(orientation))
        let context = CIContext()
        return context.createCGImage(ciImage, from: ciImage.extent) ?? image
    }

    nonisolated private static func encodeWebP(_ image: CGImage) throws -> Data {
        let width = image.width
        let height = image.height

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FormatConverterError.conversionFailed
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let rgba = context.makeImage() else {
            throw FormatConverterError.conversionFailed
        }

        return try WebPEncoder().encode(
            RGBA: rgba,
            config: .preset(.photo, quality: 80)
        )
    }

    nonisolated static func imagesToPDF(_ imageDatas: [Data]) throws -> Data {
        guard !imageDatas.isEmpty else {
            throw FormatConverterError.invalidImage
        }

        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else {
            throw FormatConverterError.conversionFailed
        }

        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw FormatConverterError.conversionFailed
        }

        for data in imageDatas {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = orientedImage(from: source) else {
                continue
            }

            let pageRect = mediaBox
            let scale = min(
                pageRect.width / CGFloat(image.width),
                pageRect.height / CGFloat(image.height)
            )
            let drawSize = CGSize(
                width: CGFloat(image.width) * scale,
                height: CGFloat(image.height) * scale
            )
            let drawRect = CGRect(
                x: (pageRect.width - drawSize.width) / 2,
                y: (pageRect.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )

            context.beginPDFPage(nil)
            context.draw(image, in: drawRect)
            context.endPDFPage()
        }

        context.closePDF()
        return output as Data
    }

    nonisolated static func pdfToImages(data: Data, scale: CGFloat = 2) throws -> [Data] {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider) else {
            throw FormatConverterError.invalidPDF
        }

        var pages: [Data] = []

        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index) else { continue }

            let pageRect = page.getBoxRect(.mediaBox)
            let width = max(Int(pageRect.width * scale), 1)
            let height = max(Int(pageRect.height * scale), 1)

            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                continue
            }

            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.drawPDFPage(page)

            guard let image = context.makeImage() else { continue }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else {
                continue
            }

            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination) {
                pages.append(output as Data)
            }
        }

        return pages
    }

    nonisolated static func convertText(data: Data, to option: TextEncodingOption) throws -> Data {
        let candidates: [String.Encoding] = [
            .utf8,
            .utf16,
            .utf16LittleEndian,
            .utf16BigEndian,
            String.Encoding(rawValue: 0x80000632)
        ]

        for encoding in candidates {
            if let string = String(data: data, encoding: encoding),
               let output = string.data(using: option.encoding) {
                return output
            }
        }

        throw FormatConverterError.invalidText
    }
}
