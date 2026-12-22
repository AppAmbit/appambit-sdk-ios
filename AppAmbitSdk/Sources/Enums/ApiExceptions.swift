import Foundation

enum ApiExceptions: Error, LocalizedError {
    case invalidURL
    case networkError(URLError)
    case httpError(statusCode: Int, message: String)
    case decodingError(Error)
    case unauthorized
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid request URL"
        case .networkError(let error):
            return error.localizedDescription
        case .httpError(let statusCode, let message):
            return statusCode > 0 ? "HTTP \(statusCode): \(message)" : message
        case .decodingError(let error):
            return "Decode: \(error.localizedDescription)"
        case .unauthorized:
            return "Unauthorized"
        case .invalidPayload:
            return "Invalid JSON payload: use strings, numbers, booleans, null, arrays or dictionaries"
        }
    }

    static func serverMessage(from data: Data?) -> String? {
        guard let data, !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let container = (object["error"] as? [String: Any]) ?? object
        let message = container["message"] as? String
        let code = (container["code"] as? String) ?? (object["error"] as? String)
        switch (code, message) {
        case let (code?, message?): return "\(code): \(message)"
        case let (nil, message?): return message
        case let (code?, nil): return code
        default: return nil
        }
    }
}
