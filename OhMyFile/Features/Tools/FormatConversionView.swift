//
//  FormatConversionView.swift
//  OhMyFile
//
//  格式转换：图片互转、图片 ↔ PDF、文本编码转换（T-66 v1）。
//

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct FormatConversionView: View {
    @State private var operation: ConversionOperation = .imageFormat
    @State private var selectedURLs: [URL] = []
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var pickedImageDatas: [Data] = []
    @State private var isSelecting = false
    @State private var selectedImageFormat: ImageFormat = .jpeg
    @State private var selectedTextEncoding: TextEncodingOption = .utf8
    @State private var isConverting = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private let library = FileLibrary()

    var body: some View {
        Form {
            Section("Source Files") {
                Button {
                    isSelecting = true
                } label: {
                    Label("Select File", systemImage: "folder")
                }

                if operation == .imageFormat || operation == .imagesToPDF {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: operation == .imagesToPDF ? 20 : 1,
                        matching: .images
                    ) {
                        Label("Select from Photos", systemImage: "photo.on.rectangle")
                    }
                }

                if !pickedImageDatas.isEmpty {
                    Text("\(pickedImageDatas.count) photos selected")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                ForEach(selectedURLs, id: \.self) { url in
                    Text(url.lastPathComponent)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Operation") {
                Picker("Operation", selection: $operation) {
                    ForEach(ConversionOperation.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }

                switch operation {
                case .imageFormat:
                    Picker("Target Format", selection: $selectedImageFormat) {
                        Text("HEIC").tag(ImageFormat.heic)
                        Text("JPEG").tag(ImageFormat.jpeg)
                        Text("PNG").tag(ImageFormat.png)
                        Text("WebP").tag(ImageFormat.webp)
                        Text("GIF").tag(ImageFormat.gif)
                        Text("BMP").tag(ImageFormat.bmp)
                        Text("TIFF").tag(ImageFormat.tiff)
                    }
                case .textEncoding:
                    Picker("Target Encoding", selection: $selectedTextEncoding) {
                        Text("UTF-8").tag(TextEncodingOption.utf8)
                        Text("UTF-16").tag(TextEncodingOption.utf16)
                        Text("GB18030").tag(TextEncodingOption.gb18030)
                    }
                case .imagesToPDF, .pdfToImages:
                    EmptyView()
                }
            }

            Section {
                Button {
                    convert()
                } label: {
                    if isConverting {
                        ProgressView()
                    } else {
                        Label("Start Conversion", systemImage: "play.fill")
                    }
                }
                .disabled((selectedURLs.isEmpty && pickedImageDatas.isEmpty) || isConverting)
            }

            Section {
                Text("Video, HTML and Office conversion will be added later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Format Conversion")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: operation) { _, _ in
            selectedURLs = []
            photoPickerItems = []
            pickedImageDatas = []
        }
        .onChange(of: photoPickerItems) { _, items in
            Task {
                var datas: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        datas.append(data)
                    }
                }
                pickedImageDatas = datas
                if !datas.isEmpty {
                    selectedURLs = []
                }
            }
        }
        .fileImporter(
            isPresented: $isSelecting,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: operation == .imagesToPDF
        ) { result in
            switch result {
            case .success(let urls):
                selectedURLs = urls
                photoPickerItems = []
                pickedImageDatas = []
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .alert(
            "Done",
            isPresented: Binding(
                get: { resultMessage != nil },
                set: { if !$0 { resultMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resultMessage ?? "")
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var allowedTypes: [UTType] {
        switch operation {
        case .imageFormat, .imagesToPDF:
            return [.image]
        case .pdfToImages:
            return [.pdf]
        case .textEncoding:
            return [.plainText, .text]
        }
    }

    private func convert() {
        guard !selectedURLs.isEmpty || !pickedImageDatas.isEmpty else {
            errorMessage = String(localized: "No file selected.")
            return
        }

        let urls = selectedURLs
        let imageDatas = pickedImageDatas
        let operation = operation
        let imageFormat = selectedImageFormat
        let textEncoding = selectedTextEncoding
        let library = library

        isConverting = true

        Task {
            do {
                let outputs = try await Task.detached {
                    try Self.performConversion(
                        urls: urls,
                        imageDatas: imageDatas,
                        operation: operation,
                        imageFormat: imageFormat,
                        textEncoding: textEncoding,
                        library: library
                    )
                }.value

                isConverting = false
                resultMessage = String(
                    format: String(localized: "Converted %@"),
                    outputs.joined(separator: "\n")
                )
            } catch {
                isConverting = false
                errorMessage = message(for: error)
            }
        }
    }

    private nonisolated static func performConversion(
        urls: [URL],
        imageDatas: [Data],
        operation: ConversionOperation,
        imageFormat: ImageFormat,
        textEncoding: TextEncodingOption,
        library: FileLibrary
    ) throws -> [String] {
        var outputs: [String] = []

        func readData(_ url: URL) throws -> Data {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            return try Data(contentsOf: url)
        }

        switch operation {
        case .imageFormat:
            let data: Data
            let baseName: String
            if let first = imageDatas.first {
                data = first
                baseName = "Photo"
            } else if let url = urls.first {
                data = try readData(url)
                baseName = url.deletingPathExtension().lastPathComponent
            } else {
                return []
            }

            let converted = try FormatConverter.convertImage(data: data, to: imageFormat)
            let output = try library.importData(
                converted,
                fileName: baseName + "." + imageFormat.fileExtension
            )
            outputs.append(output.lastPathComponent)

        case .imagesToPDF:
            let datas = imageDatas.isEmpty
                ? try urls.map { try readData($0) }
                : imageDatas
            let pdf = try FormatConverter.imagesToPDF(datas)
            let output = try library.importData(pdf, fileName: "Images.pdf")
            outputs.append(output.lastPathComponent)

        case .pdfToImages:
            guard let url = urls.first else { return [] }
            let data = try readData(url)
            let pages = try FormatConverter.pdfToImages(data: data)
            let base = url.deletingPathExtension().lastPathComponent

            for (index, page) in pages.enumerated() {
                let output = try library.importData(
                    page,
                    fileName: "\(base)-page-\(index + 1).png"
                )
                outputs.append(output.lastPathComponent)
            }

        case .textEncoding:
            guard let url = urls.first else { return [] }
            let data = try readData(url)
            let converted = try FormatConverter.convertText(data: data, to: textEncoding)
            let name = url.deletingPathExtension().lastPathComponent
                + "-"
                + textEncoding.rawValue
                + "."
                + (url.pathExtension.isEmpty ? "txt" : url.pathExtension)
            let output = try library.importData(converted, fileName: name)
            outputs.append(output.lastPathComponent)
        }

        return outputs
    }

    private func message(for error: Error) -> String {
        switch error as? FormatConverterError {
        case .invalidImage:
            return String(localized: "Unable to read file.")
        case .unsupportedFormat:
            return String(localized: "This format is not supported for output.")
        case .conversionFailed, .invalidPDF, .invalidText:
            return String(localized: "Conversion failed.")
        case nil:
            return error.localizedDescription
        }
    }
}

private enum ConversionOperation: String, CaseIterable {
    case imageFormat
    case imagesToPDF
    case pdfToImages
    case textEncoding

    var title: LocalizedStringKey {
        switch self {
        case .imageFormat:
            return "Image Conversion"
        case .imagesToPDF:
            return "Images to PDF"
        case .pdfToImages:
            return "PDF to Images"
        case .textEncoding:
            return "Text Encoding"
        }
    }
}
