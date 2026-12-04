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
  private typealias ExpectedError = (code: String, message: String)
  private static let invalidConfiguration: ExpectedError =
    ("configuration_failed", "Could not store the key.")
  private static let duplicate: ExpectedError = ("already_exists", "A key is already stored.")

  func testCreateOnlyItemRoundTrip() {
    let item = TestItem()
    defer {
      let status = item.delete()
      XCTAssertTrue(status == errSecSuccess || status == errSecItemNotFound)
    }

    XCTAssertNil(item.store.read())
    assertError(item.create(accessibility: nil), Self.invalidConfiguration)
    XCTAssertNil(item.store.read())
    XCTAssertNil(item.create())
    assertOriginal(in: item)
    assertError(item.createDuplicate(), Self.duplicate)
    assertOriginal(in: item)
  }

  // These case IDs are allowlisted by tools/xctest_ci_summary.py. A failed
  // prerequisite skips the case rather than failing an untested operation.
  func testReadInitialAbsence() {
    let item = TestItem()
    XCTAssertNil(item.store.read())
  }

  func testRejectInvalidConfiguration() {
    let item = makeItem()
    assertError(item.create(accessibility: nil), Self.invalidConfiguration)
  }

  func testReadAfterInvalidConfiguration() throws {
    let item = makeItem()
    try requireError(item.create(accessibility: nil), Self.invalidConfiguration)
    XCTAssertNil(item.store.read())
  }

  func testCreateItem() {
    let item = makeItem()
    #if os(macOS)
    if let path = ProcessInfo.processInfo.environment["KOTOHA_KEYCHAIN_CREATE_STATUS_PATH"],
       !path.isEmpty {
      XCTAssertNil(item.create(statusObserver: { Self.writeCreateStatus($0, to: path) }))
      return
    }
    #endif
    XCTAssertNil(item.create())
  }

  #if os(macOS)
  private static func writeCreateStatus(_ status: OSStatus, to path: String) {
    let category: String
    switch status {
    case errSecSuccess: category = "success"
    case errSecDuplicateItem: category = "duplicate"
    case errSecItemNotFound: category = "item_not_found"
    case errSecInteractionNotAllowed: category = "interaction_not_allowed"
    case errSecMissingEntitlement: category = "missing_entitlement"
    case errSecParam: category = "invalid_parameter"
    default: category = "other_failure"
    }
    // Match the independent sidecar schema in tools/xctest_ci_summary.py.
    // A write failure must not affect or add diagnostics to the XCTest result.
    let record: [String: Any] = [
      "schema_version": 1,
      "case_id": "keychain-operation-create-item",
      "category": category,
    ]
    try? JSONSerialization.data(withJSONObject: record)
      .write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
  }
  #endif

  func testReadCreatedItem() throws {
    let item = try makeCreatedItem()
    assertOriginal(in: item)
  }

  func testRejectDuplicateCreate() throws {
    let item = try makeCreatedItem()
    assertError(item.createDuplicate(), Self.duplicate)
  }

  func testReadAfterDuplicateCreate() throws {
    let item = try makeCreatedItem()
    try requireError(item.createDuplicate(), Self.duplicate)
    assertOriginal(in: item)
  }

  func testDeleteTestItem() throws {
    let item = try makeCreatedItem()
    XCTAssertEqual(item.delete(), errSecSuccess)
  }

  func testUnexpectedKeychainResultsUseFixedErrors() {
    // Vary statuses without relying on device lock state or missing entitlements.
    for status in [errSecInteractionNotAllowed, errSecMissingEntitlement] {
      assertError(DraftKeychainItemStore.readResult(status, item: nil),
                  ("read_failed", "Could not load the key."))
      assertError(DraftKeychainItemStore.createResult(status),
                  ("create_failed", "Could not store the key."))
    }
    assertError(DraftKeychainItemStore.readResult(errSecSuccess, item: Data() as CFData),
                ("read_failed", "Could not load the key."))
  }

  private func makeItem() -> TestItem {
    let item = TestItem()
    // Best-effort cleanup must not be attributed to the operation under test.
    // Deletion is asserted in its own case and in the full round trip.
    addTeardownBlock { _ = item.delete() }
    return item
  }

  private func makeCreatedItem() throws -> TestItem {
    let item = makeItem()
    try XCTSkipUnless(item.create() == nil, "Create prerequisite was not met.")
    return item
  }

  private func requireError(_ result: Any?, _ expected: ExpectedError) throws {
    let error = result as? FlutterError
    try XCTSkipUnless(
      error?.code == expected.code && error?.message == expected.message && error?.details == nil,
      "Error prerequisite was not met."
    )
  }

  private func assertOriginal(in item: TestItem, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual((item.store.read() as? FlutterStandardTypedData)?.data, item.original,
                   file: file, line: line)
  }

  private func assertError(
    _ result: Any?, _ expected: ExpectedError, file: StaticString = #filePath, line: UInt = #line
  ) {
    guard let error = result as? FlutterError else {
      return XCTFail("Expected FlutterError with code \(expected.code)", file: file, line: line)
    }
    XCTAssertEqual(error.code, expected.code, file: file, line: line)
    XCTAssertEqual(error.message, expected.message, file: file, line: line)
    XCTAssertNil(error.details, file: file, line: line)
  }

  private struct TestItem {
    let store = DraftKeychainItemStore(
      service: "org.kotoha.tests.keychain.\(UUID().uuidString)", account: UUID().uuidString
    )
    let original = Data([0x00, 0x11, 0xFF])

    func create(
      accessibility: CFString? = kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      statusObserver: ((OSStatus) -> Void)? = nil
    ) -> Any? {
      store.create(original, accessibility: accessibility, statusObserver: statusObserver)
    }

    func createDuplicate() -> Any? {
      store.create(Data([0x22]), accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    func delete() -> OSStatus {
      // Delete only this test's item, in the same keychain the store uses.
      var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: store.service,
        kSecAttrAccount as String: store.account,
        kSecAttrSynchronizable as String: kCFBooleanFalse,
      ]
      #if os(macOS)
      query[kSecUseDataProtectionKeychain as String] = kCFBooleanTrue
      #endif
      return SecItemDelete(query as CFDictionary)
    }
  }
}
