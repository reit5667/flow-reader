import SwiftData
import XCTest
@testable import FlowReader

/// База данных живёт в памяти, а файлы пишутся в настоящую папку Documents,
/// поэтому имена уникальны и после теста удаляются только свои файлы.
final class ImportServiceTests: TemporaryFolderTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let fileName = "test-\(UUID().uuidString)"

    override func setUpWithError() throws {
        try super.setUpWithError()
        let schema = Schema([Book.self, Bookmark.self, ReaderSettings.self])
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        for book in try books() {
            try FileStorageService.shared.deleteBook(relativePath: book.filePath)
            if let cover = book.coverImagePath {
                try FileStorageService.shared.deleteCover(relativePath: cover)
            }
        }
        context = nil
        container = nil
        try super.tearDownWithError()
    }

    private func books() throws -> [Book] {
        try context.fetch(FetchDescriptor<Book>())
    }

    private func importBook(_ url: URL) throws -> Book {
        try ImportService.shared.importBook(from: url, context: context)
    }

    private func fb2Zip(_ builder: ZipBuilder = ZipBuilder()) throws -> URL {
        let archive = try builder.build([
            .init(name: "readme.txt", data: Data("hi".utf8)),
            .init(name: "\(fileName).fb2", data: Data(BookFixtures.fb2().utf8))
        ])
        return try write(archive, as: "\(fileName).zip")
    }

    private func assertImport(
        _ url: URL,
        failsWith isExpected: (ImportError) -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try importBook(url), file: file, line: line) { error in
            guard let error = error as? ImportError, isExpected(error) else {
                return XCTFail("Другая ошибка: \(error)", file: file, line: line)
            }
        }
    }

    // MARK: - Успешный импорт

    func testImportsFB2WithCover() throws {
        let xml = BookFixtures.fb2(
            coverpage: "<coverpage><image l:href=\"#c.png\"/></coverpage>",
            afterBody: "<binary id=\"c.png\" content-type=\"image/png\">"
                + "\(BookFixtures.png.base64EncodedString())</binary>"
        )
        let book = try importBook(write(Data(xml.utf8), as: "\(fileName).fb2"))

        XCTAssertEqual(book.title, "Тестовая книга")
        XCTAssertEqual(book.author, "Иван Петров")
        XCTAssertEqual(book.format, .fb2)
        XCTAssertEqual(book.filePath, "Books/\(fileName).fb2")
        XCTAssertEqual(try books().count, 1)

        let storage = FileStorageService.shared
        XCTAssertEqual(try Data(contentsOf: storage.absoluteBookURL(relativePath: book.filePath)), Data(xml.utf8))
        let cover = try XCTUnwrap(book.coverImagePath)
        XCTAssertEqual(try Data(contentsOf: storage.absoluteCoverURL(relativePath: cover)), BookFixtures.png)
    }

    func testImportsEPUB() throws {
        let book = try importBook(write(BookFixtures.simpleEPUB(), as: "\(fileName).EPUB"))
        XCTAssertEqual(book.title, "Тестовый EPUB")
        XCTAssertEqual(book.author, "Анна Смирнова")
        XCTAssertEqual(book.format, .epub)
    }

    func testUsesFileNameWhenBookHasNoTitle() throws {
        let xml = BookFixtures.fb2(title: "", authors: "")
        let book = try importBook(write(Data(xml.utf8), as: "\(fileName).fb2"))
        XCTAssertEqual(book.title, fileName)
        XCTAssertEqual(book.author, "Неизвестен")
    }

    func testImportsFB2FromZip() throws {
        let book = try importBook(fb2Zip())
        XCTAssertEqual(book.title, "Тестовая книга")
        XCTAssertEqual(book.format, .fb2)
    }

    func testImportsZipMadeByFinder() throws {
        let url = try fb2Zip(ZipBuilder(usesDataDescriptors: true))
        let result = Result { try importBook(url) }
        XCTExpectFailure("Известная ошибка: ZIP, созданный в Finder на Mac, не импортируется") {
            if case .failure(let error) = result { XCTFail("\(error)") }
        }
    }

    // MARK: - Отказы

    func testRejectsSecondImportOfSameFile() throws {
        let url = try write(Data(BookFixtures.fb2().utf8), as: "\(fileName).fb2")
        _ = try importBook(url)
        assertImport(url) { if case .alreadyExists = $0 { true } else { false } }
        XCTAssertEqual(try books().count, 1)
    }

    func testRejectsSecondImportOfSameZip() throws {
        let url = try fb2Zip()
        _ = try importBook(url)
        XCTExpectFailure("Известная ошибка: один и тот же ZIP можно импортировать дважды") {
            assertImport(url) { if case .alreadyExists = $0 { true } else { false } }
        }
    }

    func testRejectsUnsupportedFormat() throws {
        let url = try write(Data("x".utf8), as: "\(fileName).pdf")
        assertImport(url) { if case .unsupportedFormat = $0 { true } else { false } }
    }

    func testRejectsZipWithoutBooks() throws {
        let archive = try ZipBuilder().build([.init(name: "a.txt", data: Data("a".utf8))])
        let url = try write(archive, as: "\(fileName).zip")
        assertImport(url) { if case .noBookInArchive = $0 { true } else { false } }
    }

    func testRejectsFileOver100MB() throws {
        let url = try write(Data(), as: "\(fileName).fb2")
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 100 * 1024 * 1024 + 1)
        try handle.close()
        assertImport(url) { if case .fileTooLarge = $0 { true } else { false } }
    }

    func testBrokenBookLeavesNothingBehind() throws {
        let url = try write(Data("<FictionBook><body>".utf8), as: "\(fileName).fb2")
        assertImport(url) { if case .fileCorrupted = $0 { true } else { false } }

        let saved = FileStorageService.shared.absoluteBookURL(relativePath: "Books/\(fileName).fb2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertTrue(try books().isEmpty)
    }
}
