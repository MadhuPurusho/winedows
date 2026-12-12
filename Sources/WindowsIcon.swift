import Foundation

enum WindowsIcon {
    static func read(_ url: URL) -> Data? {
        guard ["exe", "ico"].contains(url.pathExtension.lowercased()),
              (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }

        if url.pathExtension.lowercased() == "ico" {
            guard let data = try? file.read(upToCount: 2_000_001), data.count <= 2_000_000 else { return nil }
            return data
        }
        return executableIcon(in: file)
    }

    private static func executableIcon(in file: FileHandle) -> Data? {
        func read(_ offset: Int, _ count: Int) -> Data? {
            guard (try? file.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return data
        }

        guard let dos = read(0, 64), dos.little(0, 2) == 0x5A4D else { return nil }
        let peOffset = dos.little(60, 4)
        guard let pe = read(peOffset, 24), pe.little(0, 4) == 0x4550 else { return nil }
        let sectionCount = pe.little(6, 2)
        let optionalSize = pe.little(20, 2)
        guard sectionCount > 0, sectionCount <= 96, optionalSize >= 2,
              let optional = read(peOffset + 24, optionalSize),
              let sections = read(peOffset + 24 + optionalSize, sectionCount * 40) else { return nil }

        let directoryTable: Int
        switch optional.little(0, 2) {
        case 0x10B: directoryTable = 96
        case 0x20B: directoryTable = 112
        default: return nil
        }
        // The third PE data directory points to the resource tree.
        let resourceEntry = directoryTable + 16
        guard optional.count >= resourceEntry + 8, optional.little(directoryTable - 4, 4) >= 3 else { return nil }
        let resourceRVA = optional.little(resourceEntry, 4)
        let resourceLength = optional.little(resourceEntry + 4, 4)
        guard resourceRVA != 0, resourceLength >= 16 else { return nil }

        func fileOffset(rva: Int, size: Int) -> Int? {
            for section in stride(from: 0, to: sections.count, by: 40) {
                let delta = rva - sections.little(section + 12, 4)
                let rawSize = sections.little(section + 16, 4)
                if delta >= 0, delta + size <= rawSize {
                    return sections.little(section + 20, 4) + delta
                }
            }
            return nil
        }

        func resource(_ offset: Int, _ size: Int) -> Data? {
            guard offset >= 0, offset + size <= resourceLength,
                  let start = fileOffset(rva: resourceRVA + offset, size: size) else { return nil }
            return read(start, size)
        }

        func child(in directory: Int, id: Int? = nil) -> Int? {
            guard let header = resource(directory, 16) else { return nil }
            let count = header.little(12, 2) + header.little(14, 2)
            guard count > 0, count <= 4096, let entries = resource(directory + 16, count * 8) else { return nil }
            for index in stride(from: 0, to: entries.count, by: 8) {
                if id == nil || entries.little(index, 4) == id {
                    return entries.little(index + 4, 4)
                }
            }
            return nil
        }

        func payload(type: Int, id: Int? = nil) -> Data? {
            let directoryBit = 0x80000000
            guard let typeNode = child(in: 0, id: type), typeNode & directoryBit != 0,
                  let nameNode = child(in: typeNode ^ directoryBit, id: id), nameNode & directoryBit != 0,
                  let leaf = child(in: nameNode ^ directoryBit), leaf & directoryBit == 0,
                  let entry = resource(leaf, 16) else { return nil }
            let size = entry.little(4, 4)
            guard size > 0, size <= 2_000_000,
                  let position = fileOffset(rva: entry.little(0, 4), size: size) else { return nil }
            return read(position, size)
        }

        // RT_GROUP_ICON stores the dimensions and IDs of the individual RT_ICON images.
        guard let group = payload(type: 14), group.count >= 6, group.little(2, 2) == 1 else { return nil }
        let count = group.little(4, 2)
        guard count > 0, group.count >= 6 + count * 14 else { return nil }
        func dimension(at index: Int) -> Int {
            group[index] == 0 ? 256 : Int(group[index])
        }
        let entries = stride(from: 6, to: 6 + count * 14, by: 14).sorted {
            let left = dimension(at: $0)
            let right = dimension(at: $1)
            if left == right { return group.little($0 + 6, 2) > group.little($1 + 6, 2) }
            return left > right
        }
        for entry in entries {
            guard let image = payload(type: 3, id: group.little(entry + 12, 2)) else { continue }
            var icon = Data([0, 0, 1, 0, 1, 0])
            icon.append(group[entry..<(entry + 8)])
            var length = UInt32(image.count).littleEndian
            withUnsafeBytes(of: &length) { icon.append(contentsOf: $0) }
            icon.append(contentsOf: [22, 0, 0, 0])
            icon.append(image)
            return icon
        }
        return nil
    }
}

private extension Data {
    func little(_ offset: Int, _ count: Int) -> Int {
        (0..<count).reduce(0) { $0 | (Int(self[offset + $1]) << ($1 * 8)) }
    }
}
