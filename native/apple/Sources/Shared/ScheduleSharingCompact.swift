import Foundation

enum ScheduleSharingCompact {
    static func encode(_ payload: SharedSchedulePayload) throws -> Data {
        let canonical = try ScheduleSharingCodec.validated(payload)
        _ = try ScheduleSharingCodec.encode(canonical)
        return try encodeCanonical(canonical)
    }

    private static func encodeCanonical(_ payload: SharedSchedulePayload) throws -> Data {
        let parts = payload.start.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw ScheduleSharingError.invalidFormat }
        var data = Data([UInt8(parts[0] - 2000), UInt8(parts[1]), UInt8(parts[2])])
        let rows = payload.courses
        appendUnsigned(rows.count, to: &data)

        // Swift String equality is canonically equivalent. The wire tables
        // deliberately use the original UTF-8 bytes as their identity.
        let pairs = table(rows.map { (name: $0.n, teacher: $0.t) }) { [Data($0.name.utf8), Data($0.teacher.utf8)] }
        let rooms = table(rows.map(\.r)) { Data($0.utf8) }
        let weeks = table(rows.map(\.w)) { $0 }
        appendUnsigned(pairs.entries.count, to: &data)
        for pair in pairs.entries {
            appendString(pair.name, to: &data)
            appendString(pair.teacher, to: &data)
        }
        appendUnsigned(rooms.entries.count, to: &data)
        for room in rooms.entries { appendString(room, to: &data) }
        appendUnsigned(weeks.entries.count, to: &data)
        for week in weeks.entries { appendWeeks(week, to: &data) }

        appendColumn(pairs.indexes, cardinality: pairs.entries.count, to: &data)
        appendColumn(rooms.indexes, cardinality: rooms.entries.count, to: &data)
        appendColumn(weeks.indexes, cardinality: weeks.entries.count, to: &data)
        appendColumn(rows.map { $0.d - 1 }, cardinality: 7, to: &data)
        data.append(contentsOf: rows.map { UInt8(($0.s << 4) | $0.e) })
        guard data.count <= ScheduleSharingCodec.maximumBytes else { throw ScheduleSharingError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> SharedSchedulePayload {
        guard data.count <= ScheduleSharingCodec.maximumBytes else { throw ScheduleSharingError.tooLarge }
        var reader = Reader(bytes: Array(data))
        let year = try reader.byte(), month = try reader.byte(), day = try reader.byte()
        guard year <= 99, (1...12).contains(month), (1...31).contains(day) else { throw ScheduleSharingError.invalidFormat }
        let date = String(format: "%04d-%02d-%02d", 2000 + Int(year), Int(month), Int(day))
        let count = try reader.unsigned()
        guard (1...ScheduleSharingCodec.maximumCourses).contains(count) else { throw ScheduleSharingError.invalidFormat }

        let pairCount = try reader.tableCount(maximum: count)
        let pairs = try (0..<pairCount).map { _ in (name: try reader.string(), teacher: try reader.string()) }
        let roomCount = try reader.tableCount(maximum: count)
        let rooms = try (0..<roomCount).map { _ in try reader.string() }
        let weekCount = try reader.tableCount(maximum: count)
        let weeks = try (0..<weekCount).map { _ in try reader.weeks() }

        let pairIDs = try reader.column(count: count, cardinality: pairCount)
        let roomIDs = try reader.column(count: count, cardinality: roomCount)
        let weekIDs = try reader.column(count: count, cardinality: weekCount)
        let weekdays = try reader.column(count: count, cardinality: 7)
        let rows = try (0..<count).map { i in
            let slots = try reader.byte()
            let pair = pairs[pairIDs[i]]
            return SharedScheduleCourse(n: pair.name, t: pair.teacher, r: rooms[roomIDs[i]], d: weekdays[i] + 1,
                                        s: Int(slots >> 4), e: Int(slots & 15), w: weeks[weekIDs[i]])
        }
        guard reader.isFinished else { throw ScheduleSharingError.invalidFormat }
        let payload = try ScheduleSharingCodec.validated(.init(v: 1, start: date, courses: rows))
        _ = try ScheduleSharingCodec.encode(payload)
        // The canonical reconstruction rejects duplicate/unreferenced entries,
        // non-first-occurrence IDs, and nonminimal string and week encodings.
        guard try encodeCanonical(payload) == data else { throw ScheduleSharingError.invalidFormat }
        return payload
    }

    private static func table<Value, Key: Hashable>(_ values: [Value], key: (Value) -> Key) -> (entries: [Value], indexes: [Int]) {
        var entries = [Value]()
        var byKey = [Key: Int]()
        var indexes = [Int]()
        for value in values {
            let identity = key(value)
            if let index = byKey[identity] {
                indexes.append(index)
            } else {
                let index = entries.count
                entries.append(value)
                byKey[identity] = index
                indexes.append(index)
            }
        }
        return (entries, indexes)
    }

    private static func appendUnsigned(_ value: Int, to data: inout Data) {
        if value < 128 {
            data.append(UInt8(value))
        } else {
            data.append(UInt8((value & 127) | 128))
            data.append(UInt8(value >> 7))
        }
    }

    private static func appendString(_ value: String, to data: inout Data) {
        let utf8 = value.utf8
        let utf16 = value.utf16
        if utf16.count * 2 < utf8.count {
            appendUnsigned(utf16.count * 4 + 1, to: &data)
            for unit in utf16 {
                data.append(UInt8(truncatingIfNeeded: unit))
                data.append(UInt8(unit >> 8))
            }
        } else {
            appendUnsigned(utf8.count * 2, to: &data)
            data.append(contentsOf: utf8)
        }
    }

    private static func appendWeeks(_ weeks: [Int], to data: inout Data) {
        let first = weeks[0], last = weeks[weeks.count - 1]
        if weeks.count == 1 {
            data.append(UInt8(first))
        } else if last - first + 1 == weeks.count {
            data.append(UInt8(64 + first))
            data.append(UInt8(last))
        } else {
            data.append(UInt8(128 + weeks.count))
            data.append(contentsOf: weeks.map(UInt8.init))
        }
    }

    private static func bitWidth(_ cardinality: Int) -> Int {
        Int.bitWidth - (cardinality - 1).leadingZeroBitCount
    }

    private static func appendColumn(_ values: [Int], cardinality: Int, to data: inout Data) {
        let width = bitWidth(cardinality)
        guard width > 0 else { return }
        var buffer: UInt32 = 0
        var bits = 0
        for value in values {
            buffer |= UInt32(value) << bits
            bits += width
            while bits >= 8 {
                data.append(UInt8(truncatingIfNeeded: buffer))
                buffer >>= 8
                bits -= 8
            }
        }
        if bits > 0 { data.append(UInt8(buffer)) }
    }

    private struct Reader {
        let bytes: [UInt8]
        private var offset = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        var isFinished: Bool { offset == bytes.count }

        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw ScheduleSharingError.invalidFormat }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func unsigned() throws -> Int {
            let first = try byte()
            if first < 128 { return Int(first) }
            let second = try byte()
            guard (1..<128).contains(second) else { throw ScheduleSharingError.invalidFormat }
            return Int(first & 127) | (Int(second) << 7)
        }

        mutating func tableCount(maximum: Int) throws -> Int {
            let count = try unsigned()
            guard (1...maximum).contains(count) else { throw ScheduleSharingError.invalidFormat }
            return count
        }

        mutating func string() throws -> String {
            let tag = try unsigned()
            let length = tag >> 1
            let utf16 = tag & 1 != 0
            guard length <= (utf16 ? 256 : 384), !utf16 || length % 2 == 0,
                  length <= bytes.count - offset else { throw ScheduleSharingError.invalidFormat }
            let raw = bytes[offset..<(offset + length)]
            offset += length
            let text: String
            if utf16 {
                let units = stride(from: raw.startIndex, to: raw.endIndex, by: 2).map { i in
                    UInt16(raw[i]) | (UInt16(raw[i + 1]) << 8)
                }
                text = String(decoding: units, as: UTF16.self)
                guard text.utf16.elementsEqual(units) else { throw ScheduleSharingError.invalidFormat }
            } else {
                text = String(decoding: raw, as: UTF8.self)
                guard text.utf8.elementsEqual(raw) else { throw ScheduleSharingError.invalidFormat }
            }
            guard text.utf16.count <= 128 else { throw ScheduleSharingError.invalidFormat }
            return text
        }

        mutating func weeks() throws -> [Int] {
            let tag = Int(try byte())
            switch tag {
            case 1...53: return [tag]
            case 65...117:
                let first = tag - 64, last = Int(try byte())
                guard first < last, last <= 53 else { throw ScheduleSharingError.invalidFormat }
                return Array(first...last)
            case 130...181:
                let values = try (0..<(tag - 128)).map { _ in Int(try byte()) }
                guard values.allSatisfy({ (1...53).contains($0) }),
                      zip(values, values.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else {
                    throw ScheduleSharingError.invalidFormat
                }
                return values
            default: throw ScheduleSharingError.invalidFormat
            }
        }

        mutating func column(count: Int, cardinality: Int) throws -> [Int] {
            let width = bitWidth(cardinality)
            guard width > 0 else { return Array(repeating: 0, count: count) }
            let mask = (UInt32(1) << width) - 1
            var buffer: UInt32 = 0
            var bits = 0
            var values = [Int]()
            values.reserveCapacity(count)
            for _ in 0..<count {
                while bits < width {
                    buffer |= UInt32(try byte()) << bits
                    bits += 8
                }
                let value = Int(buffer & mask)
                guard value < cardinality else { throw ScheduleSharingError.invalidFormat }
                values.append(value)
                buffer >>= width
                bits -= width
            }
            guard buffer == 0 else { throw ScheduleSharingError.invalidFormat }
            return values
        }
    }
}
