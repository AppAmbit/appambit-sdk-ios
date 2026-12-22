import Foundation

/// Service responsible for managing consumer (user/device) registration and updates on the backend.
/// Handles local ID generation and synchronization with registration endpoints.
public final class ConsumerService: @unchecked Sendable {
    public static let shared = ConsumerService(
        apiService: ServiceContainer.shared.apiService,
        appInfoService: ServiceContainer.shared.appInfoService,
        storageService: ServiceContainer.shared.storageService
    )

    private let apiService: ApiService
    private let appInfoService: AppInfoService
    private let storageService: StorageService

    init(apiService: ApiService, appInfoService: AppInfoService, storageService: StorageService) {
        self.apiService = apiService
        self.appInfoService = appInfoService
        self.storageService = storageService
    }

    private func buildRegisterEndpoint() -> RegisterEndpoint {
        let os          = appInfoService.os ?? "iOS"
        let deviceModel = appInfoService.deviceModel ?? "Unknown Model"
        let country     = appInfoService.country ?? Locale.current.regionCode ?? "Unknown country"
        let language    = appInfoService.language ?? Locale.current.languageCode ?? "Unknown language"
        let appVersion = appInfoService.appVersion ?? "Unknown"

        var appId: String?
        var deviceId: String?, userId: String?, userEmail: String?

        do {
            deviceId  = try storageService.getDeviceId()
            userId    = try storageService.getUserId()
            userEmail = try storageService.getUserEmail()
            appId     = try storageService.getAppId()

            if deviceId?.isEmpty ?? true {
                let new = UUID().uuidString
                try storageService.putDeviceId(new)
                deviceId = new
            }
            if userId?.isEmpty ?? true {
                let new = UUID().uuidString
                try storageService.putUserId(new)
                userId = new
            }
        } catch {
            AppAmbitLogger.log(message: "ConsumerService buildRegisterEndpoint error: \(error)")
        }

        return RegisterEndpoint(consumer: Consumer(
            appKey: appId ?? "",
            appVersion: appVersion,
            deviceId: deviceId ?? "",
            deviceModel: deviceModel,
            userId: userId ?? "",
            userEmail: userEmail,
            os: os,
            country: country,
            language: language
        ))
    }

    func createConsumer(
        completion: @escaping @Sendable (ApiErrorType) -> Void
    ) {
        Queues.state.async { [weak self] in
            guard let self = self else { return }
            let endpoint = self.buildRegisterEndpoint()

            self.apiService.executeRequest(
                endpoint,
                responseType: TokenResponse.self
            ) { result in
                if let token = result.data?.token {
                    self.apiService.setToken(token)
                }

                if let consumerId = result.data?.consumerId {
                    do {
                        try self.storageService.putConsumerId(String(consumerId))
                    } catch {
                        AppAmbitLogger.log(message: "Error saving consumerId: \(error)")
                    }
                }

                let errorType = result.errorType
                DispatchQueue.main.async {
                    completion(errorType)
                }
            }
        }
    }

    func updateAppKeyIfNeeded(_ appKey: String?) {
        let newKey = appKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if newKey.isEmpty { return }

        do {
            let storedKey = try storageService.getAppId()
            if storedKey == newKey { return }
            try storageService.putConsumerId("")
            try storageService.putAppId(newKey)
        } catch {
            AppAmbitLogger.log(message: "updateAppKeyIfNeeded error: \(error)")
        }
    }
    
    /// Updates the consumer state on the backend (push token and enablement status).
    public func updateConsumer(deviceToken: String?, pushEnabled: Bool?) {
        updateConsumer(deviceToken: deviceToken, pushEnabled: pushEnabled, completion: nil)
    }
    
    /// Updates the consumer state on the backend with an optional completion callback.
    public func updateConsumer(
        deviceToken: String?,
        pushEnabled: Bool?,
        completion: (@Sendable (Bool) -> Void)?
    ) {
        let shouldForceSync = deviceToken == nil && pushEnabled == nil

        let storedToken = (try? storageService.getDeviceToken()) ?? ""
        let storedEnabled = (try? storageService.getPushEnabled()) ?? false

        let targetEnabled = pushEnabled ?? storedEnabled

        var targetToken = deviceToken ?? storedToken
        if !targetEnabled {
            targetToken = ""
        } else if let newToken = deviceToken {
            targetToken = newToken
        }

        if !shouldForceSync && targetToken == storedToken && targetEnabled == storedEnabled {
            AppAmbitLogger.log(message: "Consumer state (Token/Enabled) matches DB. Skipping update.")
            DispatchQueue.main.async { completion?(true) }
            return
        }

        do {
            try storageService.putPushEnabled(targetEnabled)
            try storageService.putDeviceToken(targetToken)
        } catch {
            AppAmbitLogger.log(message: "Error saving push data to storage: \(error)")
            DispatchQueue.main.async { completion?(false) }
            return
        }

        // Never send enabled=true without a device token.
        // Keep local state and wait for APNs registration callback.
        if targetEnabled && targetToken.isEmpty {
            AppAmbitLogger.log(message: "Skipping consumer update: push is enabled but device token is missing.")
            DispatchQueue.main.async { completion?(false) }
            return
        }

        guard let consumerId = try? storageService.getConsumerId(), !consumerId.isEmpty else {
            AppAmbitLogger.log(message: "Cannot update consumer, consumerId is missing.")
            DispatchQueue.main.async { completion?(false) }
            return
        }

        let tokenPayload = targetToken.isEmpty ? nil : targetToken

        let request = UpdateConsumer(
            deviceToken: tokenPayload,
            pushEnabled: targetEnabled
        )
        let endpoint = UpdateConsumerEndpoint(consumerId: consumerId, request: request)
        
        Queues.state.async { [weak self] in
            guard let self = self else { return }
            self.apiService.executeRequest(
                endpoint,
                responseType: VoidResponse.self
            ) { result in
                let success = (result.errorType == .none)
                if success {
                    AppAmbitLogger.log(message: "Consumer update request sent successfully.")
                } else {
                    AppAmbitLogger.log(message: "Failed to send consumer update request: \(result.errorType)")
                }
                DispatchQueue.main.async {
                    completion?(success)
                }
            }
        }
    }
}
