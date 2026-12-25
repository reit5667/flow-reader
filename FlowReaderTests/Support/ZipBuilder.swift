import Foundation

/// Собирает ZIP-архивы в памяти, чтобы тестам не нужны были готовые файлы книг.
struct ZipBuilder {
    struct Entry {
        let name: String
        let data: Data
    }

    enum Compression {
        case stored
        case deflate
    }

    var compression: Compression = .deflate
    /// Размеры пишутся после данных, а в заголовке файла стоят нули. Так архивирует Finder на Mac.
    var usesDataDescriptors = false

    func build(_ entries: [Entry]) throws -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let name = Data(entry.name.utf8)
            let payload: Data
            let method: UInt16
            switch compression {
            case .stored:
                payload = entry.data
                method = 0
            case .deflate:
                payload = try (entry.data as NSData).compressed(using: .zlib) as Data
                method = 8
            }
            let checksum = Self.crc32(entry.data)
            let flags: UInt16 = 0x0800 | (usesDataDescriptors ? 0x0008 : 0)
            let localOffset = UInt32(archive.count)

            archive.append(uint32: 0x0403_4B50)
            archive.append(uint16: 20)
            archive.append(uint16: flags)
            archive.append(uint16: method)
            archive.append(uint32: 0) // время и дата
            archive.append(uint32: usesDataDescriptors ? 0 : checksum)
            archive.append(uint32: usesDataDescriptors ? 0 : UInt32(payload.count))
            archive.append(uint32: usesDataDescriptors ? 0 : UInt32(entry.data.count))
            archive.append(uint16: UInt16(name.count))
            archive.append(uint16: 0)
            archive.append(name)
            archive.append(payload)
            if usesDataDescriptors {
                archive.append(uint32: 0x0807_4B50)
                archive.append(uint32: checksum)
                archive.append(uint32: UInt32(payload.count))
                archive.append(uint32: UInt32(entry.data.count))
            }

            centralDirectory.append(uint32: 0x0201_4B50)
            centralDirectory.append(uint16: 20)
            centralDirectory.append(uint16: 20)
            centralDirectory.append(uint16: flags)
            centralDirectory.append(uint16: method)
            centralDirectory.append(uint32: 0) // время и дата
            centralDirectory.append(uint32: checksum)
            centralDirectory.append(uint32: UInt32(payload.count))
            centralDirectory.append(uint32: UInt32(entry.data.count))
            centralDirectory.append(uint16: UInt16(name.count))
            centralDirectory.append(uint16: 0) // extra
            centralDirectory.append(uint16: 0) // комментарий
            centralDirectory.append(uint16: 0) // номер диска
            centralDirectory.append(uint16: 0) // внутренние атрибуты
            centralDirectory.append(uint32: 0) // внешние атрибуты
            centralDirectory.append(uint32: localOffset)
            centralDirectory.append(name)
        }

        let centralOffset = UInt32(archive.count)
        archive.append(centralDirectory)
        archive.append(uint32: 0x0605_4B50)
        archive.append(uint16: 0)
        archive.append(uint16: 0)
        archive.append(uint16: UInt16(entries.count))
        archive.append(uint16: UInt16(entries.count))
        archive.append(uint32: UInt32(centralDirectory.count))
        archive.append(uint32: centralOffset)
        archive.append(uint16: 0)
        return archive
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(uint32 value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
