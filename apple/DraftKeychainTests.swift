#if os(iOS)
import Flutter
@testable import Runner
#elseif os(macOS)
import FlutterMacOS
@testable import Kotoha
#endif
import Foundation
import Security
import XCTest

final class DraftKeychainTests: XCTestCase {
  func testCreateOnlyItemRoundTrip() {
    let service = "org.kotoha.tests.keychain.\(UUID().uuidString)"
    let account = UUID().uuidString
    let store = DraftKeychainItemStore(service: service, account: account)
    defer {
      // Delete only this test's item, in the same keychain the store uses.
      var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecAttrSynchronizable as String: kCFBooleanFalse,
      ]
      #if os(macOS)
      query[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue
      #endif
      let status = SecItemDelete(query as CFDictionary)
      XCTAssertTrue(
        status == errSecSuccess || status == errSecItemNotFound,
        "Delete the synthetic item: \(status)"
      )
    }
    let original = Data([0x00, 0x11, 0xFF])
    let accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

    XCTAssertNil(store.read(), "A new synthetic identity must be absent")
    assertError(store.create(original, accessibility: nil),
                code: "configuration_failed", message: "Could not store the key.")
    XCTAssertNil(store.read(), "Invalid configuration must not create an item")
    XCTAssertNil(store.create(original, accessibility: accessibility))
    XCTAssertEqual((store.read() as? FlutterStandardTypedData)?.data, original)
    assertError(store.create(Data([0x22]), accessibility: accessibility),
                code: "already_exists", message: "A key is already stored.")
    XCTAssertEqual((store.read() as? FlutterStandardTypedData)?.data, original,
                   "Duplicate create must preserve the original bytes")
  }

  func testUnexpectedKeychainResultsUseFixedErrors() {
    // Vary statuses without relying on device lock state or missing entitlements.
    for status in [errSecInteractionNotAllowed, errSecMissingEntitlement] {
      assertError(DraftKeychainItemStore.readResult(status, item: nil),
                  code: "read_failed", message: "Could not load the key.")
      assertError(DraftKeychainItemStore.createResult(status),
                  code: "create_failed", message: "Could not store the key.")
    }
    assertError(DraftKeychainItemStore.readResult(errSecSuccess, item: Data() as CFData),
                code: "read_failed", message: "Could not load the key.")
  }

  private func assertError(
    _ result: Any?, code: String, message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    guard let error = result as? FlutterError else {
      return XCTFail("Expected FlutterError with code \(code)", file: file, line: line)
    }
    XCTAssertEqual(error.code, code, file: file, line: line)
    XCTAssertEqual(error.message, message, file: file, line: line)
    XCTAssertNil(error.details, file: file, line: line)
  }
}
