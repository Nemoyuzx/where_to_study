import XCTest
#if os(macOS)
import Security
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class CalendarDeadlineClientTests: XCTestCase {
    func testTeachingCloudMergeCacheAndNoticeIdentityKeepAssignmentsFromDistinctSites() throws {
        let deadline = "2026-12-19 22:00"
        let first = AssignmentDeadlineItem(id: "same-id", title: "First", courseName: "First class",
            deadline: deadline, status: "已提交", courseID: "site-a")
        let second = AssignmentDeadlineItem(id: "same-id", title: "Second", courseName: "Second class",
            deadline: deadline, status: "未提交", courseID: "site-b")
        let home = AssignmentDeadlineItem(id: "same-id", title: "Home entry", courseName: nil,
            deadline: deadline, status: "未提交")
        let merged = UCloudAssignmentClient.merge([first, second, home, first])
        XCTAssertEqual(merged, [first, second])
        XCTAssertEqual(Set(merged.map(\.teachingCloudDisplayID)).count, 2)
        XCTAssertEqual(Set(NewAssignmentNotice.cloud(merged).map(\.id)).count, 2)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = CourseBusinessCacheStorage(directory: directory, enabled: true)
        let scope = try storage.scope(kind: .assignments, owner: "ucloud")
        let value = CourseBusinessCachedValue(schemaVersion: 1, scope: scope, fetchedAt: "2026-09-14T11:00:00Z",
            partial: false, payload: merged)
        try storage.save(value, kind: .assignments, maximumBytes: 4096)
        let restored = try storage.load(kind: .assignments, scope: scope, maximumBytes: 4096, as: [AssignmentDeadlineItem].self)
        XCTAssertEqual(restored?.payload, merged)
    }
    func testContestMirrorWinsOnlyWhenItsGenerationTimeIsNewer() async throws {
        let primary = contestFeedData(id: "github", generatedAt: "2026-10-01T08:00:00Z")
        let newerMirror = contestFeedData(
            id: "mirror", generatedAt: "2026-10-01T17:00:00+08:00"
        )
        let selectedMirror = try await loadContestWithFixtures(
            primary: primary,
            mirror: newerMirror
        )
        XCTAssertEqual(selectedMirror.contest?.source, CalendarDeadlineSources.mirror)
        XCTAssertEqual(selectedMirror.contest?.itemsByDate["2026-10-02"]?.map(\.id), ["mirror"])
        XCTAssertEqual(selectedMirror.contest?.usedBackup, true)

        let sameTimeMirror = contestFeedData(
            id: "mirror", generatedAt: "2026-10-01T16:00:00+08:00"
        )
        let selectedPrimary = try await loadContestWithFixtures(
            primary: primary,
            mirror: sameTimeMirror
        )
        XCTAssertEqual(selectedPrimary.contest?.source, CalendarDeadlineSources.primary)
        XCTAssertEqual(selectedPrimary.contest?.itemsByDate["2026-10-02"]?.map(\.id), ["github"])
        XCTAssertEqual(selectedPrimary.contest?.usedBackup, false)

        let olderMirror = contestFeedData(
            id: "mirror", generatedAt: "2026-10-01T15:00:00+08:00"
        )
        let selectedNewerPrimary = try await loadContestWithFixtures(
            primary: primary,
            mirror: olderMirror
        )
        XCTAssertEqual(selectedNewerPrimary.contest?.source, CalendarDeadlineSources.primary)
    }

    func testContestMirrorRequiresValidVersionTimestampAndItems() async throws {
        let primary = contestFeedData(id: "github", generatedAt: "2026-10-01T08:00:00Z")
        let malformedMirror = Data(#"{"schema_version":"2.0","generated_at":"2026-10-02T00:00:00Z","timezone":"Asia/Shanghai","items":[]}"#.utf8)
        let selected = try await loadContestWithFixtures(
            primary: primary,
            mirror: malformedMirror
        )
        XCTAssertEqual(selected.contest?.source, CalendarDeadlineSources.primary)
        XCTAssertEqual(selected.contest?.itemsByDate["2026-10-02"]?.map(\.id), ["github"])

        let mirror = contestFeedData(id: "mirror", generatedAt: "2026-10-01T09:00:00Z")
        let invalidPrimary = Data(#"{"schema_version":"1.4","timezone":"Asia/Shanghai","items":[{}]}"#.utf8)
        let selectedAfterPrimaryFailure = try await loadContestWithFixtures(
            primary: invalidPrimary,
            mirror: mirror
        )
        XCTAssertEqual(selectedAfterPrimaryFailure.contest?.source, CalendarDeadlineSources.mirror)
        XCTAssertEqual(selectedAfterPrimaryFailure.contest?.itemsByDate["2026-10-02"]?.map(\.id), ["mirror"])

        let nonArrayMirror = Data(#"{"schema_version":"1.4","generated_at":"2026-10-02T00:00:00Z","timezone":"Asia/Shanghai","items":{}}"#.utf8)
        let selectedAfterBadItems = try await loadContestWithFixtures(
            primary: primary,
            mirror: nonArrayMirror
        )
        XCTAssertEqual(selectedAfterBadItems.contest?.source, CalendarDeadlineSources.primary)
    }

    func testNewerEmptyMirrorClearsObsoleteContestEvents() async throws {
        let primary = contestFeedData(id: "obsolete", generatedAt: "2026-10-01T08:00:00Z")
        let emptyMirror = Data(#"{"schema_version":"1.4","generated_at":"2026-10-01T09:00:00Z","timezone":"Asia/Shanghai","items":[]}"#.utf8)
        let selected = try await loadContestWithFixtures(primary: primary, mirror: emptyMirror)
        XCTAssertEqual(selected.contest?.source, CalendarDeadlineSources.mirror)
        XCTAssertEqual(selected.contest?.usedBackup, true)
        XCTAssertTrue(try XCTUnwrap(selected.contest).itemsByDate.isEmpty)
    }

    func testContestCandidateRejectsMoreThanFiveThousandItems() async throws {
        let primary = contestFeedData(id: "github", generatedAt: "2026-10-01T08:00:00Z")
        let oversizedMirror = try JSONSerialization.data(withJSONObject: [
            "schema_version": "1.4",
            "generated_at": "2026-10-01T09:00:00Z",
            "timezone": "Asia/Shanghai",
            "items": Array(repeating: ["id": "x"], count: 5_001),
        ])
        let selected = try await loadContestWithFixtures(
            primary: primary,
            mirror: oversizedMirror
        )
        XCTAssertEqual(selected.contest?.source, CalendarDeadlineSources.primary)
    }

    func testPublicTransferRejectsOversizedChunksWithMissingOrFalseLength() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundedPublicDeadlineURLProtocol.self]
        for path in ["missing-length", "lying-length", "declared-large"] {
            let source = try XCTUnwrap(URL(
                string: "https://where-to-study.cn/mock-deadline-\(path)"
            ))
            do {
                _ = try await PublicDeadlineClient.fetchData(
                    from: source,
                    allowedScheme: "https",
                    allowedHost: "where-to-study.cn",
                    configuration: configuration
                )
                XCTFail("Oversized response must be cancelled: \(path)")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("响应过大"),
                              "Unexpected \(path) error: \(error)")
            }
        }
        let small = try XCTUnwrap(URL(string: "https://where-to-study.cn/mock-deadline-small"))
        let data = try await PublicDeadlineClient.fetchData(
            from: small,
            allowedScheme: "https",
            allowedHost: "where-to-study.cn",
            configuration: configuration
        )
        XCTAssertEqual(data, Data("{}".utf8))
    }

    func testPublicTransferCancellationBeforeRegistrationResumesImmediately() async throws {
        BoundedPublicDeadlineURLProtocol.slowProbe.reset()
        let source = try XCTUnwrap(URL(
            string: "https://where-to-study.cn/mock-deadline-slow"
        ))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [BoundedPublicDeadlineURLProtocol.self]
            return try await PublicDeadlineClient.fetchData(
                from: source,
                allowedScheme: "https",
                allowedHost: "where-to-study.cn",
                configuration: configuration
            )
        }
        do {
            _ = try await task.value
            XCTFail("An already-cancelled task must not start a request")
        } catch is CancellationError {
            XCTAssertFalse(BoundedPublicDeadlineURLProtocol.slowProbe.started)
        }
    }

    func testPublicTransferCancellationDuringChunksStopsSession() async throws {
        BoundedPublicDeadlineURLProtocol.slowProbe.reset()
        let source = try XCTUnwrap(URL(
            string: "https://where-to-study.cn/mock-deadline-slow"
        ))
        let task = Task {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [BoundedPublicDeadlineURLProtocol.self]
            return try await PublicDeadlineClient.fetchData(
                from: source,
                allowedScheme: "https",
                allowedHost: "where-to-study.cn",
                configuration: configuration
            )
        }
        for _ in 0 ..< 100 where !BoundedPublicDeadlineURLProtocol.slowProbe.started {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(BoundedPublicDeadlineURLProtocol.slowProbe.started)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation must resume the pending transfer")
        } catch is CancellationError { }
        for _ in 0 ..< 100 where !BoundedPublicDeadlineURLProtocol.slowProbe.stopped {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(BoundedPublicDeadlineURLProtocol.slowProbe.stopped)
    }

    func testContestAPIBackupRemainsAvailableWhenBothStaticFeedsFail() async throws {
        let backup = contestFeedData(id: "api", generatedAt: "2026-10-01T07:00:00Z")
        let loaded = try await loadContestWithFixtures(
            primary: nil,
            mirror: Data(#"{"items":[]}"#.utf8),
            backup: backup
        )
        XCTAssertEqual(loaded.contest?.source, CalendarDeadlineSources.backup)
        XCTAssertEqual(loaded.contest?.itemsByDate["2026-10-02"]?.map(\.id), ["api"])
        XCTAssertEqual(loaded.contest?.usedBackup, true)
    }

    func testPublicDDLParserFiltersDateAndSupportedKinds() throws {
        let data = Data(#"""
        {
          "items":[
            {"id":"c1","name":"数据库竞赛","event_type":"competition","primary_deadline":"2026-08-22T18:00:00+08:00","organizer":"组委会","official_url":"https://example.com/c1"},
            {"id":"h1","name":"校园黑客松","event_type":"hackathon","primary_deadline":"2026-08-22T23:59:59+08:00"},
            {"id":"m1","name":"学术会议","event_type":"conference","primary_deadline":"2026-08-22T20:00:00+08:00","categories":["人工智能","计算机视觉"],"tags":["CCF A","学术会议"],"level":"CCF A","location":"Beijing","description":"会议简介","eligibility":"researchers","notes":"投稿前复核官网","status":"submission_open","region":"global","mode":"offline","archived":false,"source":{"name":"CCFDDL Open Deadlines","url":"https://ccfddl.com/conference/allconf.yml","source_type":"trusted_community","authority":4}},
            {"id":"j1","name":"期刊专题","event_type":"journal_special_issue","primary_deadline":"2026-08-22T21:00:00+08:00"},
            {"id":"p1","name":"预推免","event_type":"pre_admission","primary_deadline":"2026-08-22T22:00:00+08:00"},
            {"id":"s1","name":"夏令营","event_type":"summer_camp","primary_deadline":"2026-08-23T23:59:59+08:00"},
            {"id":"x1","name":"未知类型","event_type":"other","primary_deadline":"2026-08-22T12:00:00+08:00"}
          ]
        }
        """#.utf8)

        let parsed = try PublicDeadlineClient.parse(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertEqual(parsed.map(\.id), ["c1", "m1", "j1", "p1", "h1"])
        XCTAssertEqual(parsed.first?.officialURL?.scheme, "https")
        XCTAssertEqual(Set(parsed.map(\.kind)), Set([
            .competition, .conference, .journalSpecialIssue, .preAdmission, .hackathon,
        ]))
        let conference = try XCTUnwrap(parsed.first { $0.id == "m1" })
        XCTAssertEqual(conference.categories, ["人工智能", "计算机视觉"])
        XCTAssertEqual(conference.tags, ["CCF A", "学术会议"])
        XCTAssertEqual(conference.level, "CCF A")
        XCTAssertEqual(conference.location, "Beijing")
        XCTAssertEqual(conference.description, "会议简介")
        XCTAssertEqual(conference.eligibility, "researchers")
        XCTAssertEqual(conference.notes, "投稿前复核官网")
        XCTAssertEqual(conference.metadataSource?.name, "CCFDDL Open Deadlines")
        XCTAssertEqual(conference.metadataSource?.authority, 4)
        XCTAssertEqual(conference.status, "submission_open")
        XCTAssertEqual(conference.region, "global")
        XCTAssertEqual(conference.mode, "offline")
        XCTAssertFalse(conference.archived)
    }

    func testLegacyFavoriteSnapshotDecodesWithEmptyMetadataDefaults() throws {
        let data = Data(#"""
        {
          "id":"legacy",
          "name":"旧收藏",
          "kind":"competition",
          "source":"contest_ddl",
          "deadline":"2026-09-01T12:00:00+08:00"
        }
        """#.utf8)
        let item = try JSONDecoder().decode(PublicDeadlineItem.self, from: data)
        XCTAssertEqual(item.id, "legacy")
        XCTAssertEqual(item.categories, [])
        XCTAssertEqual(item.tags, [])
        XCTAssertFalse(item.archived)
        XCTAssertNil(item.metadataSource)
    }

    func testPublicDDLParserDropsPlainHTTPOfficialLink() throws {
        let data = Data(#"""
        {"items":[{"id":"c1","name":"竞赛","event_type":"competition","primary_deadline":"2026-08-22T18:00:00+08:00","official_url":"http://example.com"}]}
        """#.utf8)
        let parsed = try PublicDeadlineClient.parse(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertNil(parsed.first?.officialURL)
    }

    func testSchoolNoticeParserExpandsAllDeadlinesOnSelectedDay() throws {
        let data = Data(#"""
        {
          "items":[{
            "id":"bupt-ucloud-1",
            "name":"校内创新竞赛",
            "deadlines":[
              {"date":"2026-08-22T10:00:00+08:00","label":"材料提交"},
              {"date":"2026-08-23T23:59:59+08:00","label":"报名截止"}
            ],
            "source":"北京邮电大学教学云平台",
            "source_url":"https://ucloud.bupt.edu.cn/#/consulting?type=1&id=1"
          }]
        }
        """#.utf8)

        let parsed = try PublicDeadlineClient.parseSchoolNotices(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.kind, .competition)
        XCTAssertEqual(parsed.first?.source, .schoolNotice)
        XCTAssertEqual(parsed.first?.organizer, "北京邮电大学教学云平台 · 材料提交")
        XCTAssertEqual(parsed.first?.officialURL?.host, "ucloud.bupt.edu.cn")
    }

    func testBatchParsersReuseOnePayloadAcrossVisibleDates() throws {
        let contestData = Data(#"""
        {"items":[
          {"id":"c1","name":"竞赛一","event_type":"competition","primary_deadline":"2026-08-22T18:00:00+08:00"},
          {"id":"c2","name":"竞赛二","event_type":"competition","primary_deadline":"2026-08-23T18:00:00+08:00"}
        ]}
        """#.utf8)
        let parsed = try PublicDeadlineClient.parse(
            data: contestData,
            requestedDates: ["2026-08-22", "2026-08-23"]
        )

        XCTAssertEqual(parsed["2026-08-22"]?.map(\.id), ["c1"])
        XCTAssertEqual(parsed["2026-08-23"]?.map(\.id), ["c2"])
    }

    @MainActor
    func testStoreLoadsVisiblePublicDatesThroughOneBatchRequest() async {
        let recorder = BatchDeadlineRecorder()
        let store = CalendarDeadlineStore(client: BatchDeadlineClient(recorder: recorder))
        let dates = ["2026-08-22", "2026-08-23", "2026-08-24"]

        await store.loadPublic(dates: dates, sampleMode: false)

        let batches = await recorder.batches
        XCTAssertEqual(batches, [dates])
        XCTAssertEqual(Set(store.publicByDate.keys), Set(dates))
    }

    @MainActor
    func testRepeatedStartupPrewarmLoadsFullFeedOnlyOnce() async {
        let recorder = PublicFullFeedRecorder(feed: loadedPublicDeadlineFeed())
        let client = PublicDeadlineClient(feedLoader: { try await recorder.load() })
        let store = CalendarDeadlineStore(client: client)

        let firstStartupTask = Task { @MainActor in
            await store.prewarmPublicIfNeeded(
                publicDeadlinesEnabled: true,
                sampleMode: false
            )
        }
        let repeatedStartupTask = Task { @MainActor in
            await store.prewarmPublicIfNeeded(
                publicDeadlinesEnabled: true,
                sampleMode: false
            )
        }
        await firstStartupTask.value
        await repeatedStartupTask.value

        let invocationCount = await recorder.invocationCount
        XCTAssertEqual(invocationCount, 1)
        XCTAssertEqual(
            store.publicByDate["2026-08-22"]?.items.map(\.id),
            ["contest-august"]
        )
        XCTAssertEqual(
            store.publicByDate["2026-09-12"]?.items.map(\.id),
            ["school:september"]
        )
    }

    func testManualPublicRefreshBypassesFreshFullFeedCache() async throws {
        let recorder = PublicFullFeedRecorder(feed: loadedPublicDeadlineFeed())
        let client = PublicDeadlineClient(feedLoader: { try await recorder.load() })

        _ = try await client.prewarm()
        _ = try await client.prewarm()
        let prewarmCount = await recorder.invocationCount
        XCTAssertEqual(prewarmCount, 1)

        _ = try await client.refresh()
        let refreshCount = await recorder.invocationCount
        XCTAssertEqual(refreshCount, 2)
    }

    @MainActor
    func testMonthPagingReusesWarmedFullFeedWithoutAnotherLoad() async {
        let recorder = PublicFullFeedRecorder(feed: loadedPublicDeadlineFeed())
        let client = PublicDeadlineClient(feedLoader: { try await recorder.load() })
        let store = CalendarDeadlineStore(client: client)

        await store.prewarmPublicIfNeeded(
            publicDeadlinesEnabled: true,
            sampleMode: false
        )
        await store.loadPublic(
            dates: ["2026-08-22", "2026-09-12", "2026-10-01"],
            sampleMode: false
        )

        let invocationCount = await recorder.invocationCount
        XCTAssertEqual(invocationCount, 1)
        XCTAssertEqual(store.publicByDate["2026-08-22"]?.items.count, 1)
        XCTAssertEqual(store.publicByDate["2026-09-12"]?.items.count, 1)
        XCTAssertEqual(store.publicByDate["2026-10-01"]?.items, [])
    }

    @MainActor
    func testCancelledViewTaskDoesNotAbandonSharedPublicRangeLoad() async {
        let client = SuspendedPublicDeadlineClient()
        let store = CalendarDeadlineStore(client: client)
        let dates = ["2026-08-22", "2026-08-23"]
        let originalViewTask = Task {
            await store.loadPublic(dates: dates, sampleMode: false)
        }
        await client.waitUntilStarted()

        originalViewTask.cancel()
        await store.loadPublic(dates: dates, sampleMode: false)
        await client.complete(dates: dates)
        await originalViewTask.value

        XCTAssertEqual(Set(store.publicByDate.keys), Set(dates))
        XCTAssertTrue(store.loadingPublicDates.isEmpty)
        let invocationCount = await client.invocationCount
        XCTAssertEqual(invocationCount, 1)
    }

    func testAssignmentParserSupportsConfirmedCourseListContract() throws {
        let data = Data(#"""
        {
          "data":{
            "records":[
              {"id":7,"assignmentTitle":"第四次作业","siteName":"神经网络与深度学习","assignmentEndTime":"2026-06-30 23:59:00","assignmentStatus":99},
              {"id":8,"assignmentTitle":"第三次作业","assignmentEndTime":"2026-06-21 23:59:00","assignmentStatus":0}
            ]
          }
        }
        """#.utf8)
        let parsed = try AssignmentDeadlineParser.parse(
            data: data,
            requestedDate: "2026-06-30"
        )
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.title, "第四次作业")
        XCTAssertEqual(parsed.first?.courseName, "神经网络与深度学习")
        XCTAssertEqual(parsed.first?.status, "未提交")
    }

    func testAssignmentParserSupportsHomepageUndoneContract() throws {
        let data = Data(#"""
        {
          "data":{
            "undoneList":[
              {"activityId":"a1","activityName":"课程作业","type":3,"endTime":"2026-08-22 18:00:00"},
              {"activityId":"q1","activityName":"课程测验","type":4,"endTime":"2026-08-22 20:00:00"}
            ]
          }
        }
        """#.utf8)
        let parsed = try AssignmentDeadlineParser.parse(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertEqual(parsed.map(\.id), ["a1"])
    }

    func testUCloudCASExecutionParserSupportsAttributeOrderAndEntities() {
        XCTAssertEqual(
            UCloudAssignmentClient.parseExecution(
                #"<input value='e1&amp;s1' type='hidden' name='execution'>"#
            ),
            "e1&s1"
        )
        XCTAssertEqual(
            UCloudAssignmentClient.parseExecution(#"<input name=execution value=token-2>"#),
            "token-2"
        )
    }

    func testUCloudTicketRedirectRequiresPinnedHTTPSHost() {
        XCTAssertEqual(
            UCloudAssignmentClient.ticket(
                from: "https://ucloud.bupt.edu.cn/?ticket=ST-test"
            ),
            "ST-test"
        )
        XCTAssertNil(UCloudAssignmentClient.ticket(
            from: "http://ucloud.bupt.edu.cn/?ticket=ST-test"
        ))
        XCTAssertNil(UCloudAssignmentClient.ticket(
            from: "https://evil.example/?ticket=ST-test"
        ))
    }

    func testAssignmentParserInjectsCourseNameFromCourseList() {
        let root: [String: Any] = [
            "data": [
                "records": [[
                    "id": "a1",
                    "assignmentTitle": "作业一",
                    "assignmentEndTime": "2026-08-22 23:59:00",
                    "assignmentStatus": 99
                ]]
            ]
        ]
        let items = AssignmentDeadlineParser.parseAll(
            root: root,
            courseNameOverride: "示例课程"
        )
        XCTAssertEqual(items.first?.courseName, "示例课程")
    }

    #if os(macOS)
    func testAcademicAndConcurrentAssignmentReadsShareOneKeychainLookup() async throws {
        let item = AcademicItemProbe()
        let cache = CourseBusinessCacheStorage(directory: nil, enabled: false)
        let store = MacAcademicCredentialStore(item: item, cache: cache)
        let provider = ControlledUCloudFetch()
        let selection = FlightSelectionRecorder()
        let client = UCloudAssignmentClient(credentialStore: store, fetchAll: { try await provider.fetch(credentials: $0) },
            flightSelectionObserver: { leader in Task { await selection.record(isLeader: leader) } },
            businessCache: cache)
        let academic = try XCTUnwrap(store.load())
        async let first = client.fetchAssignmentResult(force: true)
        async let second = client.fetchAssignmentResult(force: true)
        await selection.waitUntilCount(2)
        await provider.waitUntilInvocationCount(1)
        await provider.complete(invocation: 1, with: [])
        let results = try await (first, second)
        let restored = try await client.cachedAssignmentResult()
        XCTAssertEqual(results.0.fetchedAt, results.1.fetchedAt)
        XCTAssertEqual(restored?.fetchedAt, results.0.fetchedAt)
        XCTAssertEqual(try store.load(), academic)
        let count = await provider.invocationCount
        XCTAssertEqual(count, 1)
        XCTAssertEqual(item.readCounts, [1, 0])
    }

    func testAcademicAuthorizationDenialStopsAllAutomaticRetries() async throws {
        let item = AcademicItemProbe(refused: true)
        let cache = CourseBusinessCacheStorage(directory: nil, enabled: false)
        let store = MacAcademicCredentialStore(item: item, cache: cache)
        let client = UCloudAssignmentClient(credentialStore: store, fetchAll: { _ in
            XCTFail("Paused sources must not log in")
            return []
        }, businessCache: cache)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.reauthorize())
        await client.launchWarmOnce()
        _ = try? await client.cachedCourseResult()
        _ = try? await client.cachedAssignmentResult()
        _ = try? await client.fetchAssignmentResult(force: true)
        XCTAssertTrue(store.isPaused)
        XCTAssertEqual(item.readCounts, [1, 1])
        item.allowOnce()
        let recovered = try XCTUnwrap(store.reauthorize())
        XCTAssertFalse(store.isPaused)
        XCTAssertEqual(try cache.ucloudCredentialBinding(store: store).0, recovered)
        XCTAssertThrowsError(try store.reauthorize())
        XCTAssertEqual(item.readCounts, [1, 2])
    }

    func testAuthorizationDoesNotHoldCacheOrSurviveAccountMutation() async throws {
        let cache = CourseBusinessCacheStorage(directory: nil, enabled: false)
        let item = AcademicItemProbe(refused: true)
        let store = MacAcademicCredentialStore(item: item, cache: cache)
        XCTAssertThrowsError(try store.load())
        let pending = expectation(description: "manual read reached the isolated item")
        let release = DispatchSemaphore(value: 0)
        item.allowOnce {
            pending.fulfill()
            _ = release.wait(timeout: .now() + 5)
        }
        let task = Task.detached { try store.reauthorize() }
        await fulfillment(of: [pending], timeout: 2)
        XCTAssertThrowsError(try store.reauthorize())
        XCTAssertThrowsError(try cache.ucloudCredentialBinding(store: store))
        let independent = try cache.scope(kind: .qmplus, owner: "legacy")
        try cache.mutateUCloudCredentials { try store.clear() }
        release.signal()
        do { _ = try await task.value; XCTFail("Late prompt restored a cleared account") }
        catch is CancellationError {}
        XCTAssertNil(try store.load())
        XCTAssertTrue(cache.isCurrent(independent, kind: .qmplus))
        XCTAssertEqual(item.readCounts, [2, 1])
    }

    func testReauthorizationRestoresOnlyVerifiedCourseCacheWithOriginalTime() async throws {
        for sameOwner in [true, false] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let cache = CourseBusinessCacheStorage(directory: directory, enabled: true)
            let scope = try cache.scope(kind: .courses, owner: "ucloud")
            let originalTime = "2025-01-01T08:00:00Z"
            let courses = [TeachingCloudCourse(id: "fixture", name: "Fixture course")]
            try cache.save(CourseBusinessCachedValue(schemaVersion: 1, scope: scope, fetchedAt: originalTime,
                partial: false, payload: courses), kind: .courses, maximumBytes: 4096)
            let item = AcademicItemProbe(refused: true)
            let store = MacAcademicCredentialStore(item: item, cache: cache)
            let client = UCloudAssignmentClient(credentialStore: store, fetchAll: { _ in [] }, businessCache: cache)
            let denied = try? await client.cachedCourseResult()
            XCTAssertNil(denied)
            XCTAssertTrue(store.isPaused)
            item.allowOnce()
            let knownAccount = sameOwner ? item.fixtureAccount : UUID().uuidString
            _ = try store.reauthorize(knownAccountKey: CourseDeletionLogic.accountKey(knownAccount))
            let result = try await client.cachedCourseResult()
            XCTAssertEqual(cache.isCurrent(scope, kind: .courses), sameOwner)
            if sameOwner {
                XCTAssertEqual(result?.courses, courses)
                XCTAssertEqual(result?.fetchedAt, QMplusSnapshotPolicy.utcDate(originalTime))
            } else {
                XCTAssertNil(result)
            }
        }
    }

    func testCredentialSnapshotExpiresAndCannotCrossEpochOrPasswordChanges() throws {
        let cache = CourseBusinessCacheStorage(directory: nil, enabled: false)
        let item = AcademicItemProbe()
        let store = MacAcademicCredentialStore(item: item, cache: cache, now: { item.instant })
        let initial = try XCTUnwrap(store.load())
        item.advanceTime()
        XCTAssertEqual(try store.load(), initial)
        XCTAssertEqual(item.readCounts, [2, 0])
        let changed = Credentials(account: initial.account, password: UUID().uuidString)
        try cache.mutateUCloudCredentials { try store.save(changed) }
        XCTAssertEqual(try cache.ucloudCredentialBinding(store: store).0, changed)
        let switched = Credentials(account: UUID().uuidString, password: UUID().uuidString)
        try cache.mutateUCloudCredentials { item.save(switched) }
        XCTAssertEqual(try store.load(), switched)
        store.setSampleMode(true)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.reauthorize())
        XCTAssertThrowsError(try store.save(initial))
        XCTAssertThrowsError(try store.clear())
        XCTAssertEqual(item.readCounts, [4, 0])
        store.setSampleMode(false)
        XCTAssertEqual(try store.load(), switched)
        XCTAssertEqual(item.readCounts, [5, 0])
    }
    #endif

    func testUCloudConcurrentDatesShareOneAccountWideFetchAll() async throws {
        let provider = ControlledUCloudFetch()
        let selection = FlightSelectionRecorder()
        let client = UCloudAssignmentClient(
            credentialStore: StaticDeadlineCredentialStore(),
            fetchAll: { credentials in
                try await provider.fetch(credentials: credentials)
            },
            flightSelectionObserver: { isLeader in
                Task { await selection.record(isLeader: isLeader) }
            }
        )
        let first = Task { try await client.fetch(date: "2026-08-22") }
        await provider.waitUntilInvocationCount(1)
        let second = Task { try await client.fetch(date: "2026-08-23") }

        await selection.waitUntilCount(2)
        let leadership = await selection.values
        XCTAssertEqual(leadership.filter { $0 }.count, 1)
        XCTAssertEqual(leadership.filter { !$0 }.count, 1)
        let invocationCountBeforeCompletion = await provider.invocationCount
        XCTAssertEqual(invocationCountBeforeCompletion, 1)

        await provider.complete(
            invocation: 1,
            with: [
                assignment(id: "first", deadline: "2026-08-22 18:00:00"),
                assignment(id: "second", deadline: "2026-08-23 19:00:00")
            ]
        )
        let firstItems = try await first.value
        let secondItems = try await second.value
        XCTAssertEqual(firstItems.map(\.id), ["first"])
        XCTAssertEqual(secondItems.map(\.id), ["second"])
        let invocationCountAfterCompletion = await provider.invocationCount
        XCTAssertEqual(invocationCountAfterCompletion, 1)
    }

    func testUCloudUsesSeparatePasswordAndInvalidatesCacheAfterSameAccountPasswordChange() async throws {
        let store = MutableDeadlineCredentialStore(Credentials(account: "a", password: "academic", teachingCloudPassword: "cloud"))
        let recorder = DeadlineCredentialRecorder()
        let client = UCloudAssignmentClient(credentialStore: store, fetchAll: { credentials in
            await recorder.record(credentials)
            return []
        })
        _ = try await client.fetch(date: "2026-09-07")
        _ = try await client.fetch(date: "2026-09-08")
        let first = await recorder.values
        XCTAssertEqual(first, [Credentials(account: "a", password: "cloud")])
        try store.save(Credentials(account: "a", password: "academic", teachingCloudPassword: "new-cloud"))
        _ = try await client.fetch(date: "2026-09-07")
        try store.save(Credentials(account: "a", password: "academic"))
        _ = try await client.fetch(date: "2026-09-07")
        let values = await recorder.values
        XCTAssertEqual(values.map(\.password), ["cloud", "new-cloud", "academic"])
    }

    func testUCloudRejectsOldPasswordResultEvenBeforeAnotherFetchStarts() async throws {
        let store = MutableDeadlineCredentialStore(Credentials(account: "a", password: "academic", teachingCloudPassword: "cloud"))
        let provider = ControlledUCloudFetch()
        let client = UCloudAssignmentClient(credentialStore: store, fetchAll: { credentials in
            try await provider.fetch(credentials: credentials)
        })
        let request = Task { try await client.fetch(date: "2026-08-23") }
        await provider.waitUntilInvocationCount(1)
        try store.save(Credentials(account: "a", password: "academic", teachingCloudPassword: "new-cloud"))
        await provider.complete(invocation: 1, with: [assignment(id: "old", deadline: "2026-08-23 08:00:00")])
        do {
            _ = try await request.value
            XCTFail("A result from the previous password must be discarded")
        } catch is CancellationError { }
    }

    func testUCloudBatchFiltersSeveralVisibleDatesAfterOneAccountWideFetch() async throws {
        let provider = ControlledUCloudFetch()
        let client = UCloudAssignmentClient(
            credentialStore: StaticDeadlineCredentialStore(),
            fetchAll: { credentials in
                try await provider.fetch(credentials: credentials)
            }
        )
        let request = Task {
            try await client.fetch(dates: ["2026-08-22", "2026-08-23", "2026-08-24"])
        }
        await provider.waitUntilInvocationCount(1)
        await provider.complete(
            invocation: 1,
            with: [
                assignment(id: "first", deadline: "2026-08-22 18:00:00"),
                assignment(id: "second", deadline: "2026-08-23 19:00:00")
            ]
        )

        let itemsByDate = try await request.value
        XCTAssertEqual(itemsByDate["2026-08-22"]?.map(\.id), ["first"])
        XCTAssertEqual(itemsByDate["2026-08-23"]?.map(\.id), ["second"])
        XCTAssertEqual(itemsByDate["2026-08-24"], [])
        let invocationCount = await provider.invocationCount
        XCTAssertEqual(invocationCount, 1)
    }

    func testUCloudResetInvalidatesOldFlightAndPreventsItsCacheWriteBack() async throws {
        let provider = ControlledUCloudFetch()
        let client = UCloudAssignmentClient(
            credentialStore: StaticDeadlineCredentialStore(),
            fetchAll: { credentials in
                try await provider.fetch(credentials: credentials)
            }
        )
        let oldRequest = Task { try await client.fetch(date: "2026-08-23") }
        await provider.waitUntilInvocationCount(1)

        await client.reset()
        let refreshedRequest = Task { try await client.fetch(date: "2026-08-23") }
        await provider.waitUntilInvocationCount(2)
        await provider.complete(
            invocation: 2,
            with: [assignment(id: "new", deadline: "2026-08-23 09:00:00")]
        )
        let refreshed = try await refreshedRequest.value
        XCTAssertEqual(refreshed.map(\.id), ["new"])

        await provider.complete(
            invocation: 1,
            with: [assignment(id: "old", deadline: "2026-08-23 08:00:00")]
        )
        do {
            _ = try await oldRequest.value
            XCTFail("已清空的旧请求不应再交付结果")
        } catch is CancellationError {
            // Expected: reset invalidates both the shared task and its eventual write-back.
        }

        let cached = try await client.fetch(date: "2026-08-23")
        XCTAssertEqual(cached.map(\.id), ["new"])
        let finalInvocationCount = await provider.invocationCount
        XCTAssertEqual(finalInvocationCount, 2)
    }

    @MainActor
    func testClearingAssignmentsDiscardsAnOlderInFlightResponse() async {
        let client = SuspendedAssignmentClient()
        let store = CalendarDeadlineStore(assignmentClient: client)
        let request = Task {
            await store.loadAssignments(date: "2026-08-22", sampleMode: false)
        }

        await client.waitUntilStarted()
        store.clearAssignments()
        await client.complete(with: [
            AssignmentDeadlineItem(
                id: "old-account-assignment",
                title: "旧账号作业",
                courseName: "旧账号课程",
                deadline: "2026-08-22 23:59:00",
                status: "未提交"
            )
        ])
        await request.value

        XCTAssertTrue(store.assignmentsByDate.isEmpty)
        XCTAssertTrue(store.assignmentUnavailableByDate.isEmpty)
        XCTAssertTrue(store.loadingAssignmentDates.isEmpty)
    }

    @MainActor
    func testStoreLoadsSwitchesAndClearsCustomFeedIndependently() async throws {
        let firstURL = try XCTUnwrap(URL(string: "https://example.com/first.json"))
        let secondURL = try XCTUnwrap(URL(string: "https://example.com/second.json"))
        let store = CalendarDeadlineStore(
            assignmentClient: EmptyAssignmentDeadlineClient(),
            customClientFactory: { StubCustomDeadlineClient(sourceURL: $0) }
        )

        await store.prewarmCustomIfNeeded(
            sourceURL: firstURL,
            dates: ["2026-09-18"],
            sampleMode: false
        )
        XCTAssertEqual(store.customByDate["2026-09-18"]?.items.first?.id, "first.json")
        XCTAssertEqual(store.publicItems(for: "2026-09-18").count, 1)
        XCTAssertEqual(store.customSourceMetadata?.sourceName, "Stub")

        await store.loadCustom(dates: ["2026-09-18"], sourceURL: secondURL)
        XCTAssertEqual(store.customByDate["2026-09-18"]?.items.first?.id, "second.json")

        await store.loadCalendarEvents(
            dates: ["2026-09-18"],
            sampleMode: false,
            includesPublicDeadlines: false,
            customSourceURL: nil
        )
        XCTAssertTrue(store.customByDate.isEmpty)
        XCTAssertNil(store.customSourceMetadata)
    }

    @MainActor
    func testFailedPublicPrewarmDoesNotRetryNetworkDuringDatePaging() async {
        let client = FailedPrewarmDeadlineClient()
        let store = CalendarDeadlineStore(client: client)

        await store.prewarmPublicIfNeeded(publicDeadlinesEnabled: true, sampleMode: false)
        await store.loadPublic(dates: ["2026-09-18"], sampleMode: false)

        XCTAssertNotNil(store.publicErrors["2026-09-18"])
        let fetchInvocationCount = await client.fetchInvocationCount
        let prewarmInvocationCount = await client.prewarmInvocationCount
        XCTAssertEqual(fetchInvocationCount, 0)
        XCTAssertEqual(prewarmInvocationCount, 1)
    }
}

private func contestFeedData(id: String, generatedAt: String) -> Data {
    Data("""
    {
      "schema_version":"1.4",
      "generated_at":"\(generatedAt)",
      "timezone":"Asia/Shanghai",
      "items":[{
        "id":"\(id)",
        "name":"测试竞赛",
        "event_type":"competition",
        "primary_deadline":"2026-10-02T18:00:00+08:00"
      }]
    }
    """.utf8)
}

private func loadContestWithFixtures(
    primary: Data?,
    mirror: Data?,
    backup: Data? = nil
) async throws -> LoadedPublicDeadlineFeed {
    try await PublicDeadlineClient.loadFullFeed { url in
        switch url {
        case CalendarDeadlineSources.primary:
            guard let primary else { throw CalendarDeadlineError.service("primary unavailable") }
            return primary
        case CalendarDeadlineSources.mirror:
            guard let mirror else { throw CalendarDeadlineError.service("mirror unavailable") }
            return mirror
        case CalendarDeadlineSources.backup:
            guard let backup else { throw CalendarDeadlineError.service("backup should not run") }
            return backup
        case CalendarDeadlineSources.schoolNotices:
            return Data(#"{"items":[]}"#.utf8)
        default:
            throw CalendarDeadlineError.service("unexpected source")
        }
    }
}

private final class BoundedPublicDeadlineURLProtocol: URLProtocol {
    static let slowProbe = DeadlineTransferProbe()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path.hasPrefix("/mock-deadline-") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let kind = url.lastPathComponent
        let headers: [String: String]
        switch kind {
        case "mock-deadline-lying-length": headers = ["Content-Length": "2"]
        case "mock-deadline-declared-large":
            headers = ["Content-Length": String(CalendarDeadlineSources.maximumPayloadBytes + 1)]
        case "mock-deadline-small": headers = ["Content-Length": "2"]
        default: headers = [:]
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if kind == "mock-deadline-slow" {
            Self.slowProbe.markStarted()
            client?.urlProtocol(self, didLoad: Data("{".utf8))
            return
        } else if kind == "mock-deadline-small" {
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
        } else {
            let chunk = Data(repeating: 0x41, count: 512 * 1024)
            for _ in 0 ..< 9 {
                client?.urlProtocol(self, didLoad: chunk)
            }
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        if request.url?.lastPathComponent == "mock-deadline-slow" {
            Self.slowProbe.markStopped()
        }
    }
}

private final class DeadlineTransferProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var didStart = false
    private var didStop = false

    var started: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didStart
    }

    var stopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didStop
    }

    func reset() {
        lock.lock()
        didStart = false
        didStop = false
        lock.unlock()
    }

    func markStarted() {
        lock.lock()
        didStart = true
        lock.unlock()
    }

    func markStopped() {
        lock.lock()
        didStop = true
        lock.unlock()
    }
}

private actor PublicFullFeedRecorder {
    private(set) var invocationCount = 0
    private let feed: LoadedPublicDeadlineFeed

    init(feed: LoadedPublicDeadlineFeed) {
        self.feed = feed
    }

    func load() async throws -> LoadedPublicDeadlineFeed {
        invocationCount += 1
        await Task.yield()
        return feed
    }
}

private func loadedPublicDeadlineFeed() -> LoadedPublicDeadlineFeed {
    let august = PublicDeadlineItem(
        id: "contest-august",
        name: "八月竞赛",
        kind: .competition,
        source: .contestDDL,
        deadline: "2026-08-22T18:00:00+08:00",
        organizer: nil,
        officialURL: nil
    )
    let september = PublicDeadlineItem(
        id: "school:september",
        name: "九月校内竞赛通知",
        kind: .competition,
        source: .schoolNotice,
        deadline: "2026-09-12T23:59:00+08:00",
        organizer: "北京邮电大学教学云平台 · 报名截止",
        officialURL: nil
    )
    return LoadedPublicDeadlineFeed(
        contest: LoadedPublicDeadlineFeed.ContestFeed(
            itemsByDate: ["2026-08-22": [august]],
            source: CalendarDeadlineSources.primary,
            usedBackup: false
        ),
        schoolItemsByDate: ["2026-09-12": [september]]
    )
}

private actor BatchDeadlineRecorder {
    private(set) var batches = [[String]]()

    func record(_ dates: [String]) {
        batches.append(dates)
    }
}

private actor SuspendedPublicDeadlineClient: PublicDeadlineFetching {
    private(set) var invocationCount = 0
    private var startedWaiters = [CheckedContinuation<Void, Never>]()
    private var continuation: CheckedContinuation<[String: PublicDeadlineSnapshot], Error>?

    func fetch(date: String) async throws -> PublicDeadlineSnapshot {
        let snapshots = try await fetch(dates: [date])
        guard let snapshot = snapshots[date] else {
            throw CalendarDeadlineError.service("missing test snapshot")
        }
        return snapshot
    }

    func fetch(dates _: [String]) async throws -> [String: PublicDeadlineSnapshot] {
        invocationCount += 1
        startedWaiters.forEach { $0.resume() }
        startedWaiters.removeAll()
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilStarted() async {
        guard invocationCount == 0 else { return }
        await withCheckedContinuation { continuation in
            startedWaiters.append(continuation)
        }
    }

    func complete(dates: [String]) {
        continuation?.resume(returning: Dictionary(uniqueKeysWithValues: dates.map { date in
            (
                date,
                PublicDeadlineSnapshot(
                    date: date,
                    items: [],
                    source: CalendarDeadlineSources.primary,
                    usedBackup: false
                )
            )
        }))
        continuation = nil
    }
}

private struct BatchDeadlineClient: PublicDeadlineFetching {
    let recorder: BatchDeadlineRecorder

    func fetch(date: String) async throws -> PublicDeadlineSnapshot {
        let snapshots = try await fetch(dates: [date])
        return try XCTUnwrap(snapshots[date])
    }

    func fetch(dates: [String]) async throws -> [String: PublicDeadlineSnapshot] {
        await recorder.record(dates)
        return Dictionary(uniqueKeysWithValues: dates.map { date in
            (
                date,
                PublicDeadlineSnapshot(
                    date: date,
                    items: [],
                    source: CalendarDeadlineSources.primary,
                    usedBackup: false
                )
            )
        })
    }
}

#if os(macOS)
private final class AcademicItemProbe: AcademicCredentialItem, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Credentials? = Credentials(account: UUID().uuidString, password: UUID().uuidString)
    private var refused: Bool
    private var reads = [0, 0]
    private var waitForDecision: (@Sendable () -> Void)?
    private var time = ContinuousClock.now

    init(refused: Bool = false) { self.refused = refused }
    var fixtureAccount: String { lock.withLock { value?.account ?? "" } }
    var readCounts: [Int] { lock.withLock { reads } }
    var instant: ContinuousClock.Instant { lock.withLock { time } }
    func advanceTime() { lock.withLock { time = time.advanced(by: .seconds(301)) } }
    func allowOnce(_ wait: @escaping @Sendable () -> Void = {}) {
        lock.withLock { waitForDecision = wait }
    }

    func load() throws -> Credentials? {
        try lock.withLock {
            reads[0] += 1
            if refused { throw CredentialStoreError.keychain(errSecInteractionNotAllowed) }
            return value
        }
    }

    func loadInteractively() throws -> Credentials? {
        let (result, wait) = try lock.withLock {
            reads[1] += 1
            guard let waitForDecision else { throw CredentialStoreError.keychain(errSecUserCanceled) }
            self.waitForDecision = nil
            return (value, waitForDecision)
        }
        wait()
        return result
    }

    func save(_ credentials: Credentials) { lock.withLock { value = credentials; refused = false } }
    func clear() { lock.withLock { value = nil; refused = false } }
}
#endif

private struct StaticDeadlineCredentialStore: CredentialStoring {
    func load() throws -> Credentials? {
        Credentials(account: "2023000000", password: "password")
    }

    func save(_: Credentials) throws {}
    func clear() throws {}
}

private final class MutableDeadlineCredentialStore: CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var credentials: Credentials?
    init(_ credentials: Credentials) { self.credentials = credentials }
    func load() throws -> Credentials? { lock.withLock { credentials } }
    func save(_ credentials: Credentials) throws { lock.withLock { self.credentials = credentials } }
    func clear() throws { lock.withLock { credentials = nil } }
}

private actor DeadlineCredentialRecorder {
    private(set) var values = [Credentials]()
    func record(_ credentials: Credentials) { values.append(credentials) }
}

private actor ControlledUCloudFetch {
    private(set) var invocationCount = 0
    private var invocationWaiters = [(count: Int, continuation: CheckedContinuation<Void, Never>)]()
    private var continuations = [
        Int: CheckedContinuation<[AssignmentDeadlineItem], Error>
    ]()

    func fetch(credentials _: Credentials) async throws -> [AssignmentDeadlineItem] {
        invocationCount += 1
        let invocation = invocationCount
        let ready = invocationWaiters.filter { $0.count <= invocationCount }
        invocationWaiters.removeAll { $0.count <= invocationCount }
        ready.forEach { $0.continuation.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            continuations[invocation] = continuation
        }
    }

    func waitUntilInvocationCount(_ count: Int) async {
        guard invocationCount < count else { return }
        await withCheckedContinuation { continuation in
            invocationWaiters.append((count, continuation))
        }
    }

    func complete(invocation: Int, with items: [AssignmentDeadlineItem]) {
        continuations.removeValue(forKey: invocation)?.resume(returning: items)
    }
}

private actor FlightSelectionRecorder {
    private(set) var values = [Bool]()
    private var waiters = [(count: Int, continuation: CheckedContinuation<Void, Never>)]()

    func record(isLeader: Bool) {
        values.append(isLeader)
        let ready = waiters.filter { $0.count <= values.count }
        waiters.removeAll { $0.count <= values.count }
        ready.forEach { $0.continuation.resume() }
    }

    func waitUntilCount(_ count: Int) async {
        guard values.count < count else { return }
        await withCheckedContinuation { continuation in
            waiters.append((count, continuation))
        }
    }
}

private func assignment(id: String, deadline: String) -> AssignmentDeadlineItem {
    AssignmentDeadlineItem(
        id: id,
        title: id,
        courseName: "course",
        deadline: deadline,
        status: "未提交"
    )
}

private actor SuspendedAssignmentClient: AssignmentDeadlineFetching {
    private var started = false
    private var startedWaiters = [CheckedContinuation<Void, Never>]()
    private var fetchContinuation: CheckedContinuation<[AssignmentDeadlineItem], Error>?

    func fetch(date _: String) async throws -> [AssignmentDeadlineItem] {
        started = true
        startedWaiters.forEach { $0.resume() }
        startedWaiters.removeAll()
        return try await withCheckedThrowingContinuation { continuation in
            fetchContinuation = continuation
        }
    }

    func reset() async {}

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startedWaiters.append(continuation)
        }
    }

    func complete(with items: [AssignmentDeadlineItem]) {
        fetchContinuation?.resume(returning: items)
        fetchContinuation = nil
    }
}

private struct EmptyAssignmentDeadlineClient: AssignmentDeadlineFetching {
    func fetch(date _: String) async throws -> [AssignmentDeadlineItem] { [] }
    func reset() async {}
}

private struct StubCustomDeadlineClient: CustomDeadlineFeedFetching {
    let sourceURL: URL

    func fetch(dates: [String]) async throws -> [String: PublicDeadlineSnapshot] {
        Dictionary(uniqueKeysWithValues: dates.map { date in
            let item = PublicDeadlineItem(
                id: sourceURL.lastPathComponent,
                name: "自定义日程",
                kind: .custom,
                source: .custom,
                deadline: "\(date)T23:59:00+08:00",
                organizer: nil,
                officialURL: nil,
                sourceName: "Stub",
                sourceHomepage: nil
            )
            return (
                date,
                PublicDeadlineSnapshot(
                    date: date,
                    items: [item],
                    source: sourceURL,
                    usedBackup: false
                )
            )
        })
    }

    func validateFeed() async throws -> CustomDeadlineFeedMetadata {
        CustomDeadlineFeedMetadata(sourceName: "Stub", homepage: nil, itemCount: 1)
    }

    func prewarm(dates: [String]) async throws -> [String: PublicDeadlineSnapshot] {
        try await fetch(dates: dates)
    }
}

private actor FailedPrewarmDeadlineClient: PublicDeadlineFetching {
    private(set) var fetchInvocationCount = 0
    private(set) var prewarmInvocationCount = 0

    func fetch(date: String) async throws -> PublicDeadlineSnapshot {
        fetchInvocationCount += 1
        throw CalendarDeadlineError.service("unexpected fetch for \(date)")
    }

    func fetch(dates _: [String]) async throws -> [String: PublicDeadlineSnapshot] {
        fetchInvocationCount += 1
        throw CalendarDeadlineError.service("unexpected range fetch")
    }

    func prewarm() async throws -> [String: PublicDeadlineSnapshot] {
        prewarmInvocationCount += 1
        throw CalendarDeadlineError.service("prewarm unavailable")
    }
}
