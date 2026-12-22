import Foundation

struct ExceptionInfo: Codable {
    let type: String
    let sessionId: String
    let message: String?
    let stackTrace: String
    let source: String?
    let innerException: String?
    let fileNameFromStackTrace: String
    let classFullName: String
    let lineNumberFromStackTrace: Int64
    public var crashLogFile: String?
    public var createdAt: Date
    
    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case sessionId = "SessionId"
        case message = "Message"
        case stackTrace = "StackTrace"
        case source = "Source"
        case innerException = "InnerException"
        case fileNameFromStackTrace = "FileNameFromStackTrace"
        case classFullName = "ClassFullName"
        case lineNumberFromStackTrace = "LineNumberFromStackTrace"
        case crashLogFile = "CrashLogFile"
        case createdAt =  "CreatedAt"
    }

    static func fromNSException(_ exception: NSException) -> ExceptionInfo {
        let frames = exception.callStackSymbols
        let header = "\(exception.name.rawValue): \(exception.reason ?? "")"
        let stackTrace = buildStackTrace(header: header, frames: frames)

        var innerDescription: String? = nil
        if let underlying = exception.userInfo?[NSUnderlyingErrorKey] as? NSError {
            innerDescription = String(describing: underlying)
        }

        let appFrame = StackUtils.firstAppFrame(frames)
        return ExceptionInfo(
            type: exception.name.rawValue,
            sessionId: SessionManager.sessionId,
            message: exception.reason,
            stackTrace: stackTrace,
            source: appFrame?.module,
            innerException: innerDescription,
            fileNameFromStackTrace: "",
            classFullName: appFrame?.className ?? "",
            lineNumberFromStackTrace: 0,
            crashLogFile: CrashFileGenerator.generateCrashLog(stackTrace: stackTrace),
            createdAt: DateUtils.utcNow
        )
    }

    static func fromError(_ error: Error, callStack: [String]) -> ExceptionInfo {
        let nsError = error as NSError
        let header = nsError.userInfo["NSExceptionName"] != nil
            ? "\(nsError.domain): \(nsError.localizedDescription)"
            : "\(nsError.domain) (\(nsError.code)): \(nsError.localizedDescription)"
        let stackTrace = buildStackTrace(header: header, frames: callStack)
        let inner = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).map { String(describing: $0) }
        let appFrame = StackUtils.firstAppFrame(callStack)

        return ExceptionInfo(
            type: nsError.domain,
            sessionId: SessionManager.sessionId,
            message: nsError.localizedDescription,
            stackTrace: stackTrace,
            source: appFrame?.module,
            innerException: inner,
            fileNameFromStackTrace: "",
            classFullName: appFrame?.className ?? "",
            lineNumberFromStackTrace: 0,
            crashLogFile: CrashFileGenerator.generateCrashLog(stackTrace: stackTrace),
            createdAt: DateUtils.utcNow
        )
    }

    static func fromSignalException(signalName: String, frames: [String]) -> ExceptionInfo {
        let message = "Application terminated due to signal: \(signalName)"
        let stackTrace = buildStackTrace(header: "\(signalName): \(message)", frames: frames)
        let appFrame = StackUtils.firstAppFrame(frames)

        return ExceptionInfo(
            type: signalName,
            sessionId: SessionManager.sessionId,
            message: message,
            stackTrace: stackTrace,
            source: appFrame?.module,
            innerException: nil,
            fileNameFromStackTrace: "",
            classFullName: appFrame?.className ?? "",
            lineNumberFromStackTrace: 0,
            crashLogFile: CrashFileGenerator.generateCrashLog(stackTrace: stackTrace),
            createdAt: DateUtils.utcNow
        )
    }

    static func buildStackTrace(header: String, frames: [String]) -> String {
        let body = frames.joined(separator: "\n")
        return truncateStackTrace(body.isEmpty ? header : header + "\n" + body)
    }

    static func truncateStackTrace(_ stackTrace: String) -> String {
        guard stackTrace.count > AppConstants.stackTraceMaxCharacters else { return stackTrace }
        return String(stackTrace.prefix(AppConstants.stackTraceMaxCharacters))
    }
}
