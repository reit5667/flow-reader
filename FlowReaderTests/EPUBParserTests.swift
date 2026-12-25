import XCTest
@testable import FlowReader

final class EPUBParserTests: TemporaryFolderTestCase {

    private func parse(_ data: Data) throws -> EPUBMetadata {
        try EPUBParser().parse(fileURL: write(data, as: "book.epub"))
    }

    // MARK: - Чтение книги

    func testReadsMetadataChaptersAndTOC() throws {
        let book = try parse(BookFixtures.simpleEPUB())
        XCTAssertEqual(book.title, "Тестовый EPUB")
        XCTAssertEqual(book.author, "Анна Смирнова")
        XCTAssertEqual(book.spineItems.count, 2)
        XCTAssertTrue(book.spineItems[0].html.contains("Первая глава"))
        XCTAssertTrue(book.spineItems[1].html.contains("Вторая глава"))
        XCTAssertEqual(book.tocItems.map(\.title), ["Начало", "Конец"])
        XCTAssertEqual(book.tocItems.map(\.index), [0, 1])
    }

    func testReadsUncompressedArchive() throws {
        let book = try parse(BookFixtures.simpleEPUB(zip: ZipBuilder(compression: .stored)))
        XCTAssertEqual(book.spineItems.count, 2)
    }

    func testReadsArchiveWithDataDescriptors() throws {
        let book = try parse(BookFixtures.simpleEPUB(zip: ZipBuilder(usesDataDescriptors: true)))
        XCTAssertEqual(book.spineItems.count, 2)
    }

    func testMetadataOnlySkipsChapters() throws {
        let url = try write(BookFixtures.simpleEPUB(), as: "book.epub")
        let book = try EPUBParser().parseMetadataOnly(fileURL: url)
        XCTAssertEqual(book.title, "Тестовый EPUB")
        XCTAssertTrue(book.spineItems.isEmpty)
    }

    func testChapterOrderComesFromSpine() throws {
        let book = try parse(BookFixtures.epub(
            opf: BookFixtures.opf(
                manifest: BookFixtures.chapterItem(id: "a", href: "a.xhtml")
                    + BookFixtures.chapterItem(id: "b", href: "b.xhtml"),
                spine: ["b", "a"]
            ),
            files: [
                "a.xhtml": Data(BookFixtures.chapter("AAA").utf8),
                "b.xhtml": Data(BookFixtures.chapter("BBB").utf8)
            ]
        ))
        XCTAssertTrue(book.spineItems[0].html.contains("BBB"))
        XCTAssertTrue(book.spineItems[1].html.contains("AAA"))
        XCTAssertEqual(book.tocItems.map(\.title), ["Глава 1", "Глава 2"], "без toc.ncx главы нумеруются")
    }

    func testReadsChapterWithSpaceInFileName() throws {
        let book = try parse(BookFixtures.epub(
            opf: BookFixtures.opf(
                manifest: BookFixtures.chapterItem(id: "c1", href: "chapter%201.xhtml"),
                spine: ["c1"]
            ),
            files: ["chapter 1.xhtml": Data(BookFixtures.chapter("Текст").utf8)]
        ))
        XCTExpectFailure("Известная ошибка: глава с пробелом или кириллицей в имени файла пропадает") {
            XCTAssertEqual(book.spineItems.count, 1)
        }
    }

    func testNestedTOCKeepsParentTitles() throws {
        let toc = BookFixtures.navPoint(
            "Часть первая",
            src: "ch1.xhtml",
            children: BookFixtures.navPoint("Глава 1", src: "ch2.xhtml")
        )
        let book = try parse(BookFixtures.epub(
            opf: BookFixtures.opf(
                manifest: BookFixtures.chapterItem(id: "c1", href: "ch1.xhtml")
                    + BookFixtures.chapterItem(id: "c2", href: "ch2.xhtml") + BookFixtures.ncxItem,
                spine: ["c1", "c2"]
            ),
            files: [
                "ch1.xhtml": Data(BookFixtures.chapter("1").utf8),
                "ch2.xhtml": Data(BookFixtures.chapter("2").utf8),
                "toc.ncx": Data(BookFixtures.ncx(toc).utf8)
            ]
        ))
        XCTExpectFailure("Известная ошибка: названия частей пропадают из вложенного оглавления") {
            XCTAssertEqual(book.tocItems.map(\.title), ["Часть первая", "Глава 1"])
        }
    }

    // MARK: - Картинки и обложка

    func testEmbedsLocalImagesAndKeepsWebLinks() throws {
        let body = #"<img src="../img/a%20b.png"/><img src="https://example.com/x.png"/>"#
        let book = try parse(BookFixtures.epub(
            opf: BookFixtures.opf(
                manifest: BookFixtures.chapterItem(id: "c1", href: "text/ch1.xhtml"),
                spine: ["c1"]
            ),
            files: [
                "text/ch1.xhtml": Data(BookFixtures.chapter(body).utf8),
                "img/a b.png": BookFixtures.png
            ]
        ))
        let html = try XCTUnwrap(book.spineItems.first?.html)
        XCTAssertTrue(html.contains("src=\"data:image/png;base64,\(BookFixtures.png.base64EncodedString())\""))
        XCTAssertTrue(html.contains(#"src="https://example.com/x.png""#))
    }

    func testReadsCover() throws {
        let book = try parse(epubWithCover(
            manifest: #"<item id="cover-img" href="cover.png" media-type="image/png"/>"#
        ))
        XCTAssertEqual(book.coverData, BookFixtures.png)
    }

    func testCoverPageDoesNotReplaceCoverImage() throws {
        let book = try parse(epubWithCover(
            manifest: #"<item id="cover-img" href="cover.png" media-type="image/png"/>"#
                + BookFixtures.chapterItem(id: "cover", href: "cover.xhtml")
        ))
        XCTExpectFailure("Известная ошибка: вместо картинки обложки берётся страница cover.xhtml") {
            XCTAssertEqual(book.coverData, BookFixtures.png)
        }
    }

    private func epubWithCover(manifest: String) throws -> Data {
        try BookFixtures.epub(
            opf: BookFixtures.opf(
                metadata: #"<meta name="cover" content="cover-img"/>"#,
                manifest: manifest + BookFixtures.chapterItem(id: "c1", href: "ch1.xhtml"),
                spine: ["c1"]
            ),
            files: [
                "cover.png": BookFixtures.png,
                "cover.xhtml": Data(BookFixtures.chapter("Обложка").utf8),
                "ch1.xhtml": Data(BookFixtures.chapter("1").utf8)
            ]
        )
    }

    // MARK: - Плохие файлы

    func testRandomBytesAreNotAnEPUB() {
        XCTAssertThrowsError(try parse(Data("это не архив".utf8))) { error in
            guard case EPUBParserError.notAnEPUB = error else {
                return XCTFail("Другая ошибка: \(error)")
            }
        }
    }

    func testZipWithoutContainerIsNotAnEPUB() {
        XCTAssertThrowsError(try parse(ZipBuilder().build([.init(name: "a.txt", data: Data("a".utf8))]))) { error in
            guard case EPUBParserError.notAnEPUB = error else {
                return XCTFail("Другая ошибка: \(error)")
            }
        }
    }

    func testArchiveCannotWriteOutsideItsFolder() throws {
        let name = "escaped-\(UUID().uuidString).txt"
        let escaped = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: escaped) }

        _ = try? parse(BookFixtures.epub(
            opf: BookFixtures.opf(
                manifest: BookFixtures.chapterItem(id: "c1", href: "ch1.xhtml"),
                spine: ["c1"]
            ),
            files: ["ch1.xhtml": Data(BookFixtures.chapter("1").utf8)],
            rootFiles: ["../" + name: Data("x".utf8)]
        ))
        XCTExpectFailure("Известная ошибка: файл с ../ в имени распаковывается за пределы своей папки") {
            XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))
        }
    }
}
