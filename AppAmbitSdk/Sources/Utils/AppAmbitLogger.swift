import Foundation


// The SDK ships as source, so DEBUG follows the host app's build configuration.
final class AppAmbitLogger {
    
    public static func log(
        error: Error,
        file: String = #file,
        function: String = #function,
        line: Int = #line
    ) {
        #if DEBUG
        let className = (file as NSString).lastPathComponent.replacingOccurrences(of: ".swift", with: "")
        debugPrint("[\(className).\(function):\(line)]: \(error.localizedDescription)")
        #endif
    }
    
    public static func log(
        message: String,
        file: String = #file,
        function: String = #function
    ) {
        #if DEBUG
        let className = (file as NSString).lastPathComponent.replacingOccurrences(of: ".swift", with: "")
        debugPrint("[\(className).\(function)]: \(message)")
        #endif
    }

    public static func buildError(message: String, code: Int = 0) -> NSError {
        return NSError(
            domain: "com.appambit.sdk",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
