import Foundation


struct ApiResult<T>: Sendable where T: Sendable {
    let data: T?
    let errorType: ApiErrorType
    let message: String?
    let statusCode: Int?

    init(data: T?, errorType: ApiErrorType, message: String? = nil, statusCode: Int? = nil) {
        self.data = data
        self.errorType = errorType
        self.message = message
        self.statusCode = statusCode
    }

    static func success(_ data: T) -> ApiResult<T> {
        return ApiResult(data: data, errorType: .none)
    }

    static func fail(_ error: ApiErrorType, message: String? = nil, statusCode: Int? = nil) -> ApiResult<T> {
        return ApiResult(data: nil, errorType: error, message: message, statusCode: statusCode)
    }

    func asError(fallback: String = "Request failed") -> NSError {
        AppAmbitLogger.buildError(message: message ?? fallback, code: statusCode ?? 0)
    }
}
