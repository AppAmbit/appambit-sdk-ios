import Foundation

final class Logging: @unchecked Sendable {
    private static let queue = Queues.netDecode
    private var apiService: ApiService?
    private var storageService: StorageService?

    private init() {}
    static let shared = Logging()

    static func initialize(apiService: ApiService, storageService: StorageService) {
        shared.apiService = apiService
        shared.storageService = storageService
    }

    static func logEvent(
        message: String?,
        logType: LogType,
        exceptionInfo: ExceptionInfo?,
        properties: [String: String]?,
        classFqn: String?,
        fileName: String?,
        lineNumber: Int64,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        if !SessionManager.isSessionActive {
            let message = "There is no active session"
            AppAmbitLogger.log(message: message)
            completion?(AppAmbitLogger.buildError(message: message))
            return
        }

        let stackTrace = firstNonEmpty(exceptionInfo?.stackTrace)
            .map(ExceptionInfo.truncateStackTrace) ?? AppConstants.noStackTraceAvailable

        let version = ServiceContainer.shared.appInfoService.appVersion ?? ""
        let build = ServiceContainer.shared.appInfoService.build ?? ""
        let appVersionInfo = "\(version) (\(build))"

        let cleanedProperties = (properties ?? [:]).filter { key, value in
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        let log = LogEntity()
        log.id = UUID().uuidString
        if let sessionId = exceptionInfo?.sessionId, !sessionId.isEmpty {
            log.sessionId = sessionId
        } else {
            log.sessionId = SessionManager.sessionId
        }
        log.appVersion = appVersionInfo
        log.classFQN = firstNonEmpty(classFqn, exceptionInfo?.classFullName) ?? AppConstants.unknownClass
        log.fileName = firstNonEmpty(exceptionInfo?.fileNameFromStackTrace, fileName) ?? AppConstants.unknownFileName
        let traceLine = exceptionInfo?.lineNumberFromStackTrace ?? 0
        log.lineNumber = traceLine != 0 ? traceLine : lineNumber
        log.message = firstNonEmpty(exceptionInfo?.message, message) ?? ""
        log.stackTrace = stackTrace
        log.context = cleanedProperties
        log.type = logType
        log.file = logType == .crash ? getFile(exceptionIn: exceptionInfo) : nil
        log.createdAt = DateUtils.utcNow

        sendOrSaveLogEvent(log) { error in
            DispatchQueue.main.async { completion?(error) }
        }
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        values.lazy.compactMap { $0 }.first { !$0.isEmpty }
    }

    static func getFile(exceptionIn: ExceptionInfo?) -> MultipartFile? {
        guard exceptionIn != nil else { return nil }
        let fileName = CrashHandler.generateLogFileName()
        let mimeType = "text/plain"
        if let content = exceptionIn?.crashLogFile {
            return MultipartFile(fileName: fileName, mimeType: mimeType, data: Data(content.utf8))
        }
        return MultipartFile(fileName: fileName, mimeType: mimeType, data: Data("".utf8))
    }

    private static func sendOrSaveLogEvent(_ logEntity: LogEntity, completion: (@Sendable (Error?) -> Void)? = nil) {
        let localLogEntity = logEntity
        queue.async {
            let apiService = shared.apiService ?? ServiceContainer.shared.apiService
            let endpointLog = LogEntity()
            endpointLog.sessionId = localLogEntity.sessionId
            endpointLog.appVersion = localLogEntity.appVersion
            endpointLog.classFQN = localLogEntity.classFQN
            endpointLog.fileName = localLogEntity.fileName
            endpointLog.lineNumber = localLogEntity.lineNumber
            endpointLog.message = localLogEntity.message
            endpointLog.stackTrace = localLogEntity.stackTrace
            endpointLog.context = localLogEntity.context
            endpointLog.type = localLogEntity.type
            endpointLog.file = localLogEntity.file
            
            let logEndpoint = LogEndpoint(log: endpointLog)
            apiService.executeRequest(logEndpoint, responseType: LogResponse.self) { (result: ApiResult<LogResponse>) in
                handleLogRequestResult(result: result, logEntity: localLogEntity, completion: completion)
            }
        }
    }

    private static func handleLogRequestResult(
        result: ApiResult<LogResponse>,
        logEntity: LogEntity,
        completion: (@Sendable (Error?) -> Void)?
    ) {
        if result.errorType == .none {
            AppAmbitLogger.log(message: "Log sent successfully")
            DispatchQueue.main.async { completion?(nil) }
        } else {
            let error = AppAmbitLogger.buildError(message: result.message ?? "Unknown error", code: 101)
            AppAmbitLogger.log(message: "Log send failed: \(result.message ?? "")")
            storeLogInDb(logEntity) { dbError in
                DispatchQueue.main.async {
                    if let dbError = dbError {
                        AppAmbitLogger.log(message: "Failed to store log: \(dbError.localizedDescription)")
                    } else {
                        AppAmbitLogger.log(message: "Log stored in database")
                    }
                    completion?(error)
                }
            }
        }
    }

    private static func storeLogInDb(_ log: LogEntity, completion: (@Sendable (Error?) -> Void)? = nil) {
        queue.async {
            do {
                let storable = shared.storageService ?? ServiceContainer.shared.storageService
                try storable.putLogEvent(log)
                DispatchQueue.main.async { completion?(nil) }
            } catch {
                DispatchQueue.main.async { completion?(error) }
            }
        }
    }
}
