import SwiftUI
import WidgetKit
import Vision
import XCTest
#if os(macOS)
import AppKit
@testable import WhereToStudyMac
#else
import UIKit
@testable import WhereToStudyiOS
#endif

@MainActor
final class TodayCourseWidgetRenderingTests: XCTestCase {
    func testMissingArchiveShowsOnlyTheFetchPromptAtEverySize() throws {
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-02"))
        let cached = TodayCourseWidgetData.Archive(termStartDate: "2026-04-01", fetchedAt: "", courses: [])
        for (family, size) in phaseWidgetSizes {
            for archive in [nil, cached] {
                let week = TodayCourseWidgetData.weekNumber(on: day, archive: archive)
                XCTAssertNil(week)
                for language in [TodayCourseWidgetData.Language.english, .simplifiedChinese] {
                    let card = TodayCourseWidgetCard(
                        date: day, courses: TodayCourseWidgetData.courses(on: day, archive: archive),
                        preferences: .default, weekNumber: week, family: family, usesWidgetContainer: true,
                        hasSchedule: archive != nil, language: language
                    )
                    .environment(\.colorScheme, .light)
                    .padding(16)
                    .frame(width: size.width, height: size.height)
                    .background(Color.white)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 3
                    let bitmap = try XCTUnwrap(renderer.cgImage)
                    let name = archive == nil ? "no-archive" : "cached-empty"
                    if language == .english {
                        let text = try recognizedText(in: bitmap).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        let fetchPrompt = "Open the app to fetch your schedule"
                        if archive == nil {
                            XCTAssertEqual(text.components(separatedBy: fetchPrompt).count, 2, "\(family): \(text)")
                            XCTAssertFalse(text.contains("No classes today"), text)
                            XCTAssertFalse(text.contains("Your day is free"), text)
                        } else {
                            XCTAssertTrue(text.contains("No classes today"), "\(family): \(text)")
                            XCTAssertFalse(text.contains(fetchPrompt), text)
                        }
                    }
                    try attach(bitmap, name: "widget-\(name)-\(family)-\(language.rawValue)")
                }
            }
        }
    }

    func testShortWidgetShowsCompactCopyWithoutAnArchive() throws {
        let card = TodayCourseWidgetCard(
            date: .now, courses: [], preferences: .default, weekNumber: nil, family: .systemSmall,
            usesWidgetContainer: true, hasSchedule: false, language: .english
        )
        .environment(\.colorScheme, .light)
        .padding(16)
        .frame(width: 158, height: 65)
        .background(Color.white)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        let bitmap = try XCTUnwrap(renderer.cgImage)
        let text = try recognizedText(in: bitmap).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(text.contains("Personal schedule has not been fetched"), text)
        XCTAssertFalse(text.contains("No classes today"), text)
        XCTAssertFalse(text.contains("Your day is free"), text)
        XCTAssertFalse(text.contains("Open the app"), text)
        try attach(bitmap, name: "widget-no-archive-compact-en")
    }

    func testWidgetContainerShowsLessonsAndBreaksAtEverySize() throws {
        let courses: [TodayCourseWidgetData.Course] = [
            .init(id: "early", name: "Early Lecture", room: "", timeRange: "07:00-07:40",
                  weekday: 1, weekNumbers: [1], startSlot: -1),
            .init(id: "calculus", name: "Calculus", room: "101", timeRange: "08:00-09:35",
                  weekday: 1, weekNumbers: [1], startSlot: 0, endSlot: 1)
        ]
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-02"))
        for (phase, minute, status, clock) in [
            ("first-period", 44, "ends", "08:45"),
            ("break", 46, "resumes", "08:50"),
            ("second-period", 50, "ends", "09:35")
        ] {
            let date = try XCTUnwrap(Calendar.shanghai.date(bySettingHour: 8, minute: minute, second: 0, of: day))
            for (family, size) in phaseWidgetSizes {
                for language in [TodayCourseWidgetData.Language.english, .simplifiedChinese] {
                    let card = TodayCourseWidgetCard(
                        date: date, courses: courses, preferences: .init(showsLocation: true, courseLimit: 1),
                        weekNumber: 1, family: family, usesWidgetContainer: true, language: language
                    )
                    .environment(\.colorScheme, .light)
                    .environment(\.widgetRenderingMode, .fullColor)
                    .padding(16)
                    .frame(width: size.width, height: size.height)
                    .background(Color.white)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 3
                    let bitmap = try XCTUnwrap(renderer.cgImage)
                    if language == .english {
                        let text = try recognizedText(in: bitmap)
                        let courseTitle = family == .systemSmall ? try recognizedSmallWidgetTitle(in: bitmap) : text
                        XCTAssertTrue(text.contains("Calculus") || courseTitle.contains("Calculus"), "\(family) \(phase): \(text) / \(courseTitle)")
                        XCTAssertFalse(text.contains("Early Lecture"), "\(family) \(phase): \(text)")
                        XCTAssertTrue(text.contains("08:00") && text.contains("09:35"), "\(family) \(phase): \(text)")
                        XCTAssertTrue(text.contains(status) && text.contains(clock), "\(family) \(phase): \(text)")
                        if family == .systemSmall {
                            XCTAssertFalse(text.contains("Room:"), "\(family) \(phase): \(text)")
                        }
                        if family != .systemSmall && phase == "break" {
                            XCTAssertTrue(text.contains("08:45"), "\(family) \(phase): \(text)")
                        }
                    }
                    try attach(bitmap, name: "widget-bells-\(family)-\(phase)-\(language.rawValue)")
                }
            }
        }
    }

    func testLargeWidgetPreviewKeepsTheNormalCourseCount() throws {
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-02"))
        let date = TodayCourseWidgetData.previewDate(on: day)
        let today = TodayCourseWidgetData.previewTodayCourses()
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: today, at: date), "课间 · 08:50 继续")
        for usesWidgetContainer in [true, false] {
            let card = TodayCourseWidgetCard(
                date: date, courses: today, tomorrowCourses: TodayCourseWidgetData.previewTomorrowCourses(),
                preferences: .default, weekNumber: 8, family: .systemLarge,
                usesWidgetContainer: usesWidgetContainer
            )
            .environment(\.colorScheme, .light)
            .padding(usesWidgetContainer ? 16 : 0)
            .frame(width: 360, height: 360)
            .background(Color.white)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3
            let bitmap = try XCTUnwrap(renderer.cgImage)
            try attach(bitmap, name: usesWidgetContainer ? "widget-large-normal-count" : "widget-large-settings-preview")
        }
    }

    private func recognizedSmallWidgetTitle(in bitmap: CGImage) throws -> String {
        // OCR sometimes discards the colored title in the full small widget but reads the same line by itself.
        let titleRegion = CGRect(x: Double(bitmap.width) * 0.11, y: Double(bitmap.height) * 0.38,
                                 width: Double(bitmap.width) * 0.78, height: Double(bitmap.height) * 0.17)
        return try recognizedText(in: XCTUnwrap(bitmap.cropping(to: titleRegion)))
    }

    private var phaseWidgetSizes: [(WidgetFamily, CGSize)] {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            return [(.systemSmall, CGSize(width: 170, height: 170)),
                    (.systemMedium, CGSize(width: 364, height: 170)),
                    (.systemLarge, CGSize(width: 364, height: 364))]
        }
        #endif
        return [(.systemSmall, CGSize(width: 158, height: 158)),
                (.systemMedium, CGSize(width: 360, height: 170)),
                (.systemLarge, CGSize(width: 360, height: 360))]
    }

    func testActualHeightHidesTomorrowBeforeDroppingToday() throws {
        let date = try XCTUnwrap(Calendar.shanghai.date(from:
            DateComponents(year: 2026, month: 3, day: 2, hour: 10)))
        for height in [125.0, 190.0] {
            let card = TodayCourseWidgetCard(
                date: date, courses: [TodayCourseWidgetData.Course(
                    id: "today-algebra", name: "Algebra Today", room: "", timeRange: "08:00-09:35",
                    weekday: 1, weekNumbers: [1], startSlot: 0
                )],
                tomorrowCourses: TodayCourseWidgetData.previewTomorrowCourses(),
                preferences: .default, weekNumber: 1, family: .systemMedium,
                usesWidgetContainer: false, language: .english
            ).environment(\.colorScheme, .light).frame(width: 360, height: height)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            let text = try recognizedText(in: XCTUnwrap(renderer.cgImage))
            XCTAssertTrue(text.contains("Algebra Today"), text)
            XCTAssertEqual(text.contains("Tomorrow"), height == 190, text)
        }
    }

    func testTomorrowRowsNeverReceiveCurrentOrNextBadges() throws {
        let date = try XCTUnwrap(Calendar.shanghai.date(from:
            DateComponents(year: 2026, month: 3, day: 2, hour: 10)))
        let tomorrow: [TodayCourseWidgetData.Course] = [
            .init(id: "algebra", name: "Algebra Tomorrow", room: "", timeRange: "08:00-09:35",
                  weekday: 2, weekNumbers: [1], startSlot: 0, endSlot: 1),
            .init(id: "biology", name: "Biology Tomorrow", room: "", timeRange: "09:50-10:35",
                  weekday: 2, weekNumbers: [1], startSlot: 2, endSlot: 2)
        ]
        let card = TodayCourseWidgetCard(
            date: date, courses: [], tomorrowCourses: tomorrow,
            preferences: .default, weekNumber: 1, family: .systemLarge,
            usesWidgetContainer: false, language: .english
        ).environment(\.colorScheme, .light).frame(width: 360, height: 360)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        let text = try recognizedText(in: XCTUnwrap(renderer.cgImage))
        XCTAssertTrue(text.contains("Tomorrow") && text.contains("Biology"), text)
        XCTAssertTrue(text.contains("09:50"), text)
        XCTAssertFalse(text.contains("Now"), text)
        XCTAssertFalse(text.contains("Next"), text)
    }

    func testPrivacyRedactionHidesCourseDetails() throws {
        let date = try XCTUnwrap(Calendar.shanghai.date(from:
            DateComponents(year: 2026, month: 3, day: 2, hour: 10)))
        for privateContent in [false, true] {
            let card = TodayCourseWidgetCard(
                date: date, courses: [TodayCourseWidgetData.Course(
                    id: "private", name: "Secret Biology", teacher: "Dr Private",
                    room: "Room 999", timeRange: "08:00-09:35", weekday: 1,
                    weekNumbers: [1], startSlot: 0
                )], preferences: .default, weekNumber: 1, family: .systemLarge,
                usesWidgetContainer: true, language: .english
            )
            .environment(\.colorScheme, .light)
            .redacted(reason: privateContent ? .privacy : [])
            .frame(width: 360, height: 360)
            .background(Color.white)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            let text = try recognizedText(in: XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(text.contains("Secret Biology"), !privateContent, text)
            if privateContent {
                XCTAssertFalse(text.contains("Private"), text)
                XCTAssertFalse(text.contains("999"), text)
                XCTAssertFalse(text.contains("08:00"), text)
            }
        }
    }

    func testSystemContainerBranchKeepsTodayReadableAcrossAppearancesAndTextSizes() throws {
        let date = try XCTUnwrap(Calendar.shanghai.date(from:
            DateComponents(year: 2026, month: 3, day: 2, hour: 10)))
        for (family, size) in [
            (WidgetFamily.systemSmall, CGSize(width: 158, height: 158)),
            (.systemMedium, CGSize(width: 360, height: 170)),
            (.systemLarge, CGSize(width: 360, height: 360))
        ] {
            for dark in [false, true] {
                for mode in [WidgetRenderingMode.fullColor, .accented, .vibrant] {
                    for textSize in [DynamicTypeSize.large, .accessibility5] {
                        let card = TodayCourseWidgetCard(
                            date: date, courses: [TodayCourseWidgetData.Course(
                                id: "lab", name: "Lab", room: "101", timeRange: "08:00-09:35",
                                weekday: 1, weekNumbers: [1], startSlot: 0
                            )], tomorrowCourses: TodayCourseWidgetData.previewTomorrowCourses(),
                            preferences: .default, weekNumber: 1, family: family,
                            usesWidgetContainer: true, language: .english
                        )
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .environment(\.widgetRenderingMode, mode)
                        .environment(\.dynamicTypeSize, textSize)
                        // Exercise containerBackground with a host-sized inset.
                        // The real system's compositing still needs host QA.
                        .padding(16)
                        .frame(width: size.width, height: size.height)
                        .background(dark ? Color.black : Color.white)
                        let renderer = ImageRenderer(content: card)
                        renderer.scale = 2
                        let bitmap = try XCTUnwrap(renderer.cgImage)
                        let text = try recognizedText(in: bitmap)
                        XCTAssertTrue(text.contains("Lab"), "\(family), \(dark), \(mode), \(textSize): \(text)")
                        XCTAssertTrue(text.contains("08:00"), "\(family), \(dark), \(mode), \(textSize): \(text)")
                        XCTAssertTrue(text.contains("09:35"), "\(family), \(dark), \(mode), \(textSize): \(text)")
                        if mode == .accented {
                            try attach(bitmap, name: "widget-container-\(family)-\(dark)-\(textSize)")
                        }
                    }
                }
            }
        }
    }

    private func attach(_ bitmap: CGImage, name: String) throws {
        #if os(macOS)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap)
            .representation(using: .png, properties: [:]))
        #else
        let png = try XCTUnwrap(UIImage(cgImage: bitmap).pngData())
        #endif
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func recognizedText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    func testBothDaysRenderAtActualFamilySizesInBothLanguages() throws {
        let date = try XCTUnwrap(Calendar.shanghai.date(from:
            DateComponents(year: 2026, month: 3, day: 2, hour: 10)))
        for (family, size) in [
            (WidgetFamily.systemSmall, CGSize(width: 158, height: 158)),
            (.systemMedium, CGSize(width: 360, height: 170)),
            (.systemLarge, CGSize(width: 360, height: 360))
        ] {
            for language in [TodayCourseWidgetData.Language.simplifiedChinese, .english] {
                for count in [0, 1, 2, 6] {
                    let card = TodayCourseWidgetCard(
                        date: date,
                        courses: Array(TodayCourseWidgetData.previewCourses().prefix(count)),
                        tomorrowCourses: TodayCourseWidgetData.previewTomorrowCourses(),
                        preferences: .init(showsLocation: true, showsTeacher: true, courseLimit: 6),
                        weekNumber: 1, family: family, usesWidgetContainer: false,
                        language: language
                    )
                    .environment(\.colorScheme, .light)
                    .frame(width: size.width, height: size.height)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    let bitmap = try XCTUnwrap(renderer.cgImage)
                    XCTAssertEqual(bitmap.width, Int(size.width * 2))
                    XCTAssertEqual(bitmap.height, Int(size.height * 2))
                    #if os(macOS)
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap)
                        .representation(using: .png, properties: [:]))
                    #else
                    let png = try XCTUnwrap(UIImage(cgImage: bitmap).pngData())
                    #endif
                    XCTAssertGreaterThan(png.count, 2_000)
                    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                    attachment.name = "widget-\(family)-\(language.rawValue)-today-\(count)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}
