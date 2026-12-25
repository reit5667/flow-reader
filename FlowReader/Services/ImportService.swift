import Foundation
import SwiftData

enum ImportError: LocalizedError {
    case unsupportedFormat
    case fileTooLarge
    case unreadableFile
    case fileCorrupted(String)
    case noBookInArchive
    case alreadyExists

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "Формат не поддерживается. Используйте EPUB, FB2 или ZIP-архив с FB2."
        case .fileTooLarge: return "Файл слишком большой. Максимальный размер — 100 МБ."
        case .unreadableFile: return "Не удалось прочитать файл."
        case .fileCorrupted(let detail): return "Файл повреждён: \(detail)"
        case .noBookInArchive: return "В архиве не найдено файлов EPUB или FB2."
        case .alreadyExists: return "Эта книга уже есть в библиотеке."
        }
    }
}

final class ImportService {
    static let shared = ImportService()
    private let maxFileSizeBytes: Int = 100 * 1024 * 1024

    private init() {}

    @discardableResult
    func importBook(from url: URL, context: ModelContext) throws -> Book {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        if url.pathExtension.lowercased() == "zip" {
            return try importFromZip(url: url, context: context)
        }

        return try importBookFile(url: url, context: context)
    }

    private func importBookFile(url: URL, context: ModelContext) throws -> Book {
        guard let format = bookFormat(for: url) else {
            throw ImportError.unsupportedFormat
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = attributes[.size] as? Int ?? 0
        guard fileSize <= maxFileSizeBytes else {
            throw ImportError.fileTooLarge
        }

        let expectedPath = FileStorageService.shared.expectedRelativePath(for: url)
        let duplicate = try context.fetch(FetchDescriptor<Book>(
            predicate: #Predicate { $0.filePath == expectedPath }
        ))
        if !duplicate.isEmpty { throw ImportError.alreadyExists }

        let relativePath = try FileStorageService.shared.saveBook(from: url)
        let savedURL = FileStorageService.shared.absoluteBookURL(relativePath: relativePath)
        let titleFromFilename = url.deletingPathExtension().lastPathComponent
        let book = Book(title: titleFromFilename, author: "Неизвестен", filePath: relativePath, format: format)

        do {
            try validateAndEnrichMetadata(book: book, fileURL: savedURL, format: format)
        } catch {
            try? FileStorageService.shared.deleteBook(relativePath: relativePath)
            throw ImportError.fileCorrupted(error.localizedDescription)
        }

        context.insert(book)
        try context.save()
        return book
    }

    private func validateAndEnrichMetadata(book: Book, fileURL: URL, format: BookFormat) throws {
        switch format {
        case .epub:
            let meta = try EPUBParser().parseMetadataOnly(fileURL: fileURL)
            if !meta.title.isEmpty && meta.title != "Unknown" { book.title = meta.title }
            if !meta.author.isEmpty && meta.author != "Unknown" { book.author = meta.author }
            if let coverData = meta.coverData {
                book.coverImagePath = try? FileStorageService.shared.saveCover(
                    data: coverData, bookId: book.id.uuidString
                )
            }
        case .fb2:
            let result = try FB2Parser().parse(fileURL: fileURL)
            let meta = result.metadata
            if !meta.title.isEmpty && meta.title != "Unknown" { book.title = meta.title }
            if !meta.author.isEmpty && meta.author != "Unknown" { book.author = meta.author }
            if let coverData = meta.coverData {
                book.coverImagePath = try? FileStorageService.shared.saveCover(
                    data: coverData, bookId: book.id.uuidString
                )
            }
        }
    }

    private func bookFormat(for url: URL) -> BookFormat? {
        switch url.pathExtension.lowercased() {
        case "epub": return .epub
        case "fb2": return .fb2
        default: return nil
        }
    }

    // MARK: - ZIP import

    private func importFromZip(url: URL, context: ModelContext) throws -> Book {
        let data = try Data(contentsOf: url)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try ZIPExtractor.extract(data: data, to: tempDir)

        // Find first .fb2 or .epub inside the archive
        let enumerator = FileManager.default.enumerator(
            at: tempDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        var bookURL: URL?
        while let fileURL = enumerator?.nextObject() as? URL {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "fb2" || ext == "epub" {
                bookURL = fileURL
                break
            }
        }

        guard let foundURL = bookURL else {
            throw ImportError.noBookInArchive
        }

        return try importBookFile(url: foundURL, context: context)
    }
}
