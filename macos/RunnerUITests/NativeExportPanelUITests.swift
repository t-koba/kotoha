import Foundation
import CoreGraphics
import XCTest

final class NativeExportPanelUITests: XCTestCase {
  private let app = XCUIApplication()
  private var panelTimeout: TimeInterval = 0

  override func setUpWithError() throws {
    continueAfterFailure = false
    guard let raw = ProcessInfo.processInfo.environment["KOTOHA_PANEL_TIMEOUT_SECONDS"],
          let timeout = Double(raw), timeout.isFinite, timeout > 0, timeout <= 30 else {
      throw NSError(domain: "NativeExportPanelUITests", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Missing bounded panel timeout"])
    }
    panelTimeout = timeout
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
  }

  override func tearDownWithError() throws {
    app.terminate()
  }

  @MainActor
  func testNativeSavePanelIsAccessibleAndCancelPreservesDraft() throws {
    guard #available(macOS 27.0, *) else {
      throw XCTSkip("XCUIVoiceOverService requires macOS 27")
    }
    app.launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(window.waitForExistence(timeout: panelTimeout),
                  "Main application window was not exposed to XCUI")

    let voiceOver = XCUIDevice.shared.voiceOverService
    let wasEnabled = voiceOver.isEnabled
    defer {
      if !wasEnabled {
        try? voiceOver.disable()
      }
    }
    if !wasEnabled {
      try voiceOver.enable()
    }

    let translation = "macOS panel probe"
    // Re-resolve the field after every drag: scrolling a lazy Flutter
    // ListView can replace its native semantics node.
    func translationField() -> XCUIElement {
      app.descendants(matching: .any).matching(NSPredicate(
        format: "identifier == %@ AND (elementType == %d OR elementType == %d)",
        "translation-text-0",
        XCUIElement.ElementType.textField.rawValue,
        XCUIElement.ElementType.textView.rawValue)).firstMatch
    }
    var field = translationField()
    if !field.exists || !field.isHittable {
      // The Flutter ListView is not exposed as an XCUI ScrollView on macOS.
      // One window-coordinate drag was not enough on the hosted runner, and
      // a drag starting over a text field selects text instead of scrolling.
      // Drag upward from the left margin in a bounded loop until the lazy
      // translation field is exposed and hittable.
      let frame = window.frame
      guard !frame.isNull && frame.origin.x.isFinite && frame.origin.y.isFinite
          && frame.width.isFinite && frame.height.isFinite
          && frame.width > 0 && frame.height > 48 else {
        XCTFail("Main application window has no usable frame")
        return
      }
      let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.80))
      let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.25))
      let revealDeadline = ProcessInfo.processInfo.systemUptime + panelTimeout
      while ProcessInfo.processInfo.systemUptime < revealDeadline {
        start.press(forDuration: 0.1, thenDragTo: end)
        field = translationField()
        if field.exists && field.isHittable {
          break
        }
      }
    }
    XCTAssertTrue(field.waitForExistence(timeout: panelTimeout),
                  "Translation field is unavailable after bounded window-coordinate scrolls")
    XCTAssertTrue(field.isHittable,
                  "Translation field is not hittable after the window-coordinate scroll")
    XCTAssertTrue(
      try voiceOverAnnounces(["Translation text 1"], service: voiceOver, maxSteps: 24),
      "VoiceOver did not reach the ordinary workspace translation field")
    field.click()
    field.typeText(translation)

    let exportButton = app.buttons["Export translation 1"]
    XCTAssertTrue(exportButton.waitForExistence(timeout: panelTimeout),
                  "Export action is unavailable")
    XCTAssertTrue(
      try voiceOverAnnounces(["Export translation 1"], service: voiceOver, maxSteps: 24),
      "VoiceOver did not reach the ordinary workspace export action")
    exportButton.click()

    let savePanel = app.sheets.matching(identifier: "save-panel").firstMatch
    XCTAssertTrue(savePanel.waitForExistence(timeout: panelTimeout),
                  "Native save panel was not exposed to XCUI")
    XCTAssertTrue(savePanel.buttons["Export"].waitForExistence(timeout: panelTimeout),
                  "Native save panel Export button was not exposed to XCUI")
    XCTAssertTrue(savePanel.buttons["CancelButton"].waitForExistence(timeout: panelTimeout),
                  "Native save panel Cancel button was not exposed to XCUI")
    XCTAssertTrue(
      try voiceOverAnnounces(["Cancel", "Export"], service: voiceOver, maxSteps: 16),
      "VoiceOver did not reach both native save-panel actions")

    savePanel.buttons["CancelButton"].click()

    XCTAssertTrue(field.waitForExistence(timeout: panelTimeout),
                  "Translation field disappeared after cancellation")
    XCTAssertTrue((field.value as? String) == translation,
                  "Cancellation did not preserve the translation draft")
  }

  @MainActor
  @available(macOS 27.0, *)
  private func voiceOverAnnounces(
    _ phrases: [String],
    service: XCUIVoiceOverService,
    maxSteps: Int
  ) throws -> Bool {
    var remaining = phrases
    for _ in 0..<maxSteps {
      let utterance = try service.moveForward().utterance
      remaining.removeAll { utterance.localizedCaseInsensitiveContains($0) }
      if remaining.isEmpty {
        return true
      }
    }
    return false
  }

  func testNativeCancelTransaction() throws {
    let result = try XCTUnwrap(ProcessInfo.processInfo.environment["KOTOHA_CANCEL_RESULT"])
    app.launchEnvironment["KOTOHA_CANCEL_RESULT"] = result
    app.launch()
    // Distinguish a stale app bundle or a failed Flutter setup from a
    // missing native panel. Never log file contents or accessibility values.
    func awaitStage(_ stage: String) {
      let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        (try? String(contentsOfFile: result, encoding: .utf8)) == stage
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: panelTimeout), .completed,
                     "Flutter export probe did not reach \(stage); marker exists: \(FileManager.default.fileExists(atPath: result))")
    }
    awaitStage("exporting")
    cancelNativeExport()
    awaitStage("cancelled")
  }

  private func cancelNativeExport() {
    let savePanel = app.sheets.matching(identifier: "save-panel").firstMatch
    XCTAssertTrue(savePanel.waitForExistence(timeout: panelTimeout),
                  "Native save panel was not exposed to XCUI")
    let panelExport = savePanel.buttons["Export"]
    let panelCancel = savePanel.buttons["CancelButton"]
    XCTAssertTrue(panelExport.waitForExistence(timeout: panelTimeout),
                  "Native save panel Export button was not exposed to XCUI")
    XCTAssertTrue(panelCancel.waitForExistence(timeout: panelTimeout),
                  "Native save panel Cancel button was not exposed to XCUI")
    panelCancel.click()
  }
}
