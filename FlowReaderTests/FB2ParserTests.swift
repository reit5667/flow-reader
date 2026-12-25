import XCTest
@testable import FlowReader

final class FB2ParserTests: TemporaryFolderTestCase {

    private func parse(_ xml: String, encoding: String.Encoding = .utf8) throws -> FB2ParseResult {
        let data = try XCTUnwrap(xml.data(using: encoding))
        return try FB2Parser().parse(fileURL: write(data, as: "book.fb2"))
    }

    // MARK: - Название и автор

    func testReadsTitleAndAuthor() throws {
        let result = try parse(BookFixtures.fb2())
        XCTAssertEqual(result.metadata.title, "Тестовая книга")
        XCTAssertEqual(result.metadata.author, "Иван Петров")
        XCTAssertNil(result.metadata.coverData)
    }

    func testJoinsSeveralAuthorsAndFallsBackToNickname() throws {
        let authors = """
        <author><first-name>Аркадий</first-name><middle-name>Натанович</middle-name>\
        <last-name>Стругацкий</last-name></author><author><nickname>boris</nickname></author>
        """
        let result = try parse(BookFixtures.fb2(authors: authors))
        XCTAssertEqual(result.metadata.author, "Аркадий Натанович Стругацкий, boris")
    }

    func testMissingTitleAndAuthorBecomeUnknown() throws {
        let result = try parse(BookFixtures.fb2(title: "", authors: ""))
        XCTAssertEqual(result.metadata.title, "Unknown")
        XCTAssertEqual(result.metadata.author, "Unknown")
    }

    func testReadsWindows1251File() throws {
        let result = try parse(BookFixtures.fb2(encoding: "windows-1251"), encoding: .windowsCP1251)
        XCTAssertEqual(result.metadata.title, "Тестовая книга")
        XCTAssertTrue(result.html.contains("Привет"))
    }

    func testBrokenXMLThrows() {
        XCTAssertThrowsError(try parse("<FictionBook><body><section>"))
    }

    // MARK: - Текст

    func testKeepsFormattingAndEscapesSpecialCharacters() throws {
        let body = "<section><p>a &lt; b &amp; <strong>жирный</strong> <emphasis>курсив</emphasis></p></section>"
        let html = try parse(BookFixtures.fb2(body: body)).html
        XCTAssertTrue(html.contains("<p>a &lt; b &amp; <strong>жирный</strong> <em>курсив</em></p>"), html)
    }

    // MARK: - Оглавление

    func testTOCPointsToChapterAnchors() throws {
        let body = """
        <section><title><p>Глава 1</p></title><section><title><p>Вложенная</p></title><p>x</p></section></section>\
        <section id="own"><title><p>Глава 2</p></title><p>y</p></section>
        """
        let result = try parse(BookFixtures.fb2(body: body))
        XCTAssertEqual(result.tocItems.map(\.title), ["Глава 1", "Глава 2"])
        XCTAssertEqual(result.tocItems.map(\.index), [0, 1])
        XCTAssertTrue(result.html.contains("id=\"fr-chapter-0\""))
        XCTAssertTrue(result.html.contains("id=\"fr-chapter-1\""))
        XCTAssertTrue(result.html.contains("id=\"own\""))
    }

    func testFootnotesStayOutOfTOC() throws {
        let notes = """
        <body name="notes"><section id="n1"><title><p>1</p></title><p>Текст сноски</p></section></body>
        """
        let result = try parse(BookFixtures.fb2(afterBody: notes))
        XCTExpectFailure("Известная ошибка: сноски попадают в оглавление как главы") {
            XCTAssertEqual(result.tocItems.map(\.title), ["Глава 1"])
        }
    }

    // MARK: - Картинки

    func testEmbedsImagesAndCover() throws {
        let base64 = BookFixtures.png.base64EncodedString()
        let result = try parse(BookFixtures.fb2(
            coverpage: "<coverpage><image l:href=\"#pic.png\"/></coverpage>",
            body: "<section><image l:href=\"#pic.png\"/></section>",
            afterBody: "<binary id=\"pic.png\" content-type=\"image/png\">\(base64)</binary>"
        ))
        XCTAssertEqual(result.metadata.coverData, BookFixtures.png)
        XCTAssertTrue(result.html.contains("<img src=\"data:image/png;base64,\(base64)\">"))
    }

    func testReadsCoverWithXlinkPrefix() throws {
        let result = try parse(BookFixtures.fb2(
            coverpage: "<coverpage><image xlink:href=\"#pic.png\"/></coverpage>",
            afterBody: "<binary id=\"pic.png\" content-type=\"image/png\">"
                + "\(BookFixtures.png.base64EncodedString())</binary>"
        ))
        XCTExpectFailure("Известная ошибка: обложка со ссылкой xlink:href не находится") {
            XCTAssertEqual(result.metadata.coverData, BookFixtures.png)
        }
    }

    /// Порядок замены картинок случайный, поэтому пар много: хотя бы одна сломается почти наверняка.
    func testImagesWithSimilarNamesDoNotMix() throws {
        var body = "<section>"
        var binaries = ""
        var expected: [String] = []
        for pair in 0..<30 {
            for id in ["p\(pair)_1", "p\(pair)_10"] {
                let base64 = Data("image \(id)".utf8).base64EncodedString()
                body += "<image l:href=\"#\(id)\"/>"
                binaries += "<binary id=\"\(id)\" content-type=\"image/png\">\(base64)</binary>"
                expected.append("<img src=\"data:image/png;base64,\(base64)\">")
            }
        }
        body += "</section>"
        let html = try parse(BookFixtures.fb2(body: body, afterBody: binaries)).html

        XCTExpectFailure("Известная ошибка: картинка pic_10 портится, если в книге есть pic_1") {
            XCTAssertEqual(expected.filter { !html.contains($0) }.count, 0, "испорченные картинки")
        }
    }
}
