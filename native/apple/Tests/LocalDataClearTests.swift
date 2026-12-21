import XCTest
#if os(macOS)
import Security
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class LocalDataClearTests: XCTestCase {
    @MainActor
    func testCalendarRefreshUsesSavedAccountAndDoesNotAdoptAnUnownedOrForeignSchedule() async throws {
        struct Client: ScheduleFetching {
            func fetch(credentials: Credentials, fallbackTermID: String, fallbackTermStartDate: String) async throws -> ScheduleSnapshot {
                let course = Course(id: "fixture", name: credentials.account, teacher: "", room: "", weekText: "1-3",
                    weekNumbers: [1, 2, 3], examWeekNumbers: [], weekday: 1, startSlot: 0, endSlot: 1,
                    sectionText: "", timeRange: "08:00-09:35")
                return .init(termID: fallbackTermID, termStartDate: fallbackTermStartDate,
                             fetchedAt: "2026-09-01T01:00:00Z", courses: [course])
            }
        }
        let suite = "OwnedSchedule.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        defaults.set("2026-2027-1", forKey: "termID")
        defaults.set("2026-09-07", forKey: "termStartDate")
        let credentials = InMemoryCredentialStore(credentials: .init(account: "fixture-A", password: "test-only"))
        let cache = FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json"))
        try cache.save(Self.schedule)
        func makeModel() -> AppModel {
            AppModel(credentialStore: credentials, scheduleStore: cache, scheduleClient: Client(),
                classroomStore: InMemoryClassroomStore(cache: nil),
                holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: Calendar.shanghai.component(.year, from: .now))),
                dailyCourseNotificationScheduler: NoopNotificationScheduler(), now: { Self.scheduleNow }, defaults: defaults)
        }
        let model = makeModel()
        XCTAssertNil(model.schedule)
        model.account = "fixture-B"
        model.password = "another-test-only-password"
        model.refreshSchedule()
        for _ in 0..<100 where model.isRefreshingSchedule { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.schedule?.courses.first?.name, "fixture-A")
        XCTAssertEqual(try credentials.load()?.account, "fixture-A")
        XCTAssertEqual(try cache.load()?.accountKey, CourseDeletionLogic.accountKey("fixture-A"))
        XCTAssertEqual(makeModel().schedule?.courses.first?.name, "fixture-A")
        try credentials.save(.init(account: "fixture-B", password: "another-test-only-password"))
        XCTAssertNil(makeModel().schedule)
    }

    #if os(macOS)
    @MainActor
    func testSilentCredentialRefusalPausesAcademicDataUntilReauthorization() async throws {
        let suite = "AcademicCredentialReauthorization.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = UUID().uuidString
        var cachedSchedule = Self.schedule
        cachedSchedule.examSchedule = ExamSchedule(termID: cachedSchedule.termID,
            accountKey: CourseDeletionLogic.accountKey(account), fetchedAt: cachedSchedule.fetchedAt,
            status: "fresh", message: "", items: [])
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        defaults.set(cachedSchedule.termID, forKey: "termID")
        defaults.set(cachedSchedule.termStartDate, forKey: "termStartDate")
        defaults.set(true, forKey: AppModel.qmplusEnabledKey)
        let item = InteractionRequiredAcademicCredentialItem(credentials: Credentials(
            account: account, password: UUID().uuidString, teachingCloudPassword: UUID().uuidString
        ))
        let scheduleStore = RecordingScheduleStore(schedule: cachedSchedule)
        let deletionStore = RecoverableCourseDeletionStore(records: [])
        deletionStore.setReadable(true)
        let scheduleClient = RecordingScheduleClient(snapshot: cachedSchedule)
        let year = Calendar.shanghai.component(.year, from: .now)
        let model = AppModel(
            credentialStore: MacAcademicCredentialStore(
                item: item, cache: CourseBusinessCacheStorage(directory: nil, enabled: false)
            ),
            scheduleStore: scheduleStore,
            courseDeletionStore: deletionStore,
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: year)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { Self.scheduleNow },
            defaults: defaults,
            deferLocalDataLoading: true
        )
        await model.awaitInitialLocalData()

        XCTAssertTrue(model.credentialAccessPaused)
        XCTAssertFalse(model.isReauthorizingCredentials)
        XCTAssertEqual(item.silentLoadCount, 1)
        XCTAssertEqual(item.interactiveLoadCount, 0)
        XCTAssertTrue(model.account.isEmpty)
        XCTAssertFalse(model.hasSavedPassword)
        XCTAssertFalse(model.hasSavedTeachingCloudPassword)
        XCTAssertTrue(model.password.isEmpty)
        XCTAssertTrue(model.teachingCloudPassword.isEmpty)
        XCTAssertNil(model.schedule)
        XCTAssertEqual(try scheduleStore.load()?.fetchedAt, cachedSchedule.fetchedAt)
        model.refreshSchedule()
        XCTAssertEqual(scheduleClient.callCount, 0)
        XCTAssertEqual(item.interactiveLoadCount, 0)

        await model.qmplus.prepareCachedSnapshot()
        let request = try XCTUnwrap(model.qmplus.beginSynchronization())
        model.qmplus.receive(Data("""
            {"schema_version":1,"source":"qmplus","fetched_at":"2026-10-03T12:00:00Z",
             "ok":true,"partial":false,"courses":[],"activities":[],"warnings":[]}
            """.utf8), request: request)
        let qmplusSnapshot = try XCTUnwrap(model.qmplus.snapshot)
        XCTAssertFalse(model.qmplus.isSyncing)

        let credentialRevision = model.assignmentCredentialRevision
        await model.reauthorizeCredentials()

        XCTAssertFalse(model.credentialAccessPaused)
        XCTAssertFalse(model.isReauthorizingCredentials)
        XCTAssertEqual(item.interactiveLoadCount, 1)
        XCTAssertEqual(model.account, account)
        XCTAssertTrue(model.hasSavedPassword)
        XCTAssertTrue(model.hasSavedTeachingCloudPassword)
        XCTAssertTrue(model.canPreserveSavedTeachingCloudPassword)
        XCTAssertTrue(model.password.isEmpty)
        XCTAssertTrue(model.teachingCloudPassword.isEmpty)
        XCTAssertEqual(model.schedule?.fetchedAt, cachedSchedule.fetchedAt)
        XCTAssertEqual(model.qmplus.snapshot, qmplusSnapshot)
        XCTAssertGreaterThan(model.assignmentCredentialRevision, credentialRevision)
        XCTAssertEqual(scheduleClient.callCount, 0)
    }

    @MainActor
    func testReauthorizationNeverAdoptsAnotherAccountsSchedule() async throws {
        let suite = "AcademicCredentialMismatch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        var snapshot = Self.schedule
        snapshot.examSchedule = ExamSchedule(termID: snapshot.termID,
            accountKey: CourseDeletionLogic.accountKey(UUID().uuidString), fetchedAt: snapshot.fetchedAt,
            status: "fresh", message: "", items: [])
        let credentials = Credentials(account: UUID().uuidString, password: UUID().uuidString)
        let model = AppModel(credentialStore: MacAcademicCredentialStore(
            item: InteractionRequiredAcademicCredentialItem(credentials: credentials),
            cache: CourseBusinessCacheStorage(directory: nil, enabled: false)),
            scheduleStore: InMemoryScheduleStore(schedule: snapshot),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: Calendar.shanghai.component(.year, from: .now))),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(), defaults: defaults)
        await model.reauthorizeCredentials()
        XCTAssertTrue(model.hasSavedPassword)
        XCTAssertEqual(model.account, credentials.account)
        XCTAssertNil(model.schedule)
    }

    @MainActor
    func testInitialDemoSkipsAcademicCredentialReads() throws {
        let suite = "DemoAcademicCredentials.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let item = InteractionRequiredAcademicCredentialItem(credentials: Credentials(
            account: UUID().uuidString, password: UUID().uuidString
        ))
        let model = AppModel(
            runtimeMode: .sample(review: true),
            credentialStore: MacAcademicCredentialStore(
                item: item, cache: CourseBusinessCacheStorage(directory: nil, enabled: false)
            ),
            scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
            courseDeletionStore: FailingCourseDeletionStore(),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { Self.scheduleNow },
            defaults: defaults
        )

        XCTAssertEqual(item.silentLoadCount, 0)
        XCTAssertEqual(item.interactiveLoadCount, 0)
        XCTAssertFalse(model.credentialAccessPaused)
        XCTAssertFalse(model.hasSavedPassword)
        XCTAssertEqual(model.schedule?.fetchedAt, Self.schedule.fetchedAt)
    }
    #endif

    @MainActor
    func testIndependentQMplusSourceSurvivesBUPTAccountChangesAndClearsWithAllData() throws {
        let suite = "IndependentQMplusModel.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = InMemoryCredentialStore(credentials: Credentials(account: "a", password: "academic"))
        let model = AppModel(credentialStore: credentials,
                             scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
                             classroomStore: InMemoryClassroomStore(cache: nil),
                             holidayStore: InMemoryHolidayStore(snapshot: nil),
                             dailyCourseNotificationScheduler: NoopNotificationScheduler(),
                             now: { Self.scheduleNow }, defaults: defaults)
        // QMplus now defaults off for a fresh user. This test exercises the
        // explicitly enabled independent identity, not bypassing that gate.
        model.setQMplusEnabled(true)
        let request = try XCTUnwrap(model.qmplus.beginSynchronization())
        model.qmplus.receive(Data("""
            {"schema_version":1,"source":"qmplus","fetched_at":"2026-10-03T12:00:00Z",
             "ok":true,"partial":false,"courses":[],"activities":[],"warnings":[]}
            """.utf8), request: request)
        let original = try XCTUnwrap(model.qmplus.snapshot)
        model.account = "b"
        model.password = "fixture-new-academic-password"
        XCTAssertTrue(model.saveSettings())
        XCTAssertEqual(model.qmplus.snapshot, original, "BUPT and QMplus are independent identities")
        model.clearLocalData()
        XCTAssertNil(model.qmplus.snapshot)
        XCTAssertFalse(model.qmplus.isSyncing)
    }

    @MainActor
    func testAccountChangeClearsPersonalCalendarButRetainsIndependentFriendScheduleUntilLocalClear() throws {
        let suite = "IndependentFriendSchedules.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = InMemoryCredentialStore(credentials: .init(account: "fixture-old", password: "synthetic"))
        var personal = Self.schedule
        personal.accountKey = CourseDeletionLogic.accountKey("fixture-old")
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        defaults.set(personal.termID, forKey: "termID")
        defaults.set(personal.termStartDate, forKey: "termStartDate")
        let model = AppModel(credentialStore: credentials,
            scheduleStore: InMemoryScheduleStore(schedule: personal), scheduleClient: RecordingScheduleClient(snapshot: personal),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: Calendar.shanghai.component(.year, from: .now))),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(), now: { Self.scheduleNow }, defaults: defaults)
        XCTAssertEqual(model.schedule, personal)
        let friend = SharedSchedulePayload(v: 1, start: "2026-09-07", courses: [
            .init(n: "Synthetic friend", t: "", r: "", d: 1, s: 0, e: 1, w: [1])
        ])
        try model.addReceivedSchedule(friend, name: "Independent fixture")
        let id = try XCTUnwrap(model.receivedSchedules.first?.id)
        try model.setReceivedScheduleOverlay(id, enabled: true)
        let date = try XCTUnwrap(StrictContractDateParser.date(from: friend.start))
        XCTAssertEqual(model.receivedScheduleCourses(on: date).count, 1)
        let revision = model.calendarDataOwnerRevision
        model.account = "fixture-new"
        model.password = "synthetic-new"
        XCTAssertTrue(model.saveSettings())
        XCTAssertNil(model.schedule)
        XCTAssertTrue(model.personalBusySlots(on: date).isEmpty)
        XCTAssertGreaterThan(model.calendarDataOwnerRevision, revision)
        XCTAssertEqual(model.receivedScheduleCourses(on: date).count, 1)
        XCTAssertEqual(model.receivedSchedules.first?.id, id)
        model.clearLocalData()
        XCTAssertTrue(model.receivedSchedules.isEmpty)
        XCTAssertTrue(model.receivedScheduleCourses(on: date).isEmpty)
    }

    func testLegacyCredentialsDecodeAndCloudPasswordEditsAreAccountIsolated() throws {
        let legacy = try JSONDecoder().decode(Credentials.self, from: Data("{\"account\":\"a\",\"password\":\"academic\"}".utf8))
        XCTAssertNil(legacy.teachingCloudPassword)
        XCTAssertEqual(legacy.effectiveTeachingCloudPassword, "academic")
        let saved = Credentials(account: "a", password: "academic", teachingCloudPassword: "cloud")
        XCTAssertEqual(try JSONDecoder().decode(Credentials.self, from: JSONEncoder().encode(saved)), saved)
        XCTAssertEqual(try CredentialSettingsLogic.saveAction(account: "a", password: "", teachingCloudPassword: "", useAcademicPassword: false, storedCredentials: saved), .preserve)
        XCTAssertEqual(try CredentialSettingsLogic.saveAction(account: "a", password: "new-academic", teachingCloudPassword: "", useAcademicPassword: false, storedCredentials: saved), .replace(Credentials(account: "a", password: "new-academic", teachingCloudPassword: "cloud")))
        XCTAssertEqual(try CredentialSettingsLogic.saveAction(account: "a", password: "", teachingCloudPassword: "", useAcademicPassword: true, storedCredentials: saved), .replace(legacy))
        XCTAssertEqual(try CredentialSettingsLogic.saveAction(account: "b", password: "new-academic", teachingCloudPassword: "", useAcademicPassword: false, storedCredentials: saved), .replace(Credentials(account: "b", password: "new-academic")))
    }

    @MainActor
    func testSavedCloudPasswordStaysBlankAndSaveInvalidatesAssignmentCredentials() throws {
        let suite = "CloudPasswordSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = InMemoryCredentialStore(credentials: Credentials(account: "fixture-account", password: "academic", teachingCloudPassword: "cloud"))
        let model = AppModel(credentialStore: store,
                             scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
                             classroomStore: InMemoryClassroomStore(cache: nil),
                             holidayStore: InMemoryHolidayStore(snapshot: nil),
                             dailyCourseNotificationScheduler: NoopNotificationScheduler(),
                             now: { Self.scheduleNow }, defaults: defaults)
        XCTAssertEqual(model.password, "")
        XCTAssertEqual(model.teachingCloudPassword, "")
        XCTAssertTrue(model.canPreserveSavedTeachingCloudPassword)
        XCTAssertTrue(model.saveSettings())
        XCTAssertEqual(model.assignmentCredentialRevision, 0)
        model.teachingCloudPassword = "different-cloud"
        XCTAssertTrue(model.saveSettings())
        XCTAssertEqual(try store.load()?.password, "academic")
        XCTAssertEqual(try store.load()?.effectiveTeachingCloudPassword, "different-cloud")
        XCTAssertEqual(model.teachingCloudPassword, "")
        XCTAssertEqual(model.assignmentCredentialRevision, 1)
        XCTAssertEqual(model.calendarDataOwnerRevision, 1)
        model.useAcademicPasswordForAssignments()
        XCTAssertTrue(model.saveSettings())
        XCTAssertNil(try store.load()?.teachingCloudPassword)
        XCTAssertEqual(model.assignmentCredentialRevision, 2)
        XCTAssertNil(defaults.object(forKey: "teachingCloudPassword"))
        model.teachingCloudPassword = "unsaved-old-account-cloud"
        model.account = "different-account"
        XCTAssertEqual(model.teachingCloudPassword, "")
    }

    @MainActor
    func testCourseDeletionPersistsAcrossRefreshAndRelaunchAndRestoresRawCourse() async throws {
        let suite = "ModelCourseDeletion.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let date = StrictContractDateParser.date(from: "2026-09-07")!
        let course = Course(id: "course", name: "Course", teacher: "Teacher", room: "Room", weekText: "1-2周", weekNumbers: [1, 2], examWeekNumbers: [], weekday: 1, startSlot: 0, endSlot: 1, sectionText: "1-2节", timeRange: "08:00-09:50")
        let raw = ScheduleSnapshot(termID: "2026-2027-1", termStartDate: "2026-09-07", fetchedAt: "fixture",
                                   courses: [course], accountKey: CourseDeletionLogic.accountKey("a"))
        let schedules = RecordingScheduleStore(schedule: raw)
        let deletions = FileCourseDeletionStore(fileURL: directory.appendingPathComponent("deletions.json"))
        let credentials = InMemoryCredentialStore(credentials: Credentials(account: "a", password: "academic"))
        func makeModel() -> AppModel {
            AppModel(credentialStore: credentials, scheduleStore: schedules, courseDeletionStore: deletions,
                     scheduleClient: ImmediateScheduleClient(snapshot: raw),
                     classroomStore: InMemoryClassroomStore(cache: nil), holidayStore: InMemoryHolidayStore(snapshot: nil),
                     dailyCourseNotificationScheduler: NoopNotificationScheduler(), now: { date }, defaults: defaults)
        }
        let model = makeModel()
        XCTAssertTrue(model.deleteCourse(course, on: date, scope: .occurrence))
        XCTAssertTrue(model.courses(on: date).isEmpty)
        XCTAssertEqual(model.schedule?.courses.first?.weekNumbers, [2])
        XCTAssertEqual(try schedules.load(), raw)
        model.refreshSchedule()
        for _ in 0 ..< 200 where model.isRefreshingSchedule { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.isRefreshingSchedule)
        XCTAssertEqual(schedules.savedSchedule, raw)
        XCTAssertTrue(model.courses(on: date).isEmpty)
        let relaunched = makeModel()
        XCTAssertTrue(relaunched.courses(on: date).isEmpty)
        XCTAssertTrue(relaunched.restoreCourseDeletion(try XCTUnwrap(relaunched.currentCourseDeletions.first)))
        XCTAssertEqual(relaunched.courses(on: date), [course])
        XCTAssertEqual(try deletions.load(), [])
        XCTAssertTrue(relaunched.deleteCourse(course, on: date, scope: .course))
        relaunched.clearLocalData()
        XCTAssertEqual(try deletions.load(), [])
    }

    @MainActor
    func testCourseDeletionWriteFailureKeepsScheduleAndExistingRules() throws {
        let suite = "CourseDeletionFailure.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let date = StrictContractDateParser.date(from: "2026-09-07")!
        let course = Course(id: "course", name: "Course", teacher: "Teacher", room: "Room", weekText: "1周", weekNumbers: [1], examWeekNumbers: [], weekday: 1, startSlot: 0, endSlot: 1, sectionText: "1-2节", timeRange: "08:00-09:50")
        let raw = ScheduleSnapshot(termID: "2026-2027-1", termStartDate: "2026-09-07", fetchedAt: "fixture",
                                   courses: [course], accountKey: CourseDeletionLogic.accountKey("a"))
        let model = AppModel(credentialStore: InMemoryCredentialStore(credentials: Credentials(account: "a", password: "academic")),
                             scheduleStore: InMemoryScheduleStore(schedule: raw), courseDeletionStore: FailingCourseDeletionStore(),
                             classroomStore: InMemoryClassroomStore(cache: nil), holidayStore: InMemoryHolidayStore(snapshot: nil),
                             dailyCourseNotificationScheduler: NoopNotificationScheduler(), now: { date }, defaults: defaults)
        XCTAssertFalse(model.deleteCourse(course, on: date, scope: .course))
        XCTAssertEqual(model.schedule, raw)
        XCTAssertEqual(model.courseDeletions, [])
    }

    @MainActor
    func testUnreadableCourseDeletionsSuppressScheduleAndNotificationsUntilSuccessfulRetry() async throws {
        let suite = "CourseDeletionReadFailure.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: DailyCourseNotificationSettings.enabledKey)
        let date = StrictContractDateParser.date(from: "2026-09-07")!
        let course = Course(id: "course", name: "Course", teacher: "Teacher", room: "Room", weekText: "1周", weekNumbers: [1], examWeekNumbers: [], weekday: 1, startSlot: 0, endSlot: 1, sectionText: "1-2节", timeRange: "08:00-09:50")
        let raw = ScheduleSnapshot(termID: "2026-2027-1", termStartDate: "2026-09-07", fetchedAt: "fixture",
                                   courses: [course], accountKey: CourseDeletionLogic.accountKey("a"))
        let deletion = CourseDeletion(account: "a", termID: raw.termID, course: course, date: date, scope: .course)
        let records = RecoverableCourseDeletionStore(records: [deletion])
        let scheduler = CourseDeletionNotificationRecorder()
        let client = RecordingScheduleClient(snapshot: raw)
        let model = AppModel(credentialStore: InMemoryCredentialStore(credentials: Credentials(account: "a", password: "academic")),
                             scheduleStore: InMemoryScheduleStore(schedule: raw), courseDeletionStore: records,
                             scheduleClient: client, classroomStore: InMemoryClassroomStore(cache: nil),
                             holidayStore: InMemoryHolidayStore(snapshot: nil),
                             dailyCourseNotificationScheduler: scheduler, now: { date }, defaults: defaults)
        XCTAssertNil(model.schedule)
        XCTAssertTrue(model.courses(on: date).isEmpty)
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        XCTAssertGreaterThan(scheduler.cancellations, 0)
        model.refreshSchedule()
        XCTAssertNil(model.schedule)
        XCTAssertEqual(client.callCount, 0)
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        records.setReadable(true)
        model.refreshSchedule()
        for _ in 0 ..< 200 where model.isRefreshingSchedule { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.isRefreshingSchedule)
        XCTAssertNotNil(model.schedule)
        XCTAssertTrue(model.schedule?.courses.isEmpty == true)
        XCTAssertEqual(model.currentCourseDeletions, [deletion])
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        XCTAssertTrue(model.restoreCourseDeletion(deletion))
        XCTAssertEqual(model.courses(on: date), [course])
        records.setReadable(false)
        model.refreshSchedule()
        XCTAssertNil(model.schedule)
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        XCTAssertFalse(model.restoreCourseDeletion(deletion))
    }

    func testHolidayLoadStateKeepsNewLoadWhenOldLoadFinishesAfterReset() throws {
        let year = 2026
        var loads = HolidayLoadState()
        let oldToken = try XCTUnwrap(loads.begin(year: year))

        loads.reset()
        let newToken = try XCTUnwrap(loads.begin(year: year))
        loads.finish(year: year, token: oldToken)

        XCTAssertNil(loads.begin(year: year))
        loads.finish(year: year, token: newToken)
        XCTAssertNotNil(loads.begin(year: year))
    }

    func testCredentialSaveDecisionPreservesOnlyTheSameStoredAccount() throws {
        XCTAssertEqual(
            try CredentialSettingsLogic.saveAction(
                account: " saved-account ",
                password: "",
                storedAccount: "saved-account",
                hasStoredPassword: true
            ),
            .preserve
        )

        XCTAssertThrowsError(try CredentialSettingsLogic.saveAction(
            account: "different-account",
            password: "",
            storedAccount: "saved-account",
            hasStoredPassword: true
        )) { error in
            XCTAssertEqual(error as? CredentialSettingsError, .passwordRequiredForChangedAccount)
        }

        XCTAssertEqual(
            try CredentialSettingsLogic.saveAction(
                account: " different-account ",
                password: "typed-value",
                storedAccount: "saved-account",
                hasStoredPassword: true
            ),
            .replace(Credentials(account: "different-account", password: "typed-value"))
        )
        XCTAssertEqual(
            try CredentialSettingsLogic.saveAction(
                account: "  ",
                password: "",
                storedAccount: "saved-account",
                hasStoredPassword: true
            ),
            .clear
        )
    }

    func testRequestCredentialsUseStoredValueOnlyForMatchingAccount() throws {
        let stored = Credentials(account: "saved-account", password: "stored-value")
        XCTAssertEqual(
            try CredentialSettingsLogic.credentialsForRequest(
                account: "saved-account",
                password: "",
                storedCredentials: stored
            ),
            stored
        )
        XCTAssertThrowsError(try CredentialSettingsLogic.credentialsForRequest(
            account: "different-account",
            password: "",
            storedCredentials: stored
        )) { error in
            XCTAssertEqual(error as? CredentialSettingsError, .passwordRequiredForChangedAccount)
        }
    }

    func testLaunchArgumentsSelectOnlyExplicitSampleModes() {
        XCTAssertFalse(AppRuntimeMode.live.isSample)
        XCTAssertFalse(AppRuntimeMode.sample(review: false).isReviewDemo)
        XCTAssertTrue(AppRuntimeMode.sample(review: true).isSample)
        XCTAssertTrue(AppRuntimeMode.sample(review: true).isReviewDemo)
    }

    func testAutomaticScheduleRefreshLaunchGateRequiresEveryCondition() {
        XCTAssertTrue(AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: false,
            automaticTermDetectionEnabled: true,
            hasSavedPassword: true,
            alreadyRequested: false
        ))
        XCTAssertFalse(AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: true,
            automaticTermDetectionEnabled: true,
            hasSavedPassword: true,
            alreadyRequested: false
        ))
        XCTAssertFalse(AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: false,
            automaticTermDetectionEnabled: false,
            hasSavedPassword: true,
            alreadyRequested: false
        ))
        XCTAssertFalse(AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: false,
            automaticTermDetectionEnabled: true,
            hasSavedPassword: false,
            alreadyRequested: false
        ))
        XCTAssertFalse(AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: false,
            automaticTermDetectionEnabled: true,
            hasSavedPassword: true,
            alreadyRequested: true
        ))
    }

    @MainActor
    func testManualModeKeepsMissingTermFieldsBlankAndRejectsSaveOrRefresh() async throws {
        let suiteName = "ManualMissingTermSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        let liveSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: []
        )
        let scheduleClient = RecordingScheduleClient(snapshot: liveSchedule)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "fixture-account", password: "fixture-password")
            ),
            scheduleStore: RecordingScheduleStore(schedule: nil),
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )

        XCTAssertEqual(model.termID, "")
        XCTAssertEqual(model.termStartDate, "")
        XCTAssertFalse(model.saveSettings())
        XCTAssertEqual(model.statusMessage, CredentialSettingsError.invalidTermID.localizedDescription)
        model.refreshSchedule()
        XCTAssertEqual(model.statusMessage, CredentialSettingsError.invalidTermID.localizedDescription)
        XCTAssertEqual(scheduleClient.callCount, 0)

        model.termID = "2024-2025-1"
        XCTAssertFalse(model.saveSettings())
        XCTAssertEqual(
            model.statusMessage,
            CredentialSettingsError.invalidTermStartDate.localizedDescription
        )
        model.refreshSchedule()
        XCTAssertEqual(
            model.statusMessage,
            CredentialSettingsError.invalidTermStartDate.localizedDescription
        )
        XCTAssertEqual(scheduleClient.callCount, 0)

        model.termStartDate = "2024-10-14"
        XCTAssertTrue(model.saveSettings())
        model.refreshSchedule()
        for _ in 0 ..< 100 where scheduleClient.callCount < 1 {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(scheduleClient.fallbackTermID, "2024-2025-1")
        XCTAssertEqual(scheduleClient.fallbackTermStartDate, "2024-10-14")
        XCTAssertEqual(model.termID, "2024-2025-1")
        XCTAssertEqual(model.termStartDate, "2024-10-14")
    }

    @MainActor
    func testDisablingAutomaticDetectionClearsDerivedTermUntilManualInput() throws {
        let suiteName = "DisableAutomaticTermDetection.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(credentials: nil),
            scheduleStore: RecordingScheduleStore(schedule: nil),
            scheduleClient: RecordingScheduleClient(snapshot: ScheduleSnapshot(
                termID: "2026-2027-1",
                termStartDate: "2026-09-07",
                fetchedAt: "2026-08-24T13:00:00Z",
                courses: []
            )),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: defaults
        )

        XCTAssertEqual(model.termID, "2026-2027-1")
        XCTAssertEqual(model.termStartDate, "2026-08-31")

        model.setAutomaticTermDetectionEnabled(false)

        XCTAssertEqual(model.termID, "")
        XCTAssertEqual(model.termStartDate, "")
        XCTAssertEqual(defaults.string(forKey: "termID"), "")
        XCTAssertEqual(defaults.string(forKey: "termStartDate"), "")
        XCTAssertFalse(model.saveSettings())
        XCTAssertEqual(model.statusMessage, CredentialSettingsError.invalidTermID.localizedDescription)
    }

    @MainActor
    func testAutomaticLaunchRejectsOldCacheButKeepsCurrentTermCache() throws {
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let year = Calendar.shanghai.component(.year, from: fixedNow)
        let oldSchedule = ScheduleSnapshot(
            termID: "2025-2026-2",
            termStartDate: "2026-03-02",
            fetchedAt: "2026-07-01T00:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("fixture-account")
        )
        let currentSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("fixture-account")
        )

        let oldSuiteName = "RejectOldAutomaticSchedule.\(UUID().uuidString)"
        let oldDefaults = try XCTUnwrap(UserDefaults(suiteName: oldSuiteName))
        defer { oldDefaults.removePersistentDomain(forName: oldSuiteName) }
        let oldStore = RecordingScheduleStore(schedule: oldSchedule)
        let oldModel = AppModel(
            credentialStore: InMemoryCredentialStore(credentials: .init(account: "fixture-account", password: "fixture-password")),
            scheduleStore: oldStore,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: year)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: oldDefaults
        )

        XCTAssertNil(oldModel.schedule)
        XCTAssertTrue(oldModel.todayCourses.isEmpty)
        XCTAssertEqual(oldModel.termID, "2026-2027-1")
        XCTAssertEqual(oldModel.termStartDate, "2026-08-31")
        XCTAssertEqual(try oldStore.load(), oldSchedule, "The rejected cache remains recoverable on disk")

        let currentSuiteName = "KeepCurrentAutomaticSchedule.\(UUID().uuidString)"
        let currentDefaults = try XCTUnwrap(UserDefaults(suiteName: currentSuiteName))
        defer { currentDefaults.removePersistentDomain(forName: currentSuiteName) }
        let currentModel = AppModel(
            credentialStore: InMemoryCredentialStore(credentials: .init(account: "fixture-account", password: "fixture-password")),
            scheduleStore: RecordingScheduleStore(schedule: currentSchedule),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: year)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: currentDefaults
        )

        XCTAssertEqual(currentModel.schedule, currentSchedule)
        XCTAssertEqual(currentModel.termID, currentSchedule.termID)
        XCTAssertEqual(currentModel.termStartDate, currentSchedule.termStartDate)
    }

    @MainActor
    func testAutomaticRefreshUsesAcceptedCachedRealStartDateAsFallback() async throws {
        let suiteName = "CurrentCacheAutomaticFallback.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let currentSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("fixture-account")
        )
        let scheduleStore = RecordingScheduleStore(schedule: currentSchedule)
        let scheduleClient = RecordingScheduleClient(snapshot: currentSchedule)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "fixture-account", password: "fixture-password")
            ),
            scheduleStore: scheduleStore,
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: 2026)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: defaults
        )

        XCTAssertEqual(model.schedule, currentSchedule)
        model.refreshSchedule()
        for _ in 0 ..< 100 where scheduleClient.callCount < 1 {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(scheduleClient.fallbackTermID, "2026-2027-1")
        XCTAssertEqual(scheduleClient.fallbackTermStartDate, "2026-09-07")
    }

    @MainActor
    func testAutomaticLaunchRefreshUsesDetectedFallbackOnceThenPersistsLiveMetadata() async throws {
        let suiteName = "AutomaticLaunchScheduleRefresh.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(ScheduleDefaults.termID, forKey: "termID")
        defaults.set(ScheduleDefaults.termStartDate, forKey: "termStartDate")
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let liveSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("fixture-account")
        )
        let scheduleStore = RecordingScheduleStore(schedule: nil)
        let scheduleClient = RecordingScheduleClient(snapshot: liveSchedule)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "fixture-account", password: "fixture-password")
            ),
            scheduleStore: scheduleStore,
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: defaults
        )

        XCTAssertEqual(model.termID, "2026-2027-1")
        XCTAssertEqual(model.termStartDate, "2026-08-31")

        model.refreshScheduleAutomaticallyIfNeeded()
        model.refreshScheduleAutomaticallyIfNeeded()
        // Saving completes off the main actor before AppModel publishes it.
        // Wait for both observable effects before checking the refreshed state.
        for _ in 0 ..< 100 where scheduleStore.savedSchedule == nil || model.schedule == nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(scheduleClient.callCount, 1)
        XCTAssertEqual(scheduleClient.fallbackTermID, "2026-2027-1")
        XCTAssertEqual(scheduleClient.fallbackTermStartDate, "2026-08-31")
        XCTAssertEqual(scheduleStore.savedSchedule, liveSchedule)
        XCTAssertEqual(model.schedule, liveSchedule)
        XCTAssertEqual(model.termID, liveSchedule.termID)
        XCTAssertEqual(model.termStartDate, liveSchedule.termStartDate)
        XCTAssertEqual(defaults.string(forKey: "termID"), liveSchedule.termID)
        XCTAssertEqual(defaults.string(forKey: "termStartDate"), liveSchedule.termStartDate)
    }

    @MainActor
    func testSavingFirstCredentialsTriggersAutomaticRefreshWithoutAnotherAppear() async throws {
        let suiteName = "FirstCredentialAutomaticRefresh.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let liveSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("new-account")
        )
        let scheduleClient = RecordingScheduleClient(snapshot: liveSchedule)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(credentials: nil),
            scheduleStore: RecordingScheduleStore(schedule: nil),
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: defaults
        )

        model.refreshScheduleAutomaticallyIfNeeded()
        XCTAssertEqual(scheduleClient.callCount, 0)

        model.account = "new-account"
        model.password = "new-password"
        XCTAssertTrue(model.saveSettings())
        for _ in 0 ..< 100 where model.schedule == nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(scheduleClient.callCount, 1)
        XCTAssertEqual(model.schedule, liveSchedule)
    }

    @MainActor
    func testSwitchingFromManualToAutomaticTriggersRefreshAndAccountChangeResetsGate() async throws {
        let suiteName = "AutomaticRefreshGateReset.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        defaults.set("manual-term", forKey: "termID")
        defaults.set("2024-10-14", forKey: "termStartDate")
        let fixedNow = try XCTUnwrap(Calendar.shanghai.date(
            from: DateComponents(year: 2026, month: 8, day: 24)
        ))
        let liveSchedule = ScheduleSnapshot(
            termID: "2026-2027-1",
            termStartDate: "2026-09-07",
            fetchedAt: "2026-08-24T13:00:00Z",
            courses: []
        )
        let oldManualSchedule = ScheduleSnapshot(
            termID: "2025-2026-2",
            termStartDate: "2026-03-02",
            fetchedAt: "2026-07-01T00:00:00Z",
            courses: [], accountKey: CourseDeletionLogic.accountKey("first-account")
        )
        let scheduleClient = RecordingScheduleClient(snapshot: liveSchedule)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "first-account", password: "first-password")
            ),
            scheduleStore: RecordingScheduleStore(schedule: oldManualSchedule),
            scheduleClient: scheduleClient,
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { fixedNow },
            defaults: defaults
        )

        model.refreshScheduleAutomaticallyIfNeeded()
        XCTAssertEqual(scheduleClient.callCount, 0)
        XCTAssertEqual(model.schedule, oldManualSchedule)

        model.setAutomaticTermDetectionEnabled(true)
        XCTAssertNil(model.schedule)
        for _ in 0 ..< 100 where scheduleClient.callCount < 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(scheduleClient.callCount, 1)

        model.account = "second-account"
        model.password = "second-password"
        XCTAssertTrue(model.saveSettings())
        for _ in 0 ..< 100 where scheduleClient.callCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(scheduleClient.callCount, 2)
    }

    @MainActor
    func testSampleModeBlocksAccountAndSystemMutations() {
        let suiteName = "ReviewDemoTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离的 UserDefaults。")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let credentialStore = InMemoryCredentialStore(credentials: nil)
        let model = AppModel(
            runtimeMode: .sample(review: true),
            credentialStore: credentialStore,
            scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
            classroomStore: InMemoryClassroomStore(cache: Self.classrooms),
            holidayStore: FileHolidayStore(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
            ),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        model.setAppLanguage(.english)

        model.account = "must-not-save"
        model.password = "must-not-save"
        XCTAssertFalse(model.saveSettings())
        XCTAssertNil(try credentialStore.load())

        model.refreshSchedule()
        model.refreshClassrooms()
        model.importScheduleToCalendar()
        model.setDailyCourseNotificationsEnabled(true)

        XCTAssertEqual(
            model.statusMessage,
            "正在展示内置示例课表，未连接北邮服务"
        )
        XCTAssertEqual(
            model.localized(model.statusMessage),
            "Showing the built-in demo schedule; not connected to BUPT services"
        )
        XCTAssertEqual(
            model.classroomStatusMessage,
            "正在展示内置示例空教室，未连接北邮服务"
        )
        XCTAssertEqual(
            model.localized(model.classroomStatusMessage),
            "Showing built-in demo rooms; not connected to BUPT services"
        )
        let importedCount = (try? CalendarImportLogic.eventDrafts(from: Self.schedule).count) ?? 0
        XCTAssertEqual(
            model.calendarImportStatusMessage,
            model.localizedFormat(
                "示例模式已模拟同步 %d 个课程日期，未写入系统日历",
                importedCount
            )
        )
        XCTAssertEqual(
            model.dailyCourseNotificationStatusMessage,
            "示例模式已模拟开启每日课程摘要，未申请通知权限"
        )
        XCTAssertEqual(
            model.localized(model.dailyCourseNotificationStatusMessage),
            "Daily course summaries are simulated as enabled; notification permission was not requested"
        )
        XCTAssertTrue(model.dailyCourseNotificationsEnabled)
    }

    @MainActor
    func testNonReviewSampleModeStillBlocksCalendarAndNotificationActions() {
        let suiteName = "NonReviewSampleModeTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离的 UserDefaults。")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            runtimeMode: .sample(review: false),
            scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
            classroomStore: InMemoryClassroomStore(cache: Self.classrooms),
            holidayStore: FileHolidayStore(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
            ),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )

        model.importScheduleToCalendar()
        model.setDailyCourseNotificationsEnabled(true)

        XCTAssertEqual(model.calendarImportStatusMessage, "示例模式不会访问系统日历")
        XCTAssertEqual(model.dailyCourseNotificationStatusMessage, "示例模式不会申请通知权限")
        XCTAssertFalse(model.dailyCourseNotificationsEnabled)
    }

    @MainActor
    func testSuccessfulScheduleRefreshMessageAutomaticallyDismisses() async throws {
        let suiteName = "ScheduleStatusDismissTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let year = Calendar.shanghai.component(.year, from: .now)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "fixture-account", password: "fixture-password")
            ),
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            scheduleClient: ImmediateScheduleClient(snapshot: Self.schedule),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: year)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            statusMessageAutoDismissDelay: .milliseconds(200),
            defaults: defaults
        )

        model.refreshSchedule()
        let expectedStatus = model.localizedFormat("个人课表已更新，共 %d 门课程", 0)
        for _ in 0 ..< 50 where model.statusMessage != expectedStatus {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.statusMessage, expectedStatus)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.statusMessage.isEmpty)
    }

    @MainActor
    func testSuccessfulSettingsSaveMessageAutomaticallyDismisses() async throws {
        let suiteName = "SettingsStatusDismissTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let year = Calendar.shanghai.component(.year, from: .now)
        let model = AppModel(
            credentialStore: InMemoryCredentialStore(
                credentials: Credentials(account: "fixture-account", password: "fixture-password")
            ),
            scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
            classroomStore: InMemoryClassroomStore(cache: Self.classrooms),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(year: year)),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            statusMessageAutoDismissDelay: .milliseconds(200),
            defaults: defaults
        )

        XCTAssertTrue(model.saveSettings())
        XCTAssertEqual(model.statusMessage, model.localized("设置已保存"))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.statusMessage.isEmpty)
    }

    @MainActor
    func testRuntimeReviewDemoRestoresLiveDataWithoutMutatingStores() throws {
        let suiteName = "RuntimeReviewDemoTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离的 UserDefaults。")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let credentialStore = InMemoryCredentialStore(
            credentials: Credentials(account: "fixture-account", password: "fixture-password")
        )
        var savedSchedule = Self.schedule
        savedSchedule.accountKey = CourseDeletionLogic.accountKey("fixture-account")
        let model = AppModel(
            credentialStore: credentialStore,
            scheduleStore: InMemoryScheduleStore(schedule: savedSchedule),
            classroomStore: InMemoryClassroomStore(cache: Self.classrooms),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(
                year: Calendar.shanghai.component(.year, from: .now)
            )),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { Self.scheduleNow },
            defaults: defaults
        )

        model.enterReviewDemo()

        XCTAssertTrue(model.isReviewDemo)
        XCTAssertTrue(model.canExitSampleMode)
        XCTAssertEqual(model.schedule?.termID, "review-demo")
        XCTAssertTrue(model.account.isEmpty)
        XCTAssertEqual(
            try credentialStore.load(),
            Credentials(account: "fixture-account", password: "fixture-password")
        )

        model.exitReviewDemo()

        XCTAssertFalse(model.isSampleMode)
        XCTAssertEqual(model.account, "fixture-account")
        XCTAssertEqual(model.schedule, savedSchedule)
        XCTAssertEqual(model.classroomsCache, Self.classrooms)
        XCTAssertEqual(
            try credentialStore.load(),
            Credentials(account: "fixture-account", password: "fixture-password")
        )
    }

    @MainActor
    func testClassroomQueryCampusDoesNotChangeSavedDefaultCampus() throws {
        let suiteName = "ClassroomQueryCampusTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("04", forKey: "campusID")
        let model = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: Self.schedule),
            classroomStore: InMemoryClassroomStore(cache: Self.classrooms),
            holidayStore: InMemoryHolidayStore(snapshot: Self.holidays(
                year: Calendar.shanghai.component(.year, from: .now)
            )),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )

        XCTAssertEqual(model.campusID, "04")
        XCTAssertEqual(model.queryCampusID, "04")
        model.selectedBuildings = ["智慧教学楼"]

        model.selectQueryCampus("01")

        XCTAssertEqual(model.queryCampusID, "01")
        XCTAssertEqual(model.campusID, "04")
        XCTAssertEqual(defaults.string(forKey: "campusID"), "04")
        XCTAssertTrue(model.selectedBuildings.isEmpty)
        XCTAssertEqual(model.campusBuildings, ClassroomDefaults.buildings(for: "01"))
    }

    func testFileStoresClearOwnedCachesIdempotently() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let scheduleStore = FileScheduleStore(
            fileURL: directory.appendingPathComponent("schedule.json", isDirectory: false)
        )
        let classroomStore = FileClassroomStore(
            fileURL: directory.appendingPathComponent("classrooms.json", isDirectory: false)
        )
        let holidayStore = FileHolidayStore(
            directoryURL: directory.appendingPathComponent("holidays", isDirectory: true)
        )
        let year = Calendar.shanghai.component(.year, from: .now)

        try scheduleStore.save(Self.schedule)
        try classroomStore.save(Self.classrooms)
        try holidayStore.save(Self.holidays(year: year))

        try scheduleStore.clear()
        try classroomStore.clear()
        try holidayStore.clear()
        try scheduleStore.clear()
        try classroomStore.clear()
        try holidayStore.clear()

        XCTAssertNil(try scheduleStore.load())
        XCTAssertNil(try classroomStore.load())
        XCTAssertNil(try holidayStore.load(year: year))
    }

    @MainActor
    func testAppModelClearsCredentialsCachesPreferencesAndMemoryState() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let scheduleStore = FileScheduleStore(
            fileURL: directory.appendingPathComponent("schedule.json", isDirectory: false)
        )
        let classroomStore = FileClassroomStore(
            fileURL: directory.appendingPathComponent("classrooms.json", isDirectory: false)
        )
        let holidayStore = FileHolidayStore(
            directoryURL: directory.appendingPathComponent("holidays", isDirectory: true)
        )
        let year = Calendar.shanghai.component(.year, from: .now)
        var savedSchedule = Self.schedule
        savedSchedule.accountKey = CourseDeletionLogic.accountKey("fixture-account")
        try scheduleStore.save(savedSchedule)
        try classroomStore.save(Self.classrooms)
        try holidayStore.save(Self.holidays(year: year))

        let suiteName = "LocalDataClearTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离的 UserDefaults。")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("04", forKey: "campusID")
        defaults.set("fixture-term", forKey: "termID")
        defaults.set("2026-02-23", forKey: "termStartDate")

        let credentialStore = InMemoryCredentialStore(
            credentials: Credentials(account: "fixture-account", password: "fixture-password")
        )
        let model = AppModel(
            credentialStore: credentialStore,
            scheduleStore: scheduleStore,
            classroomStore: classroomStore,
            holidayStore: holidayStore,
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { Self.scheduleNow },
            defaults: defaults
        )
        model.selectedBuildings = ["主楼"]
        model.selectedSlots = [0]
        model.usePersonalSchedule = false
        model.setAutomaticTermDetectionEnabled(false)
        model.termID = "2025-2026-2"

        XCTAssertEqual(model.account, "fixture-account")
        XCTAssertTrue(model.password.isEmpty)
        XCTAssertTrue(model.canPreserveSavedPassword)

        for value in ["2026-02-30", "2026-13-01"] {
            model.termStartDate = value
            XCTAssertFalse(model.saveSettings(), value)
            XCTAssertEqual(
                model.statusMessage,
                CredentialSettingsError.invalidTermStartDate.localizedDescription
            )
            XCTAssertEqual(
                try credentialStore.load(),
                Credentials(account: "fixture-account", password: "fixture-password")
            )
            XCTAssertEqual(model.schedule, savedSchedule)
            XCTAssertEqual(model.classroomsCache, Self.classrooms)
            XCTAssertEqual(try scheduleStore.load(), savedSchedule)
            XCTAssertEqual(try classroomStore.load(), Self.classrooms)
            XCTAssertEqual(defaults.string(forKey: "termStartDate"), "")
        }

        model.termStartDate = "2026-02-23"
        XCTAssertTrue(model.saveSettings())
        XCTAssertEqual(
            try credentialStore.load(),
            Credentials(account: "fixture-account", password: "fixture-password")
        )
        XCTAssertTrue(model.password.isEmpty)

        model.account = "replacement-account"
        XCTAssertFalse(model.saveSettings())
        XCTAssertEqual(
            model.statusMessage,
            CredentialSettingsError.passwordRequiredForChangedAccount.localizedDescription
        )
        XCTAssertEqual(
            try credentialStore.load(),
            Credentials(account: "fixture-account", password: "fixture-password")
        )

        model.password = "replacement-value"
        XCTAssertTrue(model.saveSettings())
        XCTAssertTrue(model.password.isEmpty)
        XCTAssertEqual(
            try credentialStore.load(),
            Credentials(account: "replacement-account", password: "replacement-value")
        )
        XCTAssertNil(model.schedule)
        XCTAssertNil(model.classroomsCache)
        XCTAssertNil(try scheduleStore.load())
        XCTAssertNil(try classroomStore.load())

        model.customDeadlinesURL = "https://example.com/feed.json"
        model.setCustomDeadlinesEnabled(true)
        XCTAssertEqual(try model.saveCustomDeadlineSettings()?.host, "example.com")
        model.setFavorite(Self.favorite(id: "clear-me"), isFavorite: true)
        XCTAssertEqual(model.favoriteDeadlines.count, 1)

        model.clearLocalData()

        XCTAssertNil(try credentialStore.load())
        XCTAssertNil(try scheduleStore.load())
        XCTAssertNil(try classroomStore.load())
        XCTAssertNil(try holidayStore.load(year: year))
        XCTAssertNil(defaults.object(forKey: "campusID"))
        XCTAssertNil(defaults.object(forKey: "termID"))
        XCTAssertNil(defaults.object(forKey: "termStartDate"))
        XCTAssertTrue(model.account.isEmpty)
        XCTAssertTrue(model.password.isEmpty)
        XCTAssertNil(model.schedule)
        XCTAssertNil(model.classroomsCache)
        XCTAssertTrue(model.holidaysByYear.isEmpty)
        XCTAssertTrue(model.holidayStatusByYear.isEmpty)
        XCTAssertEqual(model.campusID, "01")
        XCTAssertEqual(model.queryCampusID, "01")
        let detectedTerm = SemesterLogic.suggestTerm()
        XCTAssertEqual(model.termID, detectedTerm.termID)
        XCTAssertEqual(model.termStartDate, detectedTerm.termStartDate)
        XCTAssertTrue(model.selectedBuildings.isEmpty)
        XCTAssertTrue(model.usePersonalSchedule)
        XCTAssertFalse(model.customDeadlinesEnabled)
        XCTAssertTrue(model.customDeadlinesURL.isEmpty)
        XCTAssertTrue(model.favoriteDeadlines.isEmpty)
        XCTAssertEqual(model.selectedSlots, Set(SlotMetadata.defaults.indices))
        XCTAssertEqual(model.statusMessage, "本地数据已清除")
    }

    @MainActor
    func testFavoriteSnapshotsPersistAndIgnoreDisabledSourceSwitches() throws {
        let suiteName = "FavoriteDeadlinePersistence.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let favorite = Self.favorite(id: "persisted")
        let first = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        first.setCompetitionDeadlinesEnabled(false)
        first.customDeadlinesURL = "https://example.com/feed.json"
        first.setCustomDeadlinesEnabled(true)
        XCTAssertNotNil(try first.saveCustomDeadlineSettings())
        first.setFavorite(favorite, isFavorite: true)

        let relaunched = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        XCTAssertEqual(relaunched.favoriteDeadlines, [favorite])
        XCTAssertTrue(relaunched.customDeadlinesEnabled)
        XCTAssertEqual(relaunched.customDeadlineSourceURL?.host, "example.com")
        XCTAssertEqual(
            relaunched.visibleDeadlineItems(liveItems: [favorite], on: "2026-09-18"),
            [favorite]
        )
        XCTAssertTrue(relaunched.hasCalendarDeadlinesToDisplay)
    }

    @MainActor
    func testConferenceDeadlineSettingDefaultsOnAndPersistsIndependently() throws {
        let suiteName = "ConferenceDeadlinePersistence.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let first = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        XCTAssertTrue(first.conferenceDeadlinesEnabled)
        first.setConferenceDeadlinesEnabled(false)
        XCTAssertTrue(first.competitionDeadlinesEnabled)

        let relaunched = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        XCTAssertFalse(relaunched.conferenceDeadlinesEnabled)
        XCTAssertTrue(relaunched.competitionDeadlinesEnabled)
    }

    @MainActor
    func testFavoriteSnapshotStorageIsCappedAtFiveHundred() throws {
        let suiteName = "FavoriteDeadlineCap.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            scheduleStore: InMemoryScheduleStore(schedule: nil),
            classroomStore: InMemoryClassroomStore(cache: nil),
            holidayStore: InMemoryHolidayStore(snapshot: nil),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults
        )
        for index in 0 ..< 510 {
            model.setFavorite(Self.favorite(id: "favorite-\(index)"), isFavorite: true)
        }

        XCTAssertEqual(model.favoriteDeadlines.count, AppModel.maximumFavoriteDeadlines)
        XCTAssertEqual(model.favoriteDeadlines.first?.id, "favorite-509")
        XCTAssertFalse(model.favoriteDeadlines.contains { $0.id == "favorite-0" })
    }

    private static let scheduleNow = Calendar.shanghai.date(
        from: DateComponents(year: 2026, month: 8, day: 24)
    )!

    private static let schedule = ScheduleSnapshot(
        termID: "2026-2027-1",
        termStartDate: "2026-09-07",
        fetchedAt: "2026-08-24T13:00:00Z",
        courses: []
    )

    private static var classrooms: ClassroomsCache {
        ClassroomsCache(
            cacheVersion: ClassroomDefaults.cacheVersion,
            targetDate: StrictContractDateParser.string(from: .now),
            fetchedAt: "2026-03-01T00:00:00+08:00",
            realtime: true,
            provider: "fixture",
            campuses: []
        )
    }

    private static func holidays(year: Int) -> HolidaysSnapshot {
        HolidaysSnapshot(
            year: year,
            source: HolidayDefaults.source,
            fetchedAt: ISO8601DateFormatter().string(from: .now),
            items: []
        )
    }

    private static func favorite(id: String) -> PublicDeadlineItem {
        PublicDeadlineItem(
            id: id,
            name: "收藏日程 \(id)",
            kind: .competition,
            source: .contestDDL,
            deadline: "2026-09-18T23:59:00+08:00",
            organizer: "示例组织方",
            officialURL: URL(string: "https://example.com/events/\(id)")
        )
    }

}

private final class InMemoryCredentialStore: CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var credentials: Credentials?

    init(credentials: Credentials?) {
        self.credentials = credentials
    }

    func load() throws -> Credentials? {
        lock.lock()
        defer { lock.unlock() }
        return credentials
    }

    func save(_ credentials: Credentials) throws {
        lock.lock()
        defer { lock.unlock() }
        self.credentials = credentials
    }

    func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        credentials = nil
    }
}

#if os(macOS)
private final class InteractionRequiredAcademicCredentialItem: AcademicCredentialItem, @unchecked Sendable {
    private let lock = NSLock()
    private var credentials: Credentials?
    private var recordedSilentLoadCount = 0
    private var recordedInteractiveLoadCount = 0

    init(credentials: Credentials) {
        self.credentials = credentials
    }

    var silentLoadCount: Int { lock.withLock { recordedSilentLoadCount } }
    var interactiveLoadCount: Int { lock.withLock { recordedInteractiveLoadCount } }

    func load() throws -> Credentials? {
        lock.withLock { recordedSilentLoadCount += 1 }
        throw CredentialStoreError.keychain(errSecInteractionNotAllowed)
    }

    func loadInteractively() throws -> Credentials? {
        lock.withLock {
            recordedInteractiveLoadCount += 1
            return credentials
        }
    }

    func save(_ credentials: Credentials) throws {
        lock.withLock { self.credentials = credentials }
    }

    func clear() throws {
        lock.withLock { credentials = nil }
    }
}
#endif

private struct InMemoryScheduleStore: ScheduleStoring {
    let schedule: ScheduleSnapshot?
    func load() throws -> ScheduleSnapshot? { schedule }
    func save(_: ScheduleSnapshot) throws {}
    func clear() throws {}
}

private struct ImmediateScheduleClient: ScheduleFetching {
    let snapshot: ScheduleSnapshot

    func fetch(
        credentials _: Credentials,
        fallbackTermID _: String,
        fallbackTermStartDate _: String
    ) async throws -> ScheduleSnapshot {
        snapshot
    }
}

private final class RecordingScheduleClient: ScheduleFetching, @unchecked Sendable {
    private let lock = NSLock()
    private let snapshot: ScheduleSnapshot
    private var recordedCallCount = 0
    private var recordedFallbackTermID: String?
    private var recordedFallbackTermStartDate: String?

    init(snapshot: ScheduleSnapshot) {
        self.snapshot = snapshot
    }

    var callCount: Int {
        lock.withLock { recordedCallCount }
    }

    var fallbackTermID: String? {
        lock.withLock { recordedFallbackTermID }
    }

    var fallbackTermStartDate: String? {
        lock.withLock { recordedFallbackTermStartDate }
    }

    func fetch(
        credentials _: Credentials,
        fallbackTermID: String,
        fallbackTermStartDate: String
    ) async throws -> ScheduleSnapshot {
        lock.withLock {
            recordedCallCount += 1
            recordedFallbackTermID = fallbackTermID
            recordedFallbackTermStartDate = fallbackTermStartDate
        }
        return snapshot
    }
}

private final class RecordingScheduleStore: ScheduleStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var schedule: ScheduleSnapshot?
    private var recordedSavedSchedule: ScheduleSnapshot?

    init(schedule: ScheduleSnapshot?) {
        self.schedule = schedule
    }

    var savedSchedule: ScheduleSnapshot? {
        lock.withLock { recordedSavedSchedule }
    }

    func load() throws -> ScheduleSnapshot? {
        lock.withLock { schedule }
    }

    func save(_ schedule: ScheduleSnapshot) throws {
        lock.withLock {
            self.schedule = schedule
            recordedSavedSchedule = schedule
        }
    }

    func clear() throws {
        lock.withLock {
            schedule = nil
            recordedSavedSchedule = nil
        }
    }
}

private struct InMemoryClassroomStore: ClassroomStoring {
    let cache: ClassroomsCache?
    func load() throws -> ClassroomsCache? { cache }
    func save(_: ClassroomsCache) throws {}
    func clear() throws {}
}

private struct InMemoryHolidayStore: HolidayStoring {
    let snapshot: HolidaysSnapshot?
    func load(year: Int) throws -> HolidaysSnapshot? {
        snapshot?.year == year ? snapshot : nil
    }
    func save(_: HolidaysSnapshot) throws {}
    func clear() throws {}
}

struct NoopNotificationScheduler: DailyCourseNotificationScheduling {
    func authorizationStatus(timeout _: Duration) async throws -> DailyCourseNotificationAuthorization { .denied }
    func requestAuthorization(timeout _: Duration) async throws -> Bool { false }
    func replacePending(
        with _: [DailyCourseNotificationRequest],
        revision _: UInt64
    ) async throws {}
    func cancelPending(revision _: UInt64) {}
}

private struct FailingCourseDeletionStore: CourseDeletionStoring {
    func load() throws -> [CourseDeletion] { [] }
    func save(_: [CourseDeletion]) throws { throw CocoaError(.fileWriteNoPermission) }
    func clear() throws { }
}

private final class RecoverableCourseDeletionStore: CourseDeletionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var readable = false
    private var records: [CourseDeletion]
    init(records: [CourseDeletion]) { self.records = records }
    func setReadable(_ value: Bool) { lock.withLock { readable = value } }
    func load() throws -> [CourseDeletion] {
        try lock.withLock {
            guard readable else { throw CocoaError(.fileReadNoPermission) }
            return records
        }
    }
    func save(_ records: [CourseDeletion]) throws { lock.withLock { self.records = records } }
    func clear() throws { lock.withLock { records = [] } }
}

private final class CourseDeletionNotificationRecorder: DailyCourseNotificationScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [DailyCourseNotificationRequest] = []
    private var cancellationCount = 0
    private var revision: UInt64 = 0
    var scheduled: [DailyCourseNotificationRequest] { lock.withLock { requests } }
    var cancellations: Int { lock.withLock { cancellationCount } }
    func authorizationStatus(timeout _: Duration) async throws -> DailyCourseNotificationAuthorization { .authorized }
    func requestAuthorization(timeout _: Duration) async throws -> Bool { true }
    func replacePending(with requests: [DailyCourseNotificationRequest], revision: UInt64) async throws {
        lock.withLock {
            guard revision >= self.revision else { return }
            self.revision = revision
            self.requests = requests
        }
    }
    func cancelPending(revision: UInt64) {
        lock.withLock {
            self.revision = revision
            cancellationCount += 1
            requests = []
        }
    }
}
