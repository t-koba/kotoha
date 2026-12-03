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
  // Fixed assertion messages understood by tools/xctest_ci_summary.py.
  private enum RoundTripOperation: String {
    case readInitialAbsence = "read-initial-absence"
    case rejectInvalidConfiguration = "reject-invalid-configuration"
    case readAfterInvalidConfiguration = "read-after-invalid-configuration"
    case createItem = "create-item"
    case readCreatedItem = "read-created-item"
    case rejectDuplicateCreate = "reject-duplicate-create"
    case readAfterDuplicateCreate = "read-after-duplicate-create"
    case deleteTestItem = "delete-test-item"

    var marker: String { "[kotoha-keychain-op:\(rawValue)]" }
  }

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
        RoundTripOperation.deleteTestItem.marker
      )
    }
    let original = Data([0x00, 0x11, 0xFF])
    let accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

    XCTAssertNil(store.read(), RoundTripOperation.readInitialAbsence.marker)
    assertError(store.create(original, accessibility: nil),
                code: "configuration_failed", message: "Could not store the key.",
                operation: .rejectInvalidConfiguration)
    XCTAssertNil(store.read(), RoundTripOperation.readAfterInvalidConfiguration.marker)
    XCTAssertNil(
      store.create(original, accessibility: accessibility),
      RoundTripOperation.createItem.marker
    )
    XCTAssertEqual((store.read() as? FlutterStandardTypedData)?.data, original,
                   RoundTripOperation.readCreatedItem.marker)
    assertError(store.create(Data([0x22]), accessibility: accessibility),
                code: "already_exists", message: "A key is already stored.",
                operation: .rejectDuplicateCreate)
    XCTAssertEqual((store.read() as? FlutterStandardTypedData)?.data, original,
                   RoundTripOperation.readAfterDuplicateCreate.marker)
  }

  func testOperationMarkerCanary() {
    // The strict matcher checks the in-process issue only. The summary parser
    // separately checks whether xcresulttool emitted the marker in a Failure Message.
    let marker = "[kotoha-keychain-op:create-item]"
    XCTExpectFailure("Fixed XCTest operation-marker reporting canary", strict: true) {
      XCTAssertTrue(false, marker)
    } issueMatcher: { issue in
      issue.compactDescription.contains(marker)
    }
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
    _ result: Any?, code: String, message: String, operation: RoundTripOperation? = nil,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let marker = operation?.marker
    guard let error = result as? FlutterError else {
      return XCTFail(marker ?? "Expected FlutterError with code \(code)", file: file, line: line)
    }
    if let marker = operation?.marker {
      XCTAssertEqual(error.code, code, marker, file: file, line: line)
      XCTAssertEqual(error.message, message, marker, file: file, line: line)
      XCTAssertNil(error.details, marker, file: file, line: line)
    } else {
      XCTAssertEqual(error.code, code, file: file, line: line)
      XCTAssertEqual(error.message, message, file: file, line: line)
      XCTAssertNil(error.details, file: file, line: line)
    }
  }
}
