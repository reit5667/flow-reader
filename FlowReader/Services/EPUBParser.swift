import Foundation

struct EPUBSpineItem {
    let html: String
    let baseURL: URL
}

struct EPUBMetadata {
    let title: String
    let author: String
    let coverData: Data?
    let spineItems: [EPUBSpineItem]
    let tocItems: [TOCItem]
}

enum EPUBParserError: Error {
    case notAnEPUB
    case missingOPF
    case missingSpine
    case xmlParseError
}

final class EPUBParser: NSObject {

    func parse(fileURL: URL) throws -> EPUBMetadata {
        let unzipDir = try unzip(epubURL: fileURL)
        defer { try? FileManager.default.removeItem(at: unzipDir) }

        let opfURL = try findOPF(in: unzipDir)
        return try parseOPF(opfURL: opfURL, epubRoot: opfURL.deletingLastPathComponent(), metadataOnly: false)
    }

    func parseMetadataOnly(fileURL: URL) throws -> EPUBMetadata {
        let unzipDir = try unzip(epubURL: fileURL)
        defer { try? FileManager.default.removeItem(at: unzipDir) }

        let opfURL = try findOPF(in: unzipDir)
        return try parseOPF(opfURL: opfURL, epubRoot: opfURL.deletingLastPathComponent(), metadataOnly: true)
    }

    // MARK: - Unzip

    private func unzip(epubURL: URL) throws -> URL {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let data = try Data(contentsOf: epubURL)
        try ZIPExtractor.extract(data: data, to: dest)
        return dest
    }

    // MARK: - OPF location

    private func findOPF(in dir: URL) throws -> URL {
        let containerURL = dir.appendingPathComponent("META-INF/container.xml")
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            throw EPUBParserError.notAnEPUB
        }

        let parser = ContainerXMLParser()
        guard let opfRelPath = try parser.parse(url: containerURL) else {
            throw EPUBParserError.missingOPF
        }

        return dir.appendingPathComponent(opfRelPath)
    }

    // MARK: - OPF parsing

    private func parseOPF(opfURL: URL, epubRoot: URL, metadataOnly: Bool) throws -> EPUBMetadata {
        let parser = OPFParser()
        let result = try parser.parse(url: opfURL)

        var coverData: Data?
        if let coverHref = result.coverHref {
            coverData = try? Data(contentsOf: resolve(coverHref, in: epubRoot))
        }

        if metadataOnly {
            return EPUBMetadata(
                title: result.title.isEmpty ? "Unknown" : result.title,
                author: result.author.isEmpty ? "Unknown" : result.author,
                coverData: coverData,
                spineItems: [],
                tocItems: []
            )
        }

        // Read spine HTML content now (before defer cleanup deletes unzipDir).
        // Images are embedded as base64 data URIs so no baseURL is needed after cleanup.
        let spineItems: [EPUBSpineItem] = result.spineHrefs.compactMap { href in
            let url = resolve(href, in: epubRoot)
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let baseDir = url.deletingLastPathComponent()
            let embeddedHTML = embedImages(in: html, baseDir: baseDir)
            return EPUBSpineItem(html: embeddedHTML, baseURL: baseDir)
        }

        // Parse NCX for TOC
        var tocItems: [TOCItem] = []
        if let ncxHref = result.ncxHref {
            let ncxURL = resolve(ncxHref, in: epubRoot)
            tocItems = (try? NCXParser().parse(url: ncxURL, spineHrefs: result.spineHrefs)) ?? []
        }
        if tocItems.isEmpty {
            tocItems = spineItems.enumerated().map { TOCItem(index: $0.offset, title: "Глава \($0.offset + 1)") }
        }

        return EPUBMetadata(
            title: result.title.isEmpty ? "Unknown" : result.title,
            author: result.author.isEmpty ? "Unknown" : result.author,
            coverData: coverData,
            spineItems: spineItems,
            tocItems: tocItems
        )
    }

    // Hrefs are URLs, so "chapter 1.xhtml" is usually written as "chapter%201.xhtml".
    // Some books skip the encoding, so the name as written is tried first.
    private func resolve(_ href: String, in root: URL) -> URL {
        let literal = root.appendingPathComponent(href)
        guard !FileManager.default.fileExists(atPath: literal.path),
              let decoded = href.removingPercentEncoding else { return literal }
        return root.appendingPathComponent(decoded)
    }

    // Replace relative img src with base64 data URIs so images survive temp dir cleanup.
    private func embedImages(in html: String, baseDir: URL) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "src=[\"']([^\"']+)[\"']",
            options: .caseInsensitive
        ) else { return html }

        let nsHtml = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
        let mutableResult = NSMutableString(string: html)
        var lengthDelta = 0

        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let originalRange = match.range(at: 1)
            let srcValue = nsHtml.substring(with: originalRange)

            if srcValue.hasPrefix("data:") || srcValue.hasPrefix("http") { continue }

            let cleanSrc = (srcValue.components(separatedBy: "#").first ?? srcValue)
                .removingPercentEncoding ?? srcValue
            if cleanSrc.isEmpty { continue }

            let imageURL = baseDir.appendingPathComponent(cleanSrc)
            guard let imageData = try? Data(contentsOf: imageURL) else { continue }

            let ext = imageURL.pathExtension.lowercased()
            let mimeType: String
            switch ext {
            case "png":  mimeType = "image/png"
            case "gif":  mimeType = "image/gif"
            case "svg":  mimeType = "image/svg+xml"
            case "webp": mimeType = "image/webp"
            default:     mimeType = "image/jpeg"
            }

            let dataURI = "data:\(mimeType);base64,\(imageData.base64EncodedString())"
            let adjustedRange = NSRange(location: originalRange.location + lengthDelta,
                                        length: originalRange.length)
            mutableResult.replaceCharacters(in: adjustedRange, with: dataURI)
            lengthDelta += dataURI.utf16.count - originalRange.length
        }

        return mutableResult as String
    }
}

// MARK: - container.xml parser

private final class ContainerXMLParser: NSObject, XMLParserDelegate {
    private var opfPath: String?
    private var parseError: Error?

    func parse(url: URL) throws -> String? {
        let data = try Data(contentsOf: url)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = self
        xmlParser.parse()
        if let error = parseError { throw error }
        return opfPath
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes: [String: String] = [:]) {
        if elementName == "rootfile" {
            opfPath = attributes["full-path"]
        }
    }
}

// MARK: - OPF parser result

private struct OPFResult {
    var title: String = ""
    var author: String = ""
    var coverHref: String?
    var spineHrefs: [String] = []
    var ncxHref: String?
}

private final class OPFParser: NSObject, XMLParserDelegate {
    private var result = OPFResult()
    private var manifest: [String: (href: String, mediaType: String)] = [:]
    private var spineIdRefs: [String] = []
    private var coverPropertyId: String?
    private var coverMetaId: String?
    private var coverGuessId: String?

    private var currentElement = ""
    private var currentText = ""
    private var parseError: Error?

    func parse(url: URL) throws -> OPFResult {
        let data = try Data(contentsOf: url)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = self
        xmlParser.parse()
        if let error = parseError { throw error }

        result.spineHrefs = spineIdRefs.compactMap { manifest[$0]?.href }

        // The id "cover" often belongs to the cover page, so (X)HTML items are skipped
        result.coverHref = [coverPropertyId, coverMetaId, coverGuessId]
            .compactMap { $0.flatMap { manifest[$0] } }
            .first { !$0.mediaType.contains("html") }?
            .href

        // Find NCX by media-type
        for (_, item) in manifest {
            if item.mediaType == "application/x-dtbncx+xml" || item.href.hasSuffix(".ncx") {
                result.ncxHref = item.href
                break
            }
        }

        return result
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attrs: [String: String] = [:]) {
        currentElement = elementName
        currentText = ""

        switch elementName {
        case "item":
            if let id = attrs["id"], let href = attrs["href"] {
                let mediaType = attrs["media-type"] ?? ""
                manifest[id] = (href: href, mediaType: mediaType)
                if attrs["properties"]?.components(separatedBy: " ").contains("cover-image") == true {
                    coverPropertyId = id
                }
                if (id == "cover-image" || id == "cover") && !mediaType.contains("html") {
                    coverGuessId = id
                }
            }
        case "itemref":
            if let idref = attrs["idref"] {
                spineIdRefs.append(idref)
            }
        case "meta":
            if attrs["name"] == "cover", let content = attrs["content"] {
                coverMetaId = content
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "dc:title", "title":
            if result.title.isEmpty { result.title = text }
        case "dc:creator", "creator":
            if result.author.isEmpty { result.author = text }
        default:
            break
        }
        currentText = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}

// MARK: - NCX parser

private final class NCXParser: NSObject, XMLParserDelegate {
    private struct NavPoint {
        var title: String = ""
        var src: String = ""
    }

    private var navPoints: [NavPoint] = []
    // Indices of the navPoints that are still open: chapters are nested inside parts
    private var openNavPoints: [Int] = []
    private var inNavLabel = false
    private var inText = false
    private var textBuf = ""

    func parse(url: URL, spineHrefs: [String]) throws -> [TOCItem] {
        let data = try Data(contentsOf: url)
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = self
        xmlParser.parse()

        return navPoints.filter { !$0.title.isEmpty }.enumerated().map { (i, np) in
            // Match src filename to spine index
            let srcFile = np.src.components(separatedBy: "#").first ?? np.src
            let srcFilename = filename(of: srcFile)
            let spineIndex = spineHrefs.firstIndex(where: { href in
                filename(of: href) == srcFilename
            }) ?? i
            return TOCItem(index: spineIndex, title: np.title)
        }
    }

    private func filename(of href: String) -> String {
        ((href.removingPercentEncoding ?? href) as NSString).lastPathComponent
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attrs: [String: String] = [:]) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        switch tag {
        case "navPoint":
            openNavPoints.append(navPoints.count)
            navPoints.append(NavPoint())
        case "navLabel":
            inNavLabel = true
        case "text" where inNavLabel:
            inText = true
            textBuf = ""
        case "content":
            if let current = openNavPoints.last {
                navPoints[current].src = attrs["src"] ?? ""
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { textBuf += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        switch tag {
        case "navLabel":
            inNavLabel = false
        case "text" where inText:
            inText = false
            if let current = openNavPoints.last {
                navPoints[current].title = textBuf.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            textBuf = ""
        case "navPoint":
            _ = openNavPoints.popLast()
        default:
            break
        }
    }
}
