import Foundation
import XCTest
@testable import AppAmbit

final class CrashesTests: XCTestCase {
    private var api: StubApiService!
    private var storage: InMemoryStorage!

    override func setUp() {
        super.setUp()
        api = StubApiService()
        storage = InMemoryStorage()
        SessionManager.initialize(apiService: api, storageService: storage)
        Analytics.initialize(apiService: api, storageService: storage)
        BreadcrumbManager.initialize(apiService: api, storageService: storage)
        Crashes.initialize(apiService: api, storageService: storage)
        Logging.initialize(apiService: api, storageService: storage)
        api.stub(StartSessionEndpoint.self, result: .success(SessionResponse(sessionId: 123)))

        if SessionManager.isSessionActive {
            waitAsync { done in SessionManager.endSession { _ in done() } }
        }
        purgeLogs()
        waitAsync { done in SessionManager.startSession { _ in done() } }
    }

    override func tearDown() {
        if SessionManager.isSessionActive {
            waitAsync { done in SessionManager.endSession { _ in done() } }
        }
        purgeLogs()
        api = nil
        storage = nil
        super.tearDown()
    }

    func testLogError_PersistsErrorLog() throws {
        api.stub(LogEndpoint.self, result: ApiResult<LogResponse>.fail(.unknown, message: "fail"))
        waitAsync { done in Crashes.logError(message: "boom!") { _ in done() } }

        let logs = try storage.getOldest100Logs()
        XCTAssertEqual(logs.count, 1)
        let log = logs.first
        XCTAssertEqual(log?.type, .error)
        XCTAssertEqual(log?.message, "boom!")
        XCTAssertTrue((log?.createdAt?.timeIntervalSince1970 ?? 0) > 0)
    }

    func testLogError_FromException_PersistsCrashFilePath() throws {
        api.stub(LogEndpoint.self, result: ApiResult<LogResponse>.fail(.unknown, message: "fail"))
        let sample = NSError(domain: "unit", code: 7, userInfo: [NSLocalizedDescriptionKey: "kaboom"])

        waitAsync { done in Crashes.logError(exception: sample) { _ in done() } }

        let logs = try storage.getOldest100Logs()
        XCTAssertEqual(logs.count, 1)
        let log = logs.first
        XCTAssertTrue((log?.message ?? "").contains("kaboom"))
    }

    func testLogError_FromException_StackStartsWithHeaderAndCaller() throws {
        api.stub(LogEndpoint.self, result: ApiResult<LogResponse>.fail(.unknown, message: "fail"))
        let sample = NSError(domain: "unit", code: 7, userInfo: [NSLocalizedDescriptionKey: "kaboom"])

        waitAsync { done in Crashes.logError(exception: sample) { _ in done() } }

        let log = try XCTUnwrap(storage.getOldest100Logs().first)
        let lines = log.stackTrace.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "unit (7): kaboom")
        // Captured before the hop to the SDK's queue: the caller is on top, not the SDK or libdispatch.
        XCTAssertFalse(StackUtils.isSdkFrame(lines[1]), lines[1])
        XCTAssertTrue(lines[1].contains("testLogError_FromException_StackStartsWithHeaderAndCaller"), lines[1])
        XCTAssertEqual(log.classFQN, "AppAmbitTests.CrashesTests")
    }

    func testLogError_ExplicitClassAndFileWinOverStackPlaceholders() throws {
        api.stub(LogEndpoint.self, result: ApiResult<LogResponse>.fail(.unknown, message: "fail"))
        let sample = NSError(domain: "unit", code: 1, userInfo: nil)

        waitAsync { done in
            Crashes.logError(exception: sample, classFqn: "Checkout", fileName: "Checkout.swift", lineNumber: 12) { _ in done() }
        }

        let log = try XCTUnwrap(storage.getOldest100Logs().first)
        XCTAssertEqual(log.classFQN, "Checkout")
        XCTAssertEqual(log.fileName, "Checkout.swift")
        XCTAssertEqual(log.lineNumber, 12)
    }

    func testLogError_Message_ClassComesFromCallerNotSdk() throws {
        api.stub(LogEndpoint.self, result: ApiResult<LogResponse>.fail(.unknown, message: "fail"))

        waitAsync { done in Crashes.logError(message: "boom") { _ in done() } }

        let log = try XCTUnwrap(storage.getOldest100Logs().first)
        XCTAssertEqual(log.classFQN, "AppAmbitTests.CrashesTests")
    }

    func testStackTrace_IsCappedAtBackendLimit() {
        let frames = Array(repeating: String(repeating: "x", count: 200), count: 1000)
        let trace = ExceptionInfo.buildStackTrace(header: "T: m", frames: frames)
        XCTAssertEqual(trace.count, AppConstants.stackTraceMaxCharacters)
        XCTAssertTrue(trace.hasPrefix("T: m\n"))
    }

    func testStoredOversizedStackTrace_IsCappedWhenSent() {
        let log = LogEntity()
        log.stackTrace = String(repeating: "y", count: 100_000)
        guard case .dictionary(let dict) = log.toMultipartValue(),
              case .string(let sent)? = dict["stack_trace"] else {
            return XCTFail("stack_trace missing")
        }
        XCTAssertEqual(sent.count, AppConstants.stackTraceMaxCharacters)
    }

    func testStackUtils_ClassNameFromRealFrames() throws {
        let swiftFrame = "13  AppAmbit.App.Swift.debug.dylib      0x0000000105481210 $s09AppAmbit_A6_Swift12OrderServiceC9crashObjCyyF + 88"
        let closureFrame = "14  AppAmbit.App.Swift.debug.dylib      0x0000000105480834 $s09AppAmbit_A6_Swift11ProbeRunnerO3runyyFZyyScMYccfU_ + 508"
        let objcFrame = "12  CoreFoundation                      0x00000001803902e0 -[__NSArray0 objectEnumerator] + 0"
        let sdkFrame = "0   AppAmbit_-728F5FFC594F97EA_PackageP 0x000000010354109c $s8AppAmbit13ExceptionInfoV9fromErroryACs0F0_pFZ + 244"

        XCTAssertEqual(try XCTUnwrap(StackUtils.parse(swiftFrame)).className, "AppAmbit_App_Swift.OrderService")
        XCTAssertEqual(try XCTUnwrap(StackUtils.parse(closureFrame)).className, "AppAmbit_App_Swift.ProbeRunner")
        XCTAssertEqual(try XCTUnwrap(StackUtils.parse(objcFrame)).className, "__NSArray0")
        XCTAssertTrue(StackUtils.isSdkFrame(sdkFrame))
        XCTAssertFalse(StackUtils.isSdkFrame(swiftFrame))
        XCTAssertEqual(StackUtils.dropLeadingSdkFrames([sdkFrame, swiftFrame, objcFrame]), [swiftFrame, objcFrame])
    }

    func testSendBatchLogs_WithApiSuccess_RemovesLogsFromStorage() throws {
        let now = Date()
        let first = LogEntity()
        first.id = "1"
        first.sessionId = SessionManager.sessionId
        first.createdAt = now
        first.type = .error
        first.message = "first"

        let older = LogEntity()
        older.id = "2"
        older.sessionId = SessionManager.sessionId
        older.createdAt = now.addingTimeInterval(-600)
        older.type = .error
        older.message = "older"

        try storage.putLogEvent(first)
        try storage.putLogEvent(older)

        api.stub(LogBatchEndpoint.self, result: ApiResult<BatchResponse>.success(BatchResponse(message: "ok")))

        let err = waitAsyncError { cb in Crashes.sendBatchLogs(completion: cb) }
        XCTAssertNil(err)

        let logs = try storage.getOldest100Logs()
        XCTAssertTrue(logs.isEmpty)
        XCTAssertEqual(api.callCount(for: LogBatchEndpoint.self), 1)
    }

    func testSendBatchLogs_WithBackdatedLogs_StillSendsBatch() throws {
        let past = Date().addingTimeInterval(-3 * 24 * 3600)
        for idx in 0..<2 {
            let log = LogEntity()
            log.id = "back-\(idx)"
            log.sessionId = SessionManager.sessionId
            log.createdAt = past.addingTimeInterval(TimeInterval(idx))
            log.type = .error
            log.message = "old-\(idx)"
            try storage.putLogEvent(log)
        }

        api.stub(LogBatchEndpoint.self, result: ApiResult<BatchResponse>.success(BatchResponse(message: "ok")))

        let err = waitAsyncError { cb in Crashes.sendBatchLogs(completion: cb) }
        XCTAssertNil(err)

        let logs = try storage.getOldest100Logs()
        XCTAssertTrue(logs.isEmpty)
        XCTAssertEqual(api.callCount(for: LogBatchEndpoint.self), 1)
    }

    // MARK: - Helpers

    private func purgeLogs() {
        if let logs = try? storage.getOldest100Logs() {
            try? storage.deleteLogList(logs)
        }
    }
}
