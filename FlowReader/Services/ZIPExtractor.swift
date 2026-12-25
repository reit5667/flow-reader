import Foundation

enum ZIPExtractorError: Error {
    case corruptedEntry
}

/// Minimal PKZip reader shared by EPUB parsing and ZIP import.
enum ZIPExtractor {

    static func extract(data: Data, to destDir: URL) throws {
        let bytes = [UInt8](data)
        let count = bytes.count

        // Parse Central Directory for correct sizes (handles data descriptors)
        guard let eocdPos = findEOCD(bytes: bytes, count: count) else { return }

        let cdOffset = int32LE(bytes, eocdPos + 16)
        let cdCount  = int16LE(bytes, eocdPos + 8)

        var cdPos = cdOffset
        for _ in 0..<cdCount {
            guard cdPos + 46 <= count,
                  bytes[cdPos] == 0x50, bytes[cdPos+1] == 0x4B,
                  bytes[cdPos+2] == 0x01, bytes[cdPos+3] == 0x02 else { break }

            let compression      = UInt16(bytes[cdPos+10]) | (UInt16(bytes[cdPos+11]) << 8)
            let compressedSize   = int32LE(bytes, cdPos + 20)
            let uncompressedSize = int32LE(bytes, cdPos + 24)
            let fnLen            = int16LE(bytes, cdPos + 28)
            let extraLen         = int16LE(bytes, cdPos + 30)
            let commentLen       = int16LE(bytes, cdPos + 32)
            let lhOffset         = int32LE(bytes, cdPos + 42)

            let fnStart = cdPos + 46
            let fnEnd   = fnStart + fnLen
            guard fnEnd <= count else { break }

            let fnBytes = Array(bytes[fnStart..<fnEnd])
            let filename = String(bytes: fnBytes, encoding: .utf8)
                        ?? String(bytes: fnBytes, encoding: .windowsCP1251)
                        ?? String(bytes: fnBytes, encoding: .isoLatin1)
                        ?? ""

            cdPos += 46 + fnLen + extraLen + commentLen

            guard !filename.isEmpty, !filename.hasSuffix("/") else { continue }
            // "../" in a name would place the file outside destDir
            guard !filename.components(separatedBy: "/").contains("..") else { continue }

            // Seek to local header to find actual data offset
            guard lhOffset + 30 <= count,
                  bytes[lhOffset] == 0x50, bytes[lhOffset+1] == 0x4B,
                  bytes[lhOffset+2] == 0x03, bytes[lhOffset+3] == 0x04 else { continue }

            let lhFnLen    = int16LE(bytes, lhOffset + 26)
            let lhExtraLen = int16LE(bytes, lhOffset + 28)
            let dataStart  = lhOffset + 30 + lhFnLen + lhExtraLen
            let dataEnd    = dataStart + compressedSize
            guard dataEnd <= count else { continue }

            let fileURL = destDir.appendingPathComponent(filename)
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            let compressedData = Data(bytes[dataStart..<dataEnd])
            let fileData: Data
            if compression == 8 {
                fileData = try rawInflate(compressedData, outputSize: uncompressedSize)
            } else {
                fileData = compressedData
            }
            try fileData.write(to: fileURL)
        }
    }

    private static func findEOCD(bytes: [UInt8], count: Int) -> Int? {
        var i = count - 22
        while i >= 0 {
            if bytes[i] == 0x50, bytes[i+1] == 0x4B, bytes[i+2] == 0x05, bytes[i+3] == 0x06 { return i }
            i -= 1
        }
        return nil
    }

    private static func int32LE(_ b: [UInt8], _ o: Int) -> Int {
        Int(UInt32(b[o]) | (UInt32(b[o+1]) << 8) | (UInt32(b[o+2]) << 16) | (UInt32(b[o+3]) << 24))
    }

    private static func int16LE(_ b: [UInt8], _ o: Int) -> Int {
        Int(UInt16(b[o]) | (UInt16(b[o+1]) << 8))
    }

    // MARK: - Raw deflate (ZIP method 8, no zlib header/checksum wrapper)

    private static func rawInflate(_ compressed: Data, outputSize: Int) throws -> Data {
        guard !compressed.isEmpty, outputSize > 0 else { return Data() }

        var output = Data(count: outputSize)
        var status = Int32(Z_DATA_ERROR)

        compressed.withUnsafeBytes { src in
            guard let srcBase = src.baseAddress else { return }
            output.withUnsafeMutableBytes { dst in
                guard let dstBase = dst.baseAddress else { return }
                var strm = z_stream()
                strm.next_in  = UnsafeMutablePointer<Bytef>(mutating: srcBase.assumingMemoryBound(to: Bytef.self))
                strm.avail_in = uInt(compressed.count)
                strm.next_out = dstBase.assumingMemoryBound(to: Bytef.self)
                strm.avail_out = uInt(outputSize)
                guard inflateInit2_(&strm, -15, "1.2.11", Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return }
                status = inflate(&strm, Z_FINISH)
                inflateEnd(&strm)
            }
        }

        guard status == Z_STREAM_END else {
            throw ZIPExtractorError.corruptedEntry
        }
        return output
    }
}
