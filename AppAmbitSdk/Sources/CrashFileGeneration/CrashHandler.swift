import Foundation
import Darwin


class CrashHandler: @unchecked Sendable {
    // MARK: - Singleton
    static let shared = CrashHandler()
    
    // MARK: - Type Aliases
    private typealias ExceptionHandler = @convention(c) (NSException) -> Void
    
    // MARK: - State
    private let isolationQueue = DispatchQueue(label: "com.appambit.crashhandler.queue", attributes: .concurrent)
    private var _previousHandler: ExceptionHandler?
    
    private var previousHandler: ExceptionHandler? {
        get { isolationQueue.sync { _previousHandler } }
        set { isolationQueue.async(flags: .barrier) { self._previousHandler = newValue } }
    }
    
    private var crashStorageURL: URL?
    
    private static let symbolRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "\\s+\\d+\\s+[^\\s]+\\s+([^\\s]+)\\s+\\+")
    }()
    private static let fileLineRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "([^/]+(?:\\.swift|\\.m|\\.h)):(\\d+)")
    }()
    
    private init() {
        if let crashLogsDir = CrashHandler.getCrashLogsDirectory() {
            self.crashStorageURL = crashLogsDir
        } else {
            AppAmbitLogger.log(message: "The crash log directory could not be determined or created.")
            self.crashStorageURL = nil
        }
    }
    
    func register() {
        setupExceptionHandler()
        setupSignalHandlers()
    }
    
    private func setupExceptionHandler() {
        previousHandler = NSGetUncaughtExceptionHandler()
        let newHandler: ExceptionHandler = { exception in
            AppAmbitLogger.log(message: "NSException captured: \(exception.name.rawValue) - \(exception.reason ?? "No reason")")
            
            if !Analytics.isManualSessionEnabled {
                SessionManager.saveEndSession()
            }
            
            if !SessionManager.isSessionActive {
                return;
            }
            
            let crashInfo = ExceptionInfo.fromNSException(exception)
            CrashHandler.shared.saveCrashInfo(crashInfo)
            
            NotificationCenter.default.post(
                name: .didCatchCrash,
                object: nil,
                userInfo: ["exceptionInfo": crashInfo]
            )
            
            CrashHandler.shared.previousHandler?(exception)
        }
        
        NSSetUncaughtExceptionHandler(newHandler)
        AppAmbitLogger.log(message: "NSExceptionHandler configured.")
    }
    
    private func setupSignalHandlers() {
        let signals = [SIGABRT, SIGSEGV, SIGILL, SIGTRAP, SIGBUS, SIGPIPE, SIGSYS, SIGFPE]
        
        signals.forEach { sig in
            var action = sigaction()
            action.sa_flags = SA_SIGINFO
            action.__sigaction_u.__sa_sigaction = { (signal, info, context) in
                AppAmbitLogger.log(message: "Signal \(signal) captured")
                if !Analytics.isManualSessionEnabled {
                    SessionManager.saveEndSession()
                }
                
                if !SessionManager.isSessionActive {
                    return;
                }
                let backtraceSymbols = Thread.callStackSymbols
                let crashInfo = CrashHandler.shared.createSignalCrashInfo(
                    signal: signal,
                    stack: backtraceSymbols)
                
                CrashHandler.shared.saveCrashInfo(crashInfo)
                
                NotificationCenter.default.post(
                    name: .didCatchCrash,
                    object: nil,
                    userInfo: ["exceptionInfo": crashInfo]
                )
                
            
                var defaultAction = sigaction()
                sigaction(signal, nil, &defaultAction)
                defaultAction.__sigaction_u.__sa_handler = SIG_DFL
                sigaction(signal, &defaultAction, nil)
                kill(getpid(), signal)
            }
            sigaction(sig, &action, nil)
        }
        AppAmbitLogger.log(message: "Signal Handlers configured.")
    }
    
    // MARK: - Helpers
    private func createSignalCrashInfo(signal: Int32, stack: [String]) -> ExceptionInfo {
        let signalName: String
        switch signal {
        case SIGABRT: signalName = "SIGABRT"
        case SIGSEGV: signalName = "SIGSEGV"
        case SIGILL: signalName = "SIGILL"
        case SIGTRAP: signalName = "SIGTRAP"
        case SIGBUS: signalName = "SIGBUS"
        case SIGPIPE: signalName = "SIGPIPE"
        case SIGSYS: signalName = "SIGSYS"
        case SIGFPE: signalName = "SIGFPE"
        default: signalName = "Signal \(signal)"
        }
        
        let backtraceString: String = stack.joined(separator: "\n")
        let stackTraceElements = Self.parseStackTrace(backtraceString)
        
        return ExceptionInfo.fromSignalException (
            signalName: signalName,
            source: stack.first,
            stackTrace: backtraceString,
            fileNameFromStackTrace: stackTraceElements.first?.fileName ?? "",
            classFullName: stackTraceElements.first?.className ?? "",
            lineNumberFromStackTrace: stackTraceElements.first?.lineNumber ?? 0
        )
    }

    static func parseStackTrace(_ stackTrace: String) -> [(fileName: String?, className: String?, lineNumber: Int64?)] {
        var elements: [(String?, String?, Int64?)] = []
        for lineSub in stackTrace.split(separator: "\n") {
            let line = String(lineSub) as NSString
            var fileName: String?
            var className: String?
            var lineNumber: Int64?

            if let m = symbolRegex.firstMatch(in: String(line), options: [], range: NSRange(location: 0, length: line.length)),
               m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound {
                let fullSymbol = line.substring(with: m.range(at: 1))
                className = String(fullSymbol.split(separator: ".", maxSplits: 1).first ?? Substring(fullSymbol))
            }

            if let m = fileLineRegex.firstMatch(in: String(line), options: [], range: NSRange(location: 0, length: line.length)),
               m.numberOfRanges > 2 {
                fileName = line.substring(with: m.range(at: 1))
                if let num = Int64(line.substring(with: m.range(at: 2))) {
                    lineNumber = num
                }
            }
            elements.append((fileName, className, lineNumber))
        }
        return elements
    }
       
    fileprivate func saveCrashInfo(_ info: ExceptionInfo) {
        guard let crashStorageURL = crashStorageURL else {
            AppAmbitLogger.log(message: "The crash storage URL could not be determined..")
            return
        }
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = dateFormatter.string(from: info.createdAt)
        let fileURL = crashStorageURL.appendingPathComponent("crash_\(timestamp).json")

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(info)
            try data.write(to: fileURL, options: .atomic)
            AppAmbitLogger.log(message: "Crash information saved in \(fileURL.lastPathComponent)")
        } catch {
            AppAmbitLogger.log(message: "Error saving crash info: \(error.localizedDescription)")
        }
    }
    
    static func setCrashFlag(_ didCrash: Bool) {
        if didCrash {
            if !existCrashFlag() {
                createCrashFlagFile()
            }
        } else {
            if existCrashFlag() {
                clearCrashFlagFile()
            }
        }
    }
    
    private static func createCrashFlagFile() {
        guard let flagFileUrl = getCrashFlagFileUrl() else { return }
        
        do {
            try "".write(to: flagFileUrl, atomically: true, encoding: .utf8)
            AppAmbitLogger.log(message: "Crash flag file created at: \(flagFileUrl.lastPathComponent)")
        } catch {
            AppAmbitLogger.log(message: "ERROR creating crash flag file: \(error.localizedDescription)")
        }
    }
    
    private static func clearCrashFlagFile() {
        guard let flagFileUrl = getCrashFlagFileUrl() else { return }
        
        if FileManager.default.fileExists(atPath: flagFileUrl.path) {
            do {
                try FileManager.default.removeItem(at: flagFileUrl)
                AppAmbitLogger.log(message: "Crash flag file cleared.")
            } catch {
                AppAmbitLogger.log(message: "ERROR clearing crash flag file: \(error.localizedDescription)")
            }
        } else {
            AppAmbitLogger.log(message: "Crash flag file does not exist, no need to clear.")
        }
    }
    
    static func existCrashFlag() -> Bool {
        guard let flagFileUrl = getCrashFlagFileUrl() else { return false }
        let crashed = FileManager.default.fileExists(atPath: flagFileUrl.path)
        AppAmbitLogger.log(message: "didCrashInLastSession: \(crashed ? "YES" : "NO")")
        return crashed
    }

    private static func getCrashFlagFileUrl() -> URL? {
        guard let crashLogsDir = getCrashLogsDirectory() else {
            return nil
        }
        return crashLogsDir.appendingPathComponent(AppConstants.didAppCrashFlagFileName)
    }
    
    public static func getCrashLogsDirectory() -> URL? {
        guard let appSupportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            AppAmbitLogger.log(message: "ERROR: Could not find Application Support directory.")
            return nil
        }
        
        let crashLogsDir = appSupportDirectory.appendingPathComponent(AppConstants.crashLogsSubDirectory)
        
        do {
            if !FileManager.default.fileExists(atPath: crashLogsDir.path) {
                try FileManager.default.createDirectory(at: crashLogsDir, withIntermediateDirectories: true, attributes: nil)
            }
            return crashLogsDir
        } catch {
            AppAmbitLogger.log(message: "ERROR creating or verifying the crash logs directory: \(error.localizedDescription)")
            return nil
        }
    }

    func loadCrashInfos() -> [ExceptionInfo] {
        guard let crashStorageURL = crashStorageURL else { return [] }

        do {
            let fileURLs = try FileManager.default.contentsOfDirectory(at: crashStorageURL, includingPropertiesForKeys: nil)
            
            let decoder: JSONDecoder = {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return decoder
            }()
            
            var loadedCrashes: [ExceptionInfo] = []

            for fileURL in fileURLs where
                fileURL.pathExtension == "json" &&
                fileURL.lastPathComponent.hasPrefix("crash_") {
                
                do {
                    let data = try Data(contentsOf: fileURL)
                    let crashInfo = try decoder.decode(ExceptionInfo.self, from: data)
                    loadedCrashes.append(crashInfo)
                } catch {
                    AppAmbitLogger.log(message: "Error loading crash file \(fileURL.lastPathComponent): \(error.localizedDescription)")
                }
            }

            return loadedCrashes.sorted(by: { $0.createdAt < $1.createdAt })
        } catch {
            AppAmbitLogger.log(message: "Error reading crashes directory: \(error.localizedDescription)")
            return []
        }
    }

    func clearCrashLogs() {
        guard let directory = crashStorageURL else {
            AppAmbitLogger.log(message: "ERROR: crashStorageURL is nil")
            return
        }

        let fileManager = FileManager.default

        do {
            let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            let crashFiles = files.filter {
                $0.lastPathComponent.hasPrefix("crash_") && $0.pathExtension == "json"
            }

            for file in crashFiles {
                try fileManager.removeItem(at: file)
            }

            AppAmbitLogger.log(message: "All crash files deleted")
        } catch {
            AppAmbitLogger.log(message: "ERROR: Failed to delete crash files — \(error.localizedDescription)")
        }
    }

    static func generateLogFileName() -> String {
        let now = DateUtils.utcNow
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd'T'HH_mm_ss_SSSZ"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        let utcString = dateFormatter.string(from: now)
        let fileName = "log-\(utcString).txt"
        return fileName
    }
    
    func didAppCrashFileExist(completion: @escaping (@Sendable (Result<Bool, Error>) -> Void)) {
        Queues.crashFiles.async { [crashStorageURL] in
            guard let directory = crashStorageURL else {
                let message = "[CrashHandler] ERROR: crashStorageURL is nil"
                AppAmbitLogger.log(message: message)
                completion(.failure(AppAmbitLogger.buildError(message: message, code: 110)))
                return
            }
            let fileURL = directory.appendingPathComponent(AppConstants.didAppCrashFlagFileName)
            let exists = FileManager.default.fileExists(atPath: fileURL.path)
            completion(.success(exists))
        }
    }
}

// MARK: - Notification
extension Notification.Name {
    static let didCatchCrash = Notification.Name("didCatchCrashNotification")
}
