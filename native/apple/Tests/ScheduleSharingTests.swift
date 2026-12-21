import XCTest
import zlib
#if os(macOS)
import AppKit
import SwiftUI
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

final class ScheduleSharingTests: XCTestCase {
    private let example = #"WTS1:{"v":1,"start":"2026-09-07","courses":[{"n":"数学","t":"张老师","r":"教1","d":1,"s":0,"e":1,"w":[1,3,1]}]}"#

    func testRoundTripNormalizesWeeksAndExcludesExamsSharedCoursesAndIdentifiers() throws {
        let original = try ScheduleSharingCodec.decode(example)
        XCTAssertEqual(original.courses.first?.w, [1, 3])
        let own = makeCourse(id: "FACULTY-DO-NOT-SHARE", name: "Regular", weeks: [3, 1, 1])
        let exam = makeCourse(id: "SECRET-EXAM-ID", name: "Exam", weeks: [1], kind: "exam")
        let shared = makeCourse(id: "SECRET-FRIEND-ID", name: "Friend", weeks: [1], kind: "shared-course")
        let other = makeCourse(id: "SECOND-PRIVATE-ID", name: "Other", weeks: [1])
        let schedule = ScheduleSnapshot(termID: "PRIVATE-TERM", termStartDate: "2026-09-07", fetchedAt: "PRIVATE-TIMESTAMP",
                                        courses: [own, exam, shared, other], accountKey: "PRIVATE-ACCOUNT")
        let text = try ScheduleSharingCodec.export(schedule: schedule)
        XCTAssertTrue(text.hasPrefix("WTS1:{"))
        XCTAssertFalse(text.contains("\n"))
        XCTAssertFalse(text.contains("PRIVATE"))
        XCTAssertFalse(text.contains("SECRET"))
        XCTAssertEqual(try ScheduleSharingCodec.decode(text).courses.map(\.n), ["Regular", "Other"])
        let selection = try ScheduleSharingCodec.export(schedule: schedule, selectedIDs: [own.id, exam.id, shared.id])
        XCTAssertEqual(try ScheduleSharingCodec.decode(selection).courses.map(\.n), ["Regular"])
        XCTAssertEqual(try ScheduleSharingCodec.decode(selection).courses.first?.w, [1, 3])
        XCTAssertThrowsError(try ScheduleSharingCodec.export(schedule: schedule, selectedIDs: []))
    }

    func testRejectsMalformedProtocolsControlsUnknownFieldsAndOversizeTransfers() throws {
        for (old, new) in [
            ("WTS1:", "OTHER:"), ("\"v\":1", "\"v\":true"), ("\"v\":1", "\"v\":2"),
            ("2026-09-07", "2026-09-08"), ("2026-09-07", "1900-01-01"), ("2026-09-07", "2026-02-30"),
            ("\"d\":1", "\"d\":false"), ("\"d\":1", "\"d\":8"), ("\"s\":0", "\"s\":2"),
            ("\"e\":1", "\"e\":14"), ("[1,3,1]", "[0]"), ("[1,3,1]", "[54]"), ("[1,3,1]", "[true]"), ("[1,3,1]", "[]"),
            ("数学", " "), ("数学", #"数学\u0009"#), ("数学", String(repeating: "😀", count: 65)),
            ("\"t\":\"张老师\"", "\"t\":null"), ("\"r\":\"教1\"", "\"r\":\"教1\",\"account\":\"secret\""),
            ("\"v\":1", #""v":1,"\u0076":1"#), ("\"d\":1", "\"d\":1,\"d\":1"),
            ("\"start\":", "\n\"start\":")
        ] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: old, with: new)), new)
        }
        let one = try XCTUnwrap(ScheduleSharingCodec.decode(example).courses.first)
        XCTAssertThrowsError(try ScheduleSharingCodec.encode(.init(v: 1, start: "2026-09-07", courses: Array(repeating: one, count: 513)))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example + String(repeating: " ", count: 128 * 1024))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
    }

    func testUnicodeQRCodeRoundTrip() throws {
        XCTAssertEqual(try ScheduleSharingCodec.qrText(for: example), example)
        let png = try ScheduleSharingQR.generatePNG(for: example)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: png), try ScheduleSharingCodec.decode(example))
        XCTAssertThrowsError(try ScheduleSharingQR.generatePNG(for: String(repeating: "数", count: 900))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .invalidFormat)
        }
        let tooLarge = try ScheduleSharingCodec.encode(noisyPayload(16))
        XCTAssertThrowsError(try ScheduleSharingQR.generatePNG(for: tooLarge)) {
            XCTAssertEqual($0 as? ScheduleSharingError, .qrTooLarge)
        }
    }

    func testQRTextThresholdAndOnlyUsesCompressionWhenShorter() throws {
        let small = paddedExample(bytes: 512)
        let larger = paddedExample(bytes: 513)
        XCTAssertEqual(small.utf8.count, 512)
        XCTAssertEqual(larger.utf8.count, 513)
        XCTAssertEqual(try ScheduleSharingCodec.qrText(for: small), small)
        let payload = try ScheduleSharingCodec.decode(larger)
        let oldCompression = try compressedWire(Data(larger.utf8))
        let newCompression = try compressedWire(ScheduleSharingCompact.encode(payload), prefix: "WTSZ2:")
        XCTAssertLessThan(newCompression.utf8.count, oldCompression.utf8.count)
        XCTAssertEqual(try ScheduleSharingCodec.qrText(for: larger), newCompression)

        let noisy = try ScheduleSharingCodec.encode(noisyPayload(1, longFields: true))
        XCTAssertGreaterThan(noisy.utf8.count, 512)
        XCTAssertGreaterThan(try compressedWire(Data(noisy.utf8)).utf8.count, noisy.utf8.count)
        let compactNoise = try compressedWire(ScheduleSharingCompact.encode(ScheduleSharingCodec.decode(noisy)), prefix: "WTSZ2:")
        XCTAssertLessThan(compactNoise.utf8.count, noisy.utf8.count)
        XCTAssertEqual(try ScheduleSharingCodec.qrText(for: noisy), compactNoise)
    }

    func testCompressedQRRoundTripForEntireTerm() throws {
        let subjects = ["高等数学", "大学物理", "线性代数", "数据结构", "数字电路", "信号与系统", "计算机网络", "概率统计", "大学英语", "实验课程", "工程实践"]
        let rows = (0..<55).map { index in
            SharedScheduleCourse(n: "合成\(subjects[index % subjects.count])\(index + 1)", t: "示例教师\(index % 13 + 1)",
                r: "示例教\(index % 5 + 1)-\(201 + index % 18)", d: index % 7 + 1,
                s: index % 12, e: index % 12 + 1, w: (1...16).filter { index % 3 == 0 || ($0 + index) % 2 == 0 })
        }
        let original = SharedSchedulePayload(v: 1, start: "2026-09-07", courses: rows)
        let text = try ScheduleSharingCodec.encode(original)
        let compact = try ScheduleSharingCodec.qrText(for: text)
        XCTAssertTrue(text.hasPrefix(ScheduleSharingCodec.prefix))
        XCTAssertGreaterThan(text.utf8.count, 2331)
        XCTAssertTrue(compact.hasPrefix(ScheduleSharingCodec.compactPrefix))
        XCTAssertLessThan(compact.utf8.count, 2331)
        XCTAssertLessThan(compact.utf8.count, try compressedWire(Data(text.utf8)).utf8.count)
        XCTAssertEqual(try ScheduleSharingCodec.decode(compact), original)
        XCTAssertEqual(try ScheduleSharingCodec.decode(text), original)
        let png = try ScheduleSharingQR.generatePNG(for: text)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: png), original)
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "apple-sharing-55-synthetic-courses"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCompactRepeatedCourseTermFitsIn512Bytes() throws {
        let subjects = ["高等数学", "大学物理", "线性代数", "数据结构", "数字电路", "信号与系统", "计算机网络", "概率统计", "大学英语", "实验课程", "工程实践"]
        let rows = (0..<55).map { index in
            let subject = index % subjects.count
            return SharedScheduleCourse(n: "合成\(subjects[subject])", t: "示例教师\(subject + 1)",
                r: "示例教\(subject % 5 + 1)-\(201 + subject)", d: index % 7 + 1,
                s: index % 12, e: index % 12 + 1, w: (1...16).filter { index % 3 == 0 || ($0 + index) % 2 == 0 })
        }
        let original = SharedSchedulePayload(v: 1, start: "2026-09-07", courses: rows)
        let text = try ScheduleSharingCodec.encode(original)
        let compact = try ScheduleSharingCodec.qrText(for: text)
        XCTAssertGreaterThan(try compressedWire(Data(text.utf8)).utf8.count, 512)
        XCTAssertTrue(compact.hasPrefix(ScheduleSharingCodec.compactPrefix))
        XCTAssertLessThanOrEqual(compact.utf8.count, 512)
        let png = try ScheduleSharingQR.generatePNG(for: text)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: png), original)
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "apple-compact-55-recurring-courses"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testQRRetainsZ1WhenRepeatedRowsCompressMoreEfficiently() throws {
        var state: UInt32 = 2
        let rows = (0..<512).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            let id = Int(state >> 16) % 7
            return SharedScheduleCourse(n: "C\(id)", t: "T\(id % 3)", r: "R\(id % 5)", d: id % 7 + 1,
                                        s: id % 14, e: id % 14, w: [id % 53 + 1])
        }
        let payload = SharedSchedulePayload(v: 1, start: "2026-09-07", courses: rows)
        let plain = try ScheduleSharingCodec.encode(payload)
        let z1 = try compressedWire(Data(plain.utf8))
        let z2 = try compressedWire(ScheduleSharingCompact.encode(payload), prefix: "WTSZ2:")
        XCTAssertLessThan(z1.utf8.count, z2.utf8.count)
        XCTAssertEqual(try ScheduleSharingCodec.qrText(for: plain), z1)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: ScheduleSharingQR.generatePNG(for: plain)), payload)
    }

    func testQRCodeFallsBackToLowCorrectionForLargerValidTransfer() throws {
        let payload = noisyPayload(15)
        let text = try ScheduleSharingCodec.encode(payload)
        let compact = try ScheduleSharingCodec.qrText(for: text)
        XCTAssertGreaterThan(try compressedWire(Data(text.utf8)).utf8.count, ScheduleSharingCodec.maximumQRBytes)
        XCTAssertGreaterThan(compact.utf8.count, 2331)
        XCTAssertLessThanOrEqual(compact.utf8.count, ScheduleSharingCodec.maximumQRBytes)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: ScheduleSharingQR.generatePNG(for: text)), payload)
    }

    func testCompressedShareCommonFixtureAndStrictEnvelope() throws {
        let bundle = Bundle(for: type(of: self))
        let plainURL = try XCTUnwrap(bundle.url(forResource: "schedule-share-v1", withExtension: "txt"))
        let compactURL = try XCTUnwrap(bundle.url(forResource: "schedule-share-z1", withExtension: "txt"))
        let plain = try String(contentsOf: plainURL, encoding: .utf8).trimmingCharacters(in: .newlines)
        let compact = try String(contentsOf: compactURL, encoding: .utf8).trimmingCharacters(in: .newlines)
        XCTAssertEqual(try ScheduleSharingCodec.decode(compact), try ScheduleSharingCodec.decode(plain))
        XCTAssertEqual(try ScheduleSharingCodec.decode(" \n" + compact + "\n "), try ScheduleSharingCodec.decode(plain))
        XCTAssertEqual(compact, try compressedWire(Data(plain.utf8)))

        for bad in ["WTSZ1:", "WTSZ1:A", "WTSZ1:_+", compact + "=", compact + " A", String(compact.dropLast()) + "x"] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(bad), bad)
        }
        XCTAssertThrowsError(try ScheduleSharingCodec.decode("WTSZ1:" + String(repeating: "A", count: 2945))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(compact + String(repeating: " ", count: ScheduleSharingCodec.maximumBytes))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
    }

    func testCompressedShareRejectsInvalidStreamsAndInnerText() throws {
        let valid = try zlibData(Data(example.utf8))
        var badChecksum = valid
        badChecksum[badChecksum.count - 1] ^= 1
        for stream in [Data(valid.dropLast()), badChecksum, valid + Data([0]), valid + valid] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(compressedWire(fromStream: stream)))
        }
        for raw in [Data([0xFF]), Data([0xEF, 0xBB, 0xBF]) + Data(example.utf8), Data((" " + example).utf8),
                    Data((example + " ").utf8), Data((example + "\n").utf8),
                    Data(example.replacingOccurrences(of: "\"v\":1", with: "\"v\":1,\"v\":1").utf8),
                    Data(example.replacingOccurrences(of: "\"d\":1", with: "\"d\":8").utf8),
                    Data(try compressedWire(Data(example.utf8)).utf8)] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(compressedWire(raw)))
        }
        let atLimit = try compressedWire(Data(paddedExample(bytes: ScheduleSharingCodec.maximumBytes).utf8))
        XCTAssertEqual(try ScheduleSharingCodec.decode(atLimit), try ScheduleSharingCodec.decode(example))
        let overLimit = try compressedWire(Data(paddedExample(bytes: ScheduleSharingCodec.maximumBytes + 1).utf8))
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(overLimit)) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
    }

    func testCompactCommonVectorsHaveExactCanonicalBinary() throws {
        for suffix in ["", "-multi"] {
            let plain = try shareFixture("schedule-share-v1" + suffix)
            let compact = try shareFixture("schedule-share-z2" + suffix)
            let payload = try ScheduleSharingCodec.decode(plain)
            let raw = try compactFixtureBytes(compact)
            XCTAssertEqual(try ScheduleSharingCompact.encode(payload), raw)
            XCTAssertEqual(try ScheduleSharingCompact.decode(raw), payload)
            XCTAssertEqual(try ScheduleSharingCodec.decode(" \n" + compact + "\n "), payload)
            if suffix == "-multi" {
                XCTAssertEqual(payload.courses.count, 14)
                XCTAssertEqual(payload.courses.first, payload.courses.last)
                XCTAssertEqual(try ScheduleSharingCodec.qrText(for: plain), try compressedWire(raw, prefix: "WTSZ2:"))
            } else {
                XCTAssertEqual(try ScheduleSharingCodec.qrText(for: plain), plain)
            }
        }
    }

    func testCompactNineBitTablesKeepExactStringIdentityAndEveryRow() throws {
        let rows = (0..<300).map { i in
            SharedScheduleCourse(n: "合成\(i) 📚", t: "Teacher \(i)", r: "Room \(i)", d: i % 7 + 1,
                                 s: i % 14, e: i % 14, w: (1...9).filter { (i + 1) & (1 << ($0 - 1)) != 0 })
        }
        let wide = SharedSchedulePayload(v: 1, start: "2024-02-26", courses: rows + [rows[0]])
        XCTAssertEqual(try ScheduleSharingCompact.decode(ScheduleSharingCompact.encode(wide)), wide)

        let composed = "é", decomposed = "e\u{0301}"
        XCTAssertEqual(composed, decomposed)
        XCTAssertNotEqual(Data(composed.utf8), Data(decomposed.utf8))
        let exactRows = [
            SharedScheduleCourse(n: composed, t: decomposed, r: composed, d: 1, s: 0, e: 1, w: [1]),
            SharedScheduleCourse(n: decomposed, t: decomposed, r: decomposed, d: 1, s: 0, e: 1, w: [1]),
            SharedScheduleCourse(n: composed, t: composed, r: decomposed, d: 1, s: 0, e: 1, w: [1]),
        ]
        let exact = SharedSchedulePayload(v: 1, start: "2026-09-07", courses: exactRows + [exactRows[0]])
        let text = try ScheduleSharingCodec.encode(exact)
        let validated = try ScheduleSharingCodec.decode(text)
        let decoded = try ScheduleSharingCodec.decode(compressedWire(ScheduleSharingCompact.encode(validated), prefix: "WTSZ2:"))
        XCTAssertEqual(decoded.courses.count, exact.courses.count)
        for (received, original) in zip(decoded.courses, exact.courses) {
            XCTAssertEqual(Data(received.n.utf8), Data(original.n.utf8))
            XCTAssertEqual(Data(received.t.utf8), Data(original.t.utf8))
            XCTAssertEqual(Data(received.r.utf8), Data(original.r.utf8))
        }
    }

    func testCompactRejectsNoncanonicalBinaryAndMalformedEnvelope() throws {
        let fixture = try shareFixture("schedule-share-z2")
        let single = try compactFixtureBytes(fixture)
        let multi = try compactFixtureBytes(shareFixture("schedule-share-z2-multi"))
        var malformed = [Data(), Data(single.dropLast()), single + Data([0])]
        // The single-row vector has 1-byte counts and a 4-byte UTF-16LE name.
        for (offset, value) in [(0, 100), (1, 13), (2, 8), (3, 0), (4, 2), (5, 7), (24, 0), (26, 1), (26, 2), (27, 0x80), (28, 0xEE), (28, 0x10)] {
            var invalid = single
            invalid[offset] = UInt8(value)
            malformed.append(invalid)
        }
        for count in [[0x81, 0], [0x81, 0x80, 1], [0x81, 4]] as [[UInt8]] {
            var invalid = single
            invalid.replaceSubrange(3...3, with: count)
            malformed.append(invalid)
        }
        // Invalid UTF-8, unpaired surrogate, and a longer UTF-8 encoding of 数学.
        for name in [Data([2, 0xFF]), Data([5, 0, 0xD8]), Data([12]) + Data("数学".utf8)] {
            var invalid = single
            invalid.replaceSubrange(5..<10, with: name)
            malformed.append(invalid)
        }
        var invalidID = multi
        invalidID[121] = (invalidID[121] & 0xF8) | 7
        malformed.append(invalidID)
        // Two pair entries, with all other tables of size one. Reject duplicate
        // pairs, unreferenced pairs, and first-occurrence order reversal.
        let duplicate = Data([26, 9, 7, 2, 2, 2, 65, 0, 2, 65, 0, 1, 0, 1, 1, 2, 0, 1, 1])
        malformed.append(duplicate)
        var unreferenced = duplicate
        unreferenced[9] = 66
        unreferenced[15] = 0
        malformed.append(unreferenced)
        var outOfOrder = unreferenced
        outOfOrder[15] = 1
        malformed.append(outOfOrder)
        for raw in malformed {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(compressedWire(raw, prefix: "WTSZ2:")))
        }
        let stream = try zlibData(single)
        var checksum = stream
        checksum[checksum.count - 1] ^= 1
        for invalid in [Data(stream.dropLast()), checksum, stream + Data([0]), stream + stream] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(compressedWire(fromStream: invalid, prefix: "WTSZ2:")))
        }
        for invalid in ["WTSZ2:", "WTSZ2:A", "WTSZ2:_+", fixture + "=", fixture + " A", String(fixture.dropLast()) + "R"] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(invalid))
        }
        XCTAssertThrowsError(try ScheduleSharingCodec.decode("WTSZ2:" + String(repeating: "A", count: 2945)))
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(fixture + String(repeating: " ", count: ScheduleSharingCodec.maximumBytes)))
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(compressedWire(Data(repeating: 0, count: ScheduleSharingCodec.maximumBytes + 1), prefix: "WTSZ2:")))
    }

    func testCompactRejectsPayloadTooLargeForNormalizedText() throws {
        // 512 rows of one name/teacher pair, one room and one week list.
        // Each table string contains 128 ASCII units. The binary is compact,
        // but the normalized WTS1 record exceeds 128 KiB.
        var raw = Data([26, 9, 7, 0x80, 4, 1])
        let field = Data([0x80, 2]) + Data(repeating: 65, count: 128)
        raw.append(field)
        raw.append(field)
        raw.append(1)
        raw.append(field)
        raw.append(contentsOf: [1, 1])
        raw.append(Data(repeating: 0, count: 512 * 3 / 8 + 512))
        let compact = try compressedWire(raw, prefix: "WTSZ2:")
        XCTAssertLessThan(compact.utf8.count, 2950)
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(compact)) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
    }

    private func shareFixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: type(of: self)).url(forResource: name, withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines)
    }

    private func compactFixtureBytes(_ text: String) throws -> Data {
        let encoded = String(text.dropFirst(6)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let input = try XCTUnwrap(Data(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)))
        var raw = Data(count: ScheduleSharingCodec.maximumBytes)
        var size = uLongf(raw.count)
        var consumed = uLong(input.count)
        let result = raw.withUnsafeMutableBytes { output in
            input.withUnsafeBytes { input in
                uncompress2(output.bindMemory(to: Bytef.self).baseAddress, &size, input.bindMemory(to: Bytef.self).baseAddress, &consumed)
            }
        }
        XCTAssertEqual(result, Z_OK)
        XCTAssertEqual(Int(consumed), input.count)
        raw.count = Int(size)
        return raw
    }

    private func paddedExample(bytes: Int) -> String {
        example.replacingOccurrences(of: "WTS1:{", with: "WTS1:{" + String(repeating: " ", count: bytes - example.utf8.count))
    }

    private func noisyPayload(_ count: Int, longFields: Bool = false) -> SharedSchedulePayload {
        let alphabet = longFields ? (UInt8(33)...UInt8(126)).filter { $0 != 34 && $0 != 92 }
            : Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-".utf8)
        var state: UInt32 = 0x17b2
        func token(_ length: Int) -> String {
            String(decoding: (0..<length).map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return alphabet[Int(state >> (longFields ? 16 : 24)) % alphabet.count]
            }, as: UTF8.self)
        }
        let courses = (0..<count).map { index in
            SharedScheduleCourse(n: token(longFields ? 128 : 84), t: token(longFields ? 128 : 48), r: token(longFields ? 128 : 48),
                                 d: index % 7 + 1, s: 0, e: 1, w: longFields ? Array(1...53) : [1, 3, 5, 7, 9])
        }
        return .init(v: 1, start: "2026-09-07", courses: courses)
    }

    private func zlibData(_ raw: Data) throws -> Data {
        var data = Data(count: Int(compressBound(uLong(raw.count))))
        var count = uLongf(data.count)
        let result = data.withUnsafeMutableBytes { output in
            raw.withUnsafeBytes { input in
                compress2(output.bindMemory(to: Bytef.self).baseAddress, &count,
                          input.bindMemory(to: Bytef.self).baseAddress, uLong(raw.count), 9)
            }
        }
        XCTAssertEqual(result, Z_OK)
        guard result == Z_OK else { throw ScheduleSharingError.invalidFormat }
        data.count = Int(count)
        return data
    }

    private func compressedWire(_ raw: Data, prefix: String = "WTSZ1:") throws -> String {
        compressedWire(fromStream: try zlibData(raw), prefix: prefix)
    }

    private func compressedWire(fromStream stream: Data, prefix: String = "WTSZ1:") -> String {
        prefix + stream.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func testRawWeekCountIsCappedBeforeDeduplication() throws {
        let limit = Array(repeating: "1", count: 53).joined(separator: ",")
        let overLimit = limit + ",1"
        XCTAssertEqual(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "1,3,1", with: limit)).courses.first?.w, [1])
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "1,3,1", with: overLimit)))
        let repeated = makeCourse(id: "fixture", name: "Strict", weeks: Array(repeating: 1, count: 54))
        let schedule = ScheduleSnapshot(termID: "fixture", termStartDate: "2026-09-07", fetchedAt: "fixture", courses: [repeated])
        XCTAssertThrowsError(try ScheduleSharingCodec.export(schedule: schedule))
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "\"v\":1", with: "\"v\":1,\"account\":\"extra\"")))
    }

    @MainActor
    func testReceivedSchedulePersistsAndProjectsByItsOwnTermOnly() async throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let own = makeCourse(id: "private", name: "Private class", weeks: [2])
        model.schedule = .init(termID: "2026-2027-1", termStartDate: "2026-09-14", fetchedAt: "synthetic", courses: [own])
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-21"))
        let payload = try ScheduleSharingCodec.decode(example)
        try model.addReceivedSchedule(payload, name: "Friend A")
        let added = try XCTUnwrap(model.receivedSchedules.first)
        XCTAssertFalse(added.overlayEnabled)
        XCTAssertTrue(model.receivedScheduleCourses(on: day).isEmpty)
        XCTAssertThrowsError(try model.addReceivedSchedule(payload, name: "Different name")) {
            XCTAssertEqual($0 as? ScheduleSharingError, .duplicate)
        }
        try model.setReceivedScheduleOverlay(added.id, enabled: true)
        let overlay = try XCTUnwrap(model.receivedScheduleCourses(on: day).first)
        XCTAssertTrue(overlay.isSharedSchedule)
        XCTAssertEqual(overlay.sharedScheduleName, "Friend A")
        XCTAssertEqual(overlay.eventDate, "2026-09-21")
        let interveningWeek = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-14"))
        XCTAssertTrue(model.receivedScheduleCourses(on: interveningWeek).isEmpty)
        XCTAssertEqual(model.courses(on: day), [own], "The planner, widget, export, and notifications use the private schedule")
        XCTAssertEqual(model.personalBusySlots(on: day), [4, 5])
        XCTAssertEqual(try ScheduleSharingCodec.decode(ScheduleSharingCodec.export(schedule: model.schedule)).courses.map(\.n), ["Private class"])
        let personalSchedule = try XCTUnwrap(model.schedule)
        let reminders = DailyCourseNotificationPlanner.requests(for: personalSchedule, after: day, language: .english)
            + PreClassNotificationPlanner.requests(for: personalSchedule, after: day, language: .english)
        XCTAssertFalse(reminders.isEmpty)
        XCTAssertTrue(reminders.allSatisfy { $0.body.contains(own.name) && !$0.body.contains(payload.courses[0].n) })
        XCTAssertFalse(model.deleteCourse(overlay, on: day, scope: .course))
        let projection = MobileMonthProjectionInput(days: [day], schedule: nil, holidays: [],
            favorites: [], publicByDate: [:], customByDate: [:], assignmentsByDate: [:], visibility: .init(competitionEnabled: false,
                schoolNoticeEnabled: false, conferenceEnabled: false, summerCampEnabled: false, hackathonEnabled: false,
                customEnabled: false), language: .english, today: day, receivedSchedules: model.visibleReceivedScheduleOverlays)
        let month = try await MobileMonthProjectionWorker().build(input: projection)
        XCTAssertEqual(month.first?.courses.first?.sharedScheduleName, "Friend A")
        let year = try await MobileYearProjectionWorker().build(input: projection)
        let yearDay = try XCTUnwrap(year.first?.days.first)
        XCTAssertEqual(yearDay.courseCount, 1)
        XCTAssertTrue(yearDay.accessibilityLabel.contains("Friend · \(payload.courses[0].n)"))

        let reopened = fixture.makeModel()
        XCTAssertEqual(reopened.receivedSchedules, model.receivedSchedules)
        try reopened.deleteReceivedSchedule(added.id)
        XCTAssertTrue(reopened.receivedSchedules.isEmpty)
        try reopened.addReceivedSchedule(payload, name: "Before clearing")
        reopened.clearLocalData()
        XCTAssertTrue(reopened.receivedSchedules.isEmpty)
        XCTAssertTrue(fixture.makeModel().receivedSchedules.isEmpty)
    }

    @MainActor
    func testReceivedScheduleDuplicateComparisonPreservesMultiplicityAndExactText() throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        func row(_ name: String) -> SharedScheduleCourse {
            .init(n: name, t: "Synthetic", r: "Room", d: 1, s: 0, e: 1, w: [1])
        }
        func payload(_ rows: [SharedScheduleCourse]) -> SharedSchedulePayload {
            .init(v: 1, start: "2026-09-07", courses: rows)
        }
        let composed = row("é"), decomposed = row("e\u{0301}")
        XCTAssertNoThrow(try model.addReceivedSchedule(payload([composed]), name: "One row"))
        XCTAssertNoThrow(try model.addReceivedSchedule(payload([composed, composed]), name: "Repeated row"))
        XCTAssertNoThrow(try model.addReceivedSchedule(payload([decomposed]), name: "Different UTF-8"))
        XCTAssertNoThrow(try model.addReceivedSchedule(payload([composed, decomposed]), name: "Both rows"))
        XCTAssertThrowsError(try model.addReceivedSchedule(payload([decomposed, composed]), name: "Reordered rows")) {
            XCTAssertEqual($0 as? ScheduleSharingError, .duplicate)
        }
        XCTAssertEqual(model.receivedSchedules.count, 4)
        let reopened = fixture.makeModel()
        XCTAssertEqual(reopened.receivedSchedules.map { $0.payload.courses.count }, [1, 2, 1, 2])
        XCTAssertEqual(reopened.receivedSchedules.flatMap { $0.payload.courses.map { Data($0.n.utf8) } },
                       [composed, composed, composed, decomposed, composed, decomposed].map { Data($0.n.utf8) })
    }

    func testCalendarCourseSummarySeparatesFriendCountAndKeepsManualEnglishAndLocalizedCopy() {
        let personal = makeCourse(id: "own", name: "Personal", weeks: [1])
        let friend = makeCourse(id: "friend", name: "Friend", weeks: [1], kind: "shared-course")
        XCTAssertEqual(ScheduleSharingCopy.courseSummary([friend], language: .english, emptyKey: "无课", compact: false),
                       "No personal classes · Friend classes: 1")
        XCTAssertEqual(ScheduleSharingCopy.courseSummary([personal, friend], language: .english, emptyKey: "无课", compact: true),
                       "1 course · F1")
        XCTAssertEqual(ScheduleSharingCopy.courseSummary([personal, friend], language: .simplifiedChinese, emptyKey: "无课", compact: true),
                       "1 门课 · 友1")
        XCTAssertEqual(ScheduleSharingCopy.courseSummary([personal], language: .simplifiedChinese, emptyKey: "无课", compact: true),
                       "1 门课")
        XCTAssertEqual(ScheduleSharingCopy.text(.english, "好友", "Friend"), "Friend")
        XCTAssertEqual(ScheduleSharingCopy.text(.spanish, "课表分享", "Schedule sharing"), AppLocalization.string("课表分享", language: .spanish))
        XCTAssertEqual(ScheduleSharingCopy.sourceLabel("Example", language: .english), "Shared schedule: Example")
    }

    @MainActor
    func testCalendarSelectionSharesExactOccurrencesAndRedactsMixedEventList() throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let personal = makeCourse(id: "private-course-id", name: "Personal fixture", weeks: [1, 2])
        let other = makeCourse(id: "other", name: "Other fixture", weeks: [1, 2])
        let exam = ExamArrangement(id: "private-exam-id", name: "Synthetic exam", date: "2026-09-14",
                                   startTime: "16:00", endTime: "17:00", room: "Exam room", seat: "PRIVATE-SEAT", timeText: "2026-09-14 16:00-17:00")
        model.schedule = .init(termID: "fixture", termStartDate: "2026-09-07", fetchedAt: "synthetic", courses: [personal, other],
            examSchedule: .init(termID: "fixture", accountKey: "private-account", fetchedAt: "synthetic", status: "fresh", message: "", items: [exam]))
        let first = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-07"))
        let second = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-14"))
        let outside = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-21"))
        XCTAssertFalse(model.beginCalendarShareSelection(personal, on: outside))
        let occurrence = try XCTUnwrap(model.calendarShareOccurrence(personal, on: first))
        model.beginCalendarShareSelectionFromLongPress(occurrence)
        XCTAssertTrue(model.toggleCalendarShareOccurrence(personal, on: first), "The accompanying Button tap must be consumed")
        XCTAssertEqual(model.calendarShareSelection.occurrences.count, 1)
        XCTAssertTrue(model.toggleCalendarShareOccurrence(personal, on: first), "The next intentional tap deselects")
        XCTAssertTrue(model.calendarShareSelection.occurrences.isEmpty)
        model.cancelCalendarShareSelection()
        XCTAssertTrue(model.beginCalendarShareSelection(personal, on: first))
        XCTAssertTrue(model.beginCalendarShareSelection(personal, on: first))
        XCTAssertEqual(model.calendarShareSelection.occurrences.count, 1)
        XCTAssertTrue(model.toggleCalendarShareOccurrence(personal, on: second))
        let pure = try ScheduleSharingCodec.decode(model.calendarShareText())
        XCTAssertEqual(pure.courses.map(\.n), [personal.name, personal.name])
        XCTAssertEqual(pure.courses.map(\.w), [[1], [2]])
        let friend = makeCourse(id: "friend", name: "Friend fixture", weeks: [1], kind: "shared-course")
        XCTAssertFalse(model.beginCalendarShareSelection(friend, on: first))
        let examCourse = try XCTUnwrap(model.courses(on: second).first(where: \.isExam))
        XCTAssertTrue(model.toggleCalendarShareOccurrence(examCourse, on: second))
        let assignment = AssignmentDeadlineItem(id: "private-task-id", title: "Synthetic task https://example.invalid/private",
            courseName: "Course", deadline: "2026-09-14T18:00:00+08:00", status: "PRIVATE-SUBMISSION-STATUS", courseID: "private-course-id")
        XCTAssertTrue(model.toggleCalendarShareOccurrence(try XCTUnwrap(model.calendarShareOccurrence(assignment))))
        let custom = PublicDeadlineItem(id: "private-event-id", name: "Synthetic reminder", kind: .custom, source: .custom,
            deadline: "2026-09-14T19:00:00+08:00", organizer: nil, officialURL: URL(string: "https://example.invalid/private"))
        XCTAssertTrue(model.toggleCalendarShareOccurrence(try XCTUnwrap(model.calendarShareOccurrence(custom))))
        let laterCustom = PublicDeadlineItem(id: custom.id, name: "Synthetic later tel:123456", kind: .custom, source: .custom,
            deadline: "2026-09-14T20:00:00+08:00", organizer: nil, officialURL: nil)
        XCTAssertTrue(model.toggleCalendarShareOccurrence(try XCTUnwrap(model.calendarShareOccurrence(laterCustom))))
        XCTAssertEqual(model.calendarShareSelection.occurrences.filter { $0.id.kind == .custom }.count, 2)
        let mixed = try model.calendarShareText()
        XCTAssertFalse(mixed.hasPrefix("WTS"))
        for expected in ["2026-09-07", "2026-09-14", "Personal fixture", "Synthetic exam", "16:00–17:00", "Synthetic task", "Synthetic reminder", "19:00", "20:00", "Synthetic later"] {
            XCTAssertTrue(mixed.contains(expected), mixed)
        }
        for privateValue in ["PRIVATE-", "private-", "https://", "tel:", "123456", "Other fixture", "Friend fixture", "Exam room", "Teacher", "Room"] {
            XCTAssertFalse(mixed.contains(privateValue), mixed)
        }
        model.schedule = nil
        XCTAssertFalse(model.calendarShareSelection.isActive)
        XCTAssertThrowsError(try model.calendarShareText())
    }

    @MainActor
    func testCalendarMixedSelectionOrdersPreviewAndTextChronologicallyWithStableTies() throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let course = makeCourse(id: "synthetic-course", name: "Synthetic course", weeks: [1, 2])
        model.schedule = .init(termID: "synthetic", termStartDate: "2026-09-07", fetchedAt: "synthetic", courses: [course])
        let first = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-07"))
        let second = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-14"))
        XCTAssertTrue(model.beginCalendarShareSelection(course, on: second))
        XCTAssertTrue(model.toggleCalendarShareOccurrence(course, on: first))
        XCTAssertEqual(try ScheduleSharingCodec.decode(model.calendarShareText()).courses.map(\.w), [[2], [1]])

        func add(_ id: String, _ name: String, _ deadline: String) throws {
            let item = PublicDeadlineItem(id: id, name: name, kind: .custom, source: .custom, deadline: deadline,
                                          organizer: nil, officialURL: nil)
            XCTAssertTrue(model.toggleCalendarShareOccurrence(try XCTUnwrap(model.calendarShareOccurrence(item))))
        }
        try add("tie-1", "First tie", "2026-09-14T20:00:00+08:00")
        try add("undated", "No time", "2026-09-07")
        try add("tie-2", "Second tie", "2026-09-14T20:00:00+08:00")
        try add("early", "Early event", "2026-09-07T08:00:00+08:00")
        let ordered = model.calendarShareSelection.orderedForSharing
        XCTAssertEqual(ordered.map { "\($0.id.date) \($0.title)" }, [
            "2026-09-07 No time", "2026-09-07 Early event", "2026-09-07 Synthetic course",
            "2026-09-14 Synthetic course", "2026-09-14 First tie", "2026-09-14 Second tie"
        ])
        XCTAssertEqual(try model.calendarShareText(), ordered.map { $0.textLine(language: model.appLanguage) }.joined(separator: "\n"))
    }

    #if os(macOS)
    @MainActor
    func testNativeSelectedOccurrencePreviewSeparatesCourseQRFromMixedText() async throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let personal = makeCourse(id: "private-fixture", name: "Personal fixture", weeks: [1, 2])
        model.schedule = .init(termID: "synthetic", termStartDate: "2026-09-07", fetchedAt: "synthetic", courses: [personal])
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-07"))
        XCTAssertTrue(model.beginCalendarShareSelection(personal, on: day))
        let host = NSHostingView(rootView: ScheduleSharingView(sharesSelectedOccurrences: true)
            .environmentObject(model).environment(\.locale, AppLanguage.english.locale))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 680),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.orderFront(nil)
        let pure = try await capturedText(in: host, name: "apple-selected-course-preview")
        for label in ["Selected events", "1 selected", "Create QR", "Personal fixture", "2026-09-07"] {
            XCTAssertTrue(pure.localizedCaseInsensitiveContains(label), pure)
        }
        XCTAssertFalse(pure.contains("Entire term"), pure)

        let assignment = AssignmentDeadlineItem(id: "private-task", title: "Synthetic task", courseName: nil,
            deadline: "2026-09-07T20:00:00+08:00", status: "private-status")
        XCTAssertTrue(model.toggleCalendarShareOccurrence(try XCTUnwrap(model.calendarShareOccurrence(assignment))))
        let mixed = try await capturedText(in: host, name: "apple-selected-mixed-preview")
        for label in ["2 selected", "Share text", "Copy text", "Synthetic task", "20:00"] {
            XCTAssertTrue(mixed.localizedCaseInsensitiveContains(label), mixed)
        }
        XCTAssertFalse(mixed.contains("Create QR"), mixed)
        XCTAssertFalse(mixed.contains("private-status"), mixed)
    }

    @MainActor
    func testNativeSharingSheetDisplaysScopeAndAnIndependentlySavedSchedule() async throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        model.schedule = .init(termID: "2026-2027-1", termStartDate: "2026-09-07", fetchedAt: "synthetic",
                              courses: [makeCourse(id: "private", name: "Private class", weeks: [1, 3])])
        try model.addReceivedSchedule(ScheduleSharingCodec.decode(example), name: "Forest timetable")
        let host = NSHostingView(rootView: ScheduleSharingView()
            .environmentObject(model).environment(\.locale, AppLanguage.english.locale))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 730),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.orderFront(nil)
        let first = try await capturedText(in: host, name: "apple-share-scope")
        for label in ["Schedule sharing", "Entire term", "Select courses", "Share text", "Copy text", "Create QR", "Private class"] {
            XCTAssertTrue(first.localizedCaseInsensitiveContains(label), "Missing \(label): \(first)")
        }
        try HostedMacInteraction.clickLabel("Select courses", in: host, window: window)
        let selection = try await capturedText(in: host, name: "apple-select-courses")
        // Vision sometimes reads a standalone zero as a capital O. Verify both
        // the count and the empty-selection action before selecting the course.
        XCTAssertNotNil(selection.range(of: #"\b[0O] of 1 selected\b"#, options: .regularExpression), selection)
        XCTAssertTrue(selection.contains("Select courses to share"), selection)
        XCTAssertFalse(selection.contains("Copy text"), selection)
        try HostedMacInteraction.clickLabel("Select all", in: host, window: window)
        let selected = try await capturedText(in: host, name: "apple-selected-courses")
        XCTAssertTrue(selected.localizedCaseInsensitiveContains("1 of 1 selected"), selected)

        try HostedMacInteraction.clickLabel("Friends", in: host, window: window)
        let friends = try await capturedText(in: host, name: "apple-friend-schedules")
        for label in ["Forest timetable", "Show on personal calendar", "Delete schedule"] {
            XCTAssertTrue(friends.localizedCaseInsensitiveContains(label), "Missing \(label): \(friends)")
        }
        try HostedMacInteraction.clickLabel("Delete schedule", in: host, window: window)
        let confirmation = try await capturedText(in: host, name: "apple-delete-confirmation")
        XCTAssertTrue(confirmation.localizedCaseInsensitiveContains("Delete this shared schedule?"), confirmation)
        try HostedMacInteraction.clickLabel("Cancel", in: host, window: window)

        try HostedMacInteraction.clickLabel("Import", in: host, window: window)
        let received = try await capturedText(in: host, name: "apple-import-form")
        for label in ["Import a schedule", "Paste text", "QR image"] {
            XCTAssertTrue(received.localizedCaseInsensitiveContains(label), "Missing \(label): \(received)")
        }

        let editor = try XCTUnwrap(control(NSTextView.self, in: host) { $0.isEditable })
        editor.insertText(example, replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = try await capturedText(in: host, name: "apple-import-text-entry")
        try HostedMacInteraction.clickLabel("Preview text", in: host, window: window)
        let preview = try await capturedText(in: host, name: "apple-import-preview")
        XCTAssertTrue(preview.localizedCaseInsensitiveContains("Import preview"), preview)
        XCTAssertTrue(preview.localizedCaseInsensitiveContains("Save shared schedule"), preview)
        XCTAssertEqual(model.receivedSchedules.map(\.name), ["Forest timetable"], "Preview must not save anything")

        try HostedMacInteraction.clickLabel("Cancel", in: host, window: window)
        _ = try await capturedText(in: host, name: "apple-compact-import-form")
        let compactEditor = try XCTUnwrap(control(NSTextView.self, in: host) { $0.isEditable })
        compactEditor.insertText(try shareFixture("schedule-share-z2-multi"), replacementRange: NSRange(location: 0, length: compactEditor.string.utf16.count))
        _ = try await capturedText(in: host, name: "apple-compact-import-entry")
        try HostedMacInteraction.clickLabel("Preview text", in: host, window: window)
        let compactPreview = try await capturedText(in: host, name: "apple-compact-import-preview")
        XCTAssertTrue(compactPreview.localizedCaseInsensitiveContains("Import preview"), compactPreview)
        XCTAssertTrue(compactPreview.localizedCaseInsensitiveContains("14 courses"), compactPreview)
        XCTAssertEqual(model.receivedSchedules.map(\.name), ["Forest timetable"])
    }

    @MainActor
    private func control<Control: NSView>(_ kind: Control.Type, in view: NSView, matching: @escaping (Control) -> Bool) -> Control? {
        if let control = view as? Control, matching(control) { return control }
        return view.subviews.lazy.compactMap { self.control(kind, in: $0, matching: matching) }.first
    }

    @MainActor
    private func capturedText(in view: NSView, name: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(160))
        let (bitmap, lines) = try HostedMacInteraction.recognize(view)
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    #endif

    private func makeCourse(id: String, name: String, weeks: [Int], kind: String? = nil) -> Course {
        Course(id: id, name: name, teacher: "Teacher", room: "Room", weekText: "", weekNumbers: weeks, examWeekNumbers: [],
               weekday: 1, startSlot: 4, endSlot: 5, sectionText: "", timeRange: "11:30–13:45", eventKind: kind)
    }
}

@MainActor
private struct SharingModelFixture {
    let suite = "ScheduleSharingTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let directory: URL

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("en", forKey: AppLocalization.defaultsKey)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    }

    func makeModel() -> AppModel {
        AppModel(credentialStore: EmptySharingCredentials(),
                 scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
                 courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("course-deletions.json")),
                 classroomStore: FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json")),
                 holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
                 holidayClient: OfflineSharingHolidays(), dailyCourseNotificationScheduler: NoopNotificationScheduler(),
                 defaults: defaults, themeWidgetDefaults: nil, reloadWidgetTheme: {})
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct EmptySharingCredentials: CredentialStoring {
    func load() throws -> Credentials? { nil }
    func save(_: Credentials) throws {}
    func clear() throws {}
}

private struct OfflineSharingHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}
