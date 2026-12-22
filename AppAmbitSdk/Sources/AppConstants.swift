import Foundation

class AppConstants {
    static let databaseFileName = "AppAmbit"
    static let noStackTraceAvailable = "NoStackTraceAvailable";
    static let unknownClass = "UnknownClass"
    static let unknownFileName = "UnknownFileName"
    static let didAppCrashFlagFileName = "did_app_crash.json"
    static let crashLogsSubDirectory = "CrashLogs"
    static let trackEventNameMaxLimit = 80;
    static let trackEventMaxPropertyLimit = 20;
    static let trackEventPropertyMaxCharacters = 80;
    // Longer stack traces make the backend reject the whole log batch (422).
    static let stackTraceMaxCharacters = 65535
    static let liveSessionStreaming = "live_session_streaming"
    static let networkTimeout: TimeInterval = 20
    static let cloudCodeTimeout: TimeInterval = 60
    static let baseUrlSdk = "https://appambit.com/api"
    static let baseUrlCms = "https://cms.appambit.com/api/v1"
}
