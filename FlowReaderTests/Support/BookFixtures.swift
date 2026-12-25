import Foundation

/// Маленькие книги, которые тесты собирают на лету.
enum BookFixtures {
    static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    // MARK: - FB2

    static func fb2(
        title: String = "Тестовая книга",
        authors: String = "<author><first-name>Иван</first-name><last-name>Петров</last-name></author>",
        coverpage: String = "",
        body: String = "<section><title><p>Глава 1</p></title><p>Привет</p></section>",
        afterBody: String = "",
        encoding: String = "utf-8"
    ) -> String {
        """
        <?xml version="1.0" encoding="\(encoding)"?>
        <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" \
        xmlns:l="http://www.w3.org/1999/xlink" xmlns:xlink="http://www.w3.org/1999/xlink">
        <description><title-info>\(authors)<book-title>\(title)</book-title>\(coverpage)</title-info></description>
        <body>\(body)</body>
        \(afterBody)
        </FictionBook>
        """
    }

    // MARK: - EPUB

    static let ncxItem = #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#

    static func opf(metadata: String = "", manifest: String, spine: [String]) -> String {
        let itemrefs = spine.map { #"<itemref idref="\#($0)"/>"# }.joined()
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>Тестовый EPUB</dc:title><dc:creator>Анна Смирнова</dc:creator>\(metadata)
        </metadata>
        <manifest>\(manifest)</manifest>
        <spine toc="ncx">\(itemrefs)</spine>
        </package>
        """
    }

    static func chapterItem(id: String, href: String) -> String {
        #"<item id="\#(id)" href="\#(href)" media-type="application/xhtml+xml"/>"#
    }

    static func chapter(_ body: String) -> String {
        "<html><head><title>x</title></head><body>\(body)</body></html>"
    }

    static func ncx(_ navPoints: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <navMap>\(navPoints)</navMap>
        </ncx>
        """
    }

    static func navPoint(_ title: String, src: String, children: String = "") -> String {
        """
        <navPoint><navLabel><text>\(title)</text></navLabel><content src="\(src)"/>\(children)</navPoint>
        """
    }

    /// Файлы `files` лежат в папке OEBPS рядом с content.opf, `rootFiles` в корне архива.
    static func epub(
        opf: String,
        files: [String: Data],
        rootFiles: [String: Data] = [:],
        zip: ZipBuilder = ZipBuilder()
    ) throws -> Data {
        let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
        </rootfiles></container>
        """
        var entries = [
            ZipBuilder.Entry(name: "mimetype", data: Data("application/epub+zip".utf8)),
            ZipBuilder.Entry(name: "META-INF/container.xml", data: Data(container.utf8)),
            ZipBuilder.Entry(name: "OEBPS/content.opf", data: Data(opf.utf8))
        ]
        entries += files.map { ZipBuilder.Entry(name: "OEBPS/" + $0.key, data: $0.value) }
        entries += rootFiles.map { ZipBuilder.Entry(name: $0.key, data: $0.value) }
        return try zip.build(entries)
    }

    /// Книга из двух глав с оглавлением.
    static func simpleEPUB(zip: ZipBuilder = ZipBuilder()) throws -> Data {
        try epub(
            opf: opf(
                manifest: chapterItem(id: "c1", href: "ch1.xhtml")
                    + chapterItem(id: "c2", href: "ch2.xhtml") + ncxItem,
                spine: ["c1", "c2"]
            ),
            files: [
                "ch1.xhtml": Data(chapter("<p>Первая глава</p>").utf8),
                "ch2.xhtml": Data(chapter("<p>Вторая глава</p>").utf8),
                "toc.ncx": Data(ncx(
                    navPoint("Начало", src: "ch1.xhtml") + navPoint("Конец", src: "ch2.xhtml#end")
                ).utf8)
            ],
            zip: zip
        )
    }
}
