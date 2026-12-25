import Foundation
import SwiftData

enum BookFormat: String, Codable {
    case epub
    case fb2
}

@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var author: String
    var filePath: String
    var coverImagePath: String?
    var format: BookFormat
    var addedAt: Date
    var lastOpenedAt: Date?
    var readingProgress: Float
    var currentOffset: Int

    var pageCount: Int?
    var isFavorite: Bool?

    @Relationship(deleteRule: .cascade) var bookmarks: [Bookmark]

    init(
        title: String,
        author: String,
        filePath: String,
        format: BookFormat,
        coverImagePath: String? = nil,
        pageCount: Int? = nil
    ) {
        self.id = UUID()
        self.title = title
        self.author = author
        self.filePath = filePath
        self.format = format
        self.coverImagePath = coverImagePath
        self.addedAt = Date()
        self.lastOpenedAt = nil
        self.readingProgress = 0
        self.currentOffset = 0
        self.pageCount = pageCount
        self.isFavorite = nil
        self.bookmarks = []
    }
}

extension Collection where Element == Book {
    /// The most recently opened book that isn't finished yet.
    var continueReading: Book? {
        filter { $0.lastOpenedAt != nil && $0.readingProgress < 1 }
            .max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }
}
