import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OhMyFile

struct FormatConverterTests {
    @Test func convertsPNGToJPEG() throws {
        let png = try makePNG()
        let jpeg = try FormatConverter.convertImage(data: png, to: .jpeg)

        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        #expect(CGImageSourceGetType(source) != nil)
    }

    @Test func convertsPNGToWebP() throws {
        let png = try makePNG()
        let webp = try FormatConverter.convertImage(data: png, to: .webp)

        #expect(!webp.isEmpty)
        #expect(CGImageSourceCreateWithData(webp as CFData, nil) != nil)
    }

    @Test func createsPDFAndRendersImages() throws {
        let png = try makePNG()
        let pdf = try FormatConverter.imagesToPDF([png])
        #expect(!pdf.isEmpty)

        let pages = try FormatConverter.pdfToImages(data: pdf)
        #expect(pages.count == 1)
        #expect(CGImageSourceCreateWithData(pages[0] as CFData, nil) != nil)
    }

    @Test func convertsTextEncoding() throws {
        let data = try FormatConverter.convertText(data: Data("hello".utf8), to: .gb18030)
        let string = String(data: data, encoding: String.Encoding(rawValue: 0x80000632))
        #expect(string == "hello")
    }

    private func makePNG() throws -> Data {
        let context = try #require(CGContext(
            data: nil,
            width: 10,
            height: 10,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))

        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ))

        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
