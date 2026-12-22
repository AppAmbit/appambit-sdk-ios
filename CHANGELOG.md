## Version 1.2.1

### AppAmbit

* **[Fix]** `logError` captures the caller's stack before switching queues, skips the SDK's own frames and takes the class name from the first app frame.
* **[Fix]** Stack traces start with a `Type: message` line and are capped at 65535 characters.
* **[Fix]** An uncaught `NSException` is no longer overwritten by the `SIGABRT` that follows it.
* **[Fix]** Crash files get unique names, so two crashes never overwrite each other.
* **[Fix]** Signal handlers run on an alternate stack, so stack overflows are reported.
* **[Fix]** CMS query names and values are percent-encoded. Values with `+`, `&`, `=` or accents now reach the server unchanged.
* **[Fix]** CMS requests time out after the network timeout and call back exactly once.
* **[Fix]** When `onError` is passed to a CMS request, it receives the server's error and `completion` is not called. Objective-C gains `getListWithCompletion:onError:`.
* **[Fix]** Database errors reach the caller as `com.appambit.sdk` errors that include the server's code, message and HTTP status.
* **[Fix]** Unsupported database parameters fail with a clear `invalidPayload` message.
* **[Fix]** A database query with an offset and no limit is now valid.
* **[Fix]** SDK diagnostics, including the database path, are printed only in debug builds.

### AppAmbit Push Notifications

* **[Fix]** Push logs are printed only in debug builds.

___

## Version 1.2.0

- Added Cloud Code HTTP invocation for Swift and Objective-C.
- Added typed and untyped JSON responses, request IDs, cancellation, reserved-header validation, and a 60-second Cloud Code timeout.
- Added Cloud Code sample tabs and backend demonstration functions for Database, CMS, Push, event triggers, manual triggers, errors, and timeout behavior.

___

## Version 1.1.2

### AppAmbit Push Notifications

* **[Fix]** Separated Notification Service Extension sources from the main SPM push target to prevent duplicate symbols and app-extension-incompatible APIs.

* **[Documentation]** Clarified the product and target assignment for Swift Package Manager and CocoaPods integrations.

___

## Version 1.1.1

### AppAmbit

* **[Fix]** Published a release tag that includes the root `Package.swift`, so the SDK can be resolved via Swift Package Manager. The `1.1.0` tag predated the manifest and failed with "the package manifest at '/Package.swift' cannot be accessed".

___

## Version 1.1.0

### AppAmbit

* **[Feature]** Added Database SDK, running batched/transactional operations, and querying data with a fluent query builder.

___

## Version 1.0.2

### AppAmbit

* **[Refactor]** Removed local CMS cache: `Cms` now fetches content directly from the API on every call, eliminating the SQLite cache table, related storage methods, and migration logic.

___

## Version 1.0.1

### AppAmbit

* **[Fix]** Fixed consumer sync being skipped on app start and network reconnect due to incorrect deduplication: `updateConsumer` called with no explicit token/push-enabled now always forces a backend sync regardless of stored state.

* **[Fix]** Corrected push-enabled default value read from storage (`false` instead of `true`) to accurately reflect the initial disabled state.

* **[Refactor]** `ConsumerService` now holds its own `ApiService` reference (injected at init) instead of accessing `ServiceContainer.shared.apiService` directly, enabling proper unit testing.

___

## Version 1.0.0

### AppAmbit Push Notifications

* **[Breaking Change]** Standardized push notification payload structure: The APNs data is now mapped into a unified cross-platform schema. The payload passed to notification listeners now features top-level fields and nested platform-specific `ios` sub-objects, replacing the previous flat format.

* **[Breaking Change]** Updated listener payload mappings to align with the new core SDK architectures.

* **[Feature]** Added `AppAmbitNotificationService` base class for Swift extensions, introducing new methods for pre-display processing:
  * `didReceive(_:withContentHandler:)`
  * `handlePayload(_:content:)`
  * `serviceExtensionTimeWillExpire()`

## Version 0.5.0

### AppAmbit

* **[Feature]** Added support for CMS (Content Management System) integration, allowing dynamic content updates and management within the app without requiring app updates. Using fluent API design for easy integration and configuration of CMS features.

## Version 0.4.0

### AppAmbit

* **[Feature]** Added option to send breadcrumbs only on crashes to improve performance and resource efficiency.

## Version 0.3.1

### AppAmbit

* **[Refactor]** Updated RemoteConfig method `getInt` to `getLong` to be more precise with the size of values that the method can handle

## Version 0.3.0

### AppAmbit

* **[Feature]** - Added Remote Config support to AppAmbit, allowing dynamic configuration of app behavior without requiring app updates.

## Version 0.2.0

### AppAmbit Push Notifications

* **[Feature]** - Added support for push notification messaging via AppAmbit dashboard

## Version 0.1.2

## AppAmbit

* **[Fix]** - Fixed incorrect Ambit Trails tracking when the app is opened from Notification Center and when presenting `UIAlertController` on iOS

## Version 0.1.1

### AppAmbit

* **[Internal]** Ambit Trail integration for hybrid platforms (no user-facing changes)

## Version 0.1.0

### AppAmbit

* **[Feature]** Add Ambit Trail – records user navigation, app lifecycle events, network activity, and errors to provide deeper context for debugging and issue analysis

___

## Version 0.0.9

### Fix
- Fixed bug in detecting user app version

___

## Version 0.0.8

### Changes
- AppAmbit description updated
