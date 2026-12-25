import XCTest
@testable import FlowReader

final class ContinueReadingTests: XCTestCase {

    private func book(_ title: String, openedAt: TimeInterval?, progress: Float) -> Book {
        let book = Book(title: title, author: "", filePath: "\(title).fb2", format: .fb2)
        book.lastOpenedAt = openedAt.map(Date.init(timeIntervalSince1970:))
        book.readingProgress = progress
        return book
    }

    func testPicksMostRecentlyOpenedBook() {
        let books = [
            book("Старая", openedAt: 100, progress: 0.5),
            book("Новая", openedAt: 200, progress: 0),
        ]
        XCTAssertEqual(books.continueReading?.title, "Новая")
    }

    func testSkipsFinishedAndNeverOpenedBooks() {
        let books = [
            book("Дочитана", openedAt: 300, progress: 1),
            book("Не открывалась", openedAt: nil, progress: 0),
            book("Читаю", openedAt: 100, progress: 0.4),
        ]
        XCTAssertEqual(books.continueReading?.title, "Читаю")
    }

    func testIsEmptyWhenNothingWasOpened() {
        XCTAssertNil([book("Не открывалась", openedAt: nil, progress: 0)].continueReading)
    }
}
