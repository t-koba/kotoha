#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif
import Foundation
import Security

// One Keychain implementation is compiled into both Apple Runner targets.
// The item is a non-synchronizable generic password with a stable service and
// account. macOS explicitly uses the Data Protection Keychain; iOS uses its
// only supported SecItem keychain implementation.
//
// The item stores the framed key bytes supplied by Dart. Data Protection
// encrypts the stored item at rest. Accessibility is selected from the
// allowlisted `KotohaProtectedKeyAccessibility` Info.plist policy; changing
// it affects new items only. Creation is non-replacing `SecItemAdd`;
// confirmed absence (`errSecItemNotFound`) returns nil, duplicates map to
// `already_exists`, and every other status becomes a fixed generic failure.
// There is no update, delete, reset, logging, backup, or recovery operation.
final class DraftKeychainPlugin: NSObject, FlutterPlugin {
  private static let channelName = "org.kotoha/protected_key"
  private static let store = DraftKeychainItemStore(
    service: "org.kotoha.draft-key", account: "draft-key"
  )

  static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #elseif os(macOS)
    let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    registrar.addMethodCallDelegate(DraftKeychainPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "read":
      result(Self.store.read())
    case "create":
      guard let arguments = call.arguments as? [String: Any],
            let typedData = arguments["data"] as? FlutterStandardTypedData,
            !typedData.data.isEmpty else {
        result(DraftKeychainItemStore.createFailure())
        return
      }
      result(Self.store.create(typedData.data, accessibility: Self.accessibilityPolicy()))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func accessibilityPolicy() -> CFString? {
    guard let value = Bundle.main.object(
      forInfoDictionaryKey: "KotohaProtectedKeyAccessibility"
    ) as? String else { return nil }
    switch value {
    case "whenUnlockedThisDeviceOnly":
      return kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    case "afterFirstUnlockThisDeviceOnly":
      return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    default:
      return nil
    }
  }
}

// Internal so hosted tests can use their own identities, never the plugin's item.
struct DraftKeychainItemStore {
  let service: String
  let account: String

  private var baseQuery: [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: kCFBooleanFalse,
    ]
    #if os(macOS)
    query[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue
    #endif
    return query
  }

  func read() -> Any? {
    var query = baseQuery
    query[kSecReturnData as String] = kCFBooleanTrue
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    return Self.readResult(status, item: item)
  }

  static func readResult(_ status: OSStatus, item: CFTypeRef?) -> Any? {
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data, !data.isEmpty else {
      return failure("read_failed", message: "Could not load the key.")
    }
    return FlutterStandardTypedData(bytes: data)
  }

  func create(
    _ data: Data, accessibility: CFString?, statusObserver: ((OSStatus) -> Void)? = nil
  ) -> Any? {
    guard let accessibility else {
      return Self.failure("configuration_failed", message: "Could not store the key.")
    }
    var attributes = baseQuery
    attributes[kSecValueData as String] = data
    attributes[kSecAttrAccessible as String] = accessibility
    let status = SecItemAdd(attributes as CFDictionary, nil)
    statusObserver?(status)
    return Self.createResult(status)
  }

  static func createResult(_ status: OSStatus) -> FlutterError? {
    if status == errSecDuplicateItem {
      return failure("already_exists", message: "A key is already stored.")
    }
    return status == errSecSuccess ? nil : createFailure()
  }

  fileprivate static func createFailure() -> FlutterError {
    failure("create_failed", message: "Could not store the key.")
  }

  private static func failure(_ code: String, message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }
}
