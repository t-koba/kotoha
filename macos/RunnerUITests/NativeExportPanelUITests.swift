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
    if testRun?.hasSucceeded == false {
      let hierarchy = XCTAttachment(string: app.debugDescription)
      hierarchy.name = "XCTest accessibility hierarchy"
      hierarchy.lifetime = .keepAlways
      add(hierarchy)

      if app.state != .notRunning {
        let window = XCTAttachment(screenshot: app.screenshot())
        window.name = "XCTest application window"
        window.lifetime = .keepAlways
        add(window)
      }
    }
    app.terminate()
  }

  @MainActor
  func testNativeSavePanelIsAccessibleAndCancelPreservesDraft() throws {
    guard #available(macOS 27.0, *) else {
      throw XCTSkip("XCUIVoiceOverService requires macOS 27")
    }
    let voiceOver = XCUIDevice.shared.voiceOverService
    let wasEnabled = voiceOver.isEnabled
    defer {
      if voiceOver.isEnabled != wasEnabled {
        if wasEnabled {
          try? voiceOver.enable()
        } else {
          try? voiceOver.disable()
        }
      }
    }
    // Flutter's macOS embedder starts with semantics disabled and enables them
    // only when it receives VoiceOver's status-change notification. Start from
    // a known disabled state, then enable VoiceOver after the engine is running.
    if wasEnabled {
      try voiceOver.disable()
    }

    app.launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(window.waitForExistence(timeout: panelTimeout),
                  "Main application window was not exposed to XCUI")
    app.activate()
    try voiceOver.enable()
    XCTAssertTrue(voiceOver.isEnabled, "VoiceOver did not enable after app launch")
    // Focus the native app window, then let VoiceOver itself move into the
    // app before asking XCUI for Flutter semantics.
    window.click()
    _ = try voiceOver.moveForward()

    let translation = "macOS panel probe"
    // A lazy ListView can replace the field's native semantics node after
    // scrolling, so re-resolve it after each bounded reveal event.
    func translationField() -> XCUIElement {
      app.descendants(matching: .any).matching(NSPredicate(
        format: "identifier == %@ AND (elementType == %d OR elementType == %d)",
        "translation-text-0",
        XCUIElement.ElementType.textField.rawValue,
        XCUIElement.ElementType.textView.rawValue)).firstMatch
    }
    var field = translationField()
    if !field.exists || !field.isHittable {
      // Use bounded macOS scroll-wheel events rather than a drag that can
      // select text, and stop without adding a second full panel timeout.
      let frame = window.frame
      guard !frame.isNull && frame.origin.x.isFinite && frame.origin.y.isFinite
          && frame.width.isFinite && frame.height.isFinite
          && frame.width > 0 && frame.height > 48 else {
        XCTFail("Main application window has no usable frame")
        return
      }
      // The scrollable body is centered in a max-width column; keep the
      // wheel event inside it on wide CI windows.
      let scrollPoint = window.coordinate(
        withNormalizedOffset: CGVector(dx: 0.50, dy: 0.80))
      // Leave time in XCTest's one-minute allowance for speech and panel checks.
      let revealDeadline = ProcessInfo.processInfo.systemUptime + min(panelTimeout, 8)
      for _ in 0..<3 {
        field = translationField()
        if field.exists && field.isHittable {
          break
        }
        let remaining = revealDeadline - ProcessInfo.processInfo.systemUptime
        if remaining <= 0 {
          break
        }
        scrollPoint.scroll(byDeltaX: 0, deltaY: frame.height * 0.6)
        field = translationField()
        _ = field.waitForExistence(timeout: min(1.0, remaining))
        field = translationField()
      }
    }
    XCTAssertTrue(field.exists && field.isHittable,
                  "Translation field is unavailable after bounded window scrolling")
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
