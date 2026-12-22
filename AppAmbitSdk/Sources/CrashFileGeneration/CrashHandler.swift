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
    
    // The abort() after an uncaught NSException raises SIGABRT: don't report the crash twice.
    nonisolated(unsafe) private static var didRecordException = false

    private static let alternateStackSize = 256 * 1024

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
            CrashHandler.didRecordException = true
            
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
        installAlternateStack()
        let signals = [SIGABRT, SIGSEGV, SIGILL, SIGTRAP, SIGBUS, SIGPIPE, SIGSYS, SIGFPE]

        signals.forEach { sig in
            var action = sigaction()
            action.sa_flags = SA_SIGINFO | SA_ONSTACK
            action.__sigaction_u.__sa_sigaction = { (signal, info, context) in
                AppAmbitLogger.log(message: "Signal \(signal) captured")
                if !Analytics.isManualSessionEnabled {
                    SessionManager.saveEndSession()
                }

                let alreadyRecorded = signal == SIGABRT && CrashHandler.didRecordException
                if SessionManager.isSessionActive && !alreadyRecorded {
                    let frames = StackUtils.dropLeadingSdkFrames(StackUtils.boundedCurrentStack())
                    let crashInfo = ExceptionInfo.fromSignalException(
                        signalName: CrashHandler.signalName(signal),
                        frames: frames
                    )
                    CrashHandler.shared.saveCrashInfo(crashInfo)

                    NotificationCenter.default.post(
                        name: .didCatchCrash,
                        object: nil,
                        userInfo: ["exceptionInfo": crashInfo]
                    )
                }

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

    // Per thread: covers stack overflows on the registering (main) thread only.
    private func installAlternateStack() {
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Self.alternateStackSize, alignment: 16)
        var stack = stack_t(ss_sp: memory, ss_size: Self.alternateStackSize, ss_flags: 0)
        if sigaltstack(&stack, nil) != 0 {
            memory.deallocate()
            AppAmbitLogger.log(message: "sigaltstack failed: \(errno)")
        }
    }

    // MARK: - Helpers
    private static func signalName(_ signal: Int32) -> String {
        switch signal {
        case SIGABRT: return "SIGABRT"
        case SIGSEGV: return "SIGSEGV"
        case SIGILL: return "SIGILL"
        case SIGTRAP: return "SIGTRAP"
        case SIGBUS: return "SIGBUS"
        case SIGPIPE: return "SIGPIPE"
        case SIGSYS: return "SIGSYS"
        case SIGFPE: return "SIGFPE"
        default: return "Signal \(signal)"
        }
    }

    fileprivate func saveCrashInfo(_ info: ExceptionInfo) {
        guard let crashStorageURL = crashStorageURL else {
            AppAmbitLogger.log(message: "The crash storage URL could not be determined..")
            return
        }
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        let timestamp = dateFormatter.string(from: info.createdAt)
        let suffix = UUID().uuidString.prefix(8)
        let fileURL = crashStorageURL.appendingPathComponent("crash_\(timestamp)_\(suffix).json")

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
