import Foundation
import AppKit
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
  private func attachFailureDiagnostics() {
    let hierarchy = XCTAttachment(string: String(app.debugDescription.prefix(16_384)))
    hierarchy.name = "XCTest accessibility hierarchy"
    hierarchy.lifetime = .deleteOnSuccess
    add(hierarchy)
    let windowAttachment = XCTAttachment(screenshot: app.screenshot())
    windowAttachment.name = "XCTest application window"
    windowAttachment.lifetime = .deleteOnSuccess
    add(windowAttachment)
  }

  @MainActor
  func testNativeSavePanelIsAccessibleAndCancelPreservesDraft() throws {
    guard #available(macOS 27.0, *) else {
      throw XCTSkip("XCUIVoiceOverService requires macOS 27")
    }
    let voiceOver = XCUIDevice.shared.voiceOverService
    let wasEnabled = voiceOver.isEnabled
    // XCTest runs teardown blocks in reverse registration order: capture the
    // failed UI before restoring VoiceOver, then terminate the app afterward.
    addTeardownBlock {
      if voiceOver.isEnabled != wasEnabled {
        if wasEnabled {
          try? voiceOver.enable()
        } else {
          try? voiceOver.disable()
        }
      }
    }
    addTeardownBlock {
      if (self.testRun?.totalFailureCount ?? 0) > 0 {
        self.attachFailureDiagnostics()
      }
    }
    // Launch with VoiceOver already enabled so Flutter can initialize its
    // semantics state from the host accessibility service.
    if wasEnabled {
      try voiceOver.disable()
    }
    try voiceOver.enable()
    XCTAssertTrue(voiceOver.isEnabled, "VoiceOver did not enable before app launch")

    app.launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(window.waitForExistence(timeout: panelTimeout),
                  "Main application window was not exposed to XCUI")
    app.activate()
    print("VoiceOverHostState stage=foreground-before-refresh " +
          "serviceEnabled=\(voiceOver.isEnabled) " +
          "workspaceEnabled=\(NSWorkspace.shared.isVoiceOverEnabled)")
    if voiceOver.isEnabled {
      try voiceOver.disable()
    }
    try voiceOver.enable()
    let serviceEnabled = voiceOver.isEnabled
    let workspaceEnabled = NSWorkspace.shared.isVoiceOverEnabled
    print("VoiceOverHostState stage=foreground-after-refresh " +
          "serviceEnabled=\(serviceEnabled) workspaceEnabled=\(workspaceEnabled)")
    XCTAssertTrue(serviceEnabled, "VoiceOver service stopped during foreground refresh")
    XCTAssertTrue(workspaceEnabled,
                  "NSWorkspace did not observe VoiceOver enabled after the foreground transition")
    app.activate()

    // The macOS Flutter text-field bridge omits the Semantics label and
    // identifier. Verify the visible adjacent label with real VoiceOver, then
    // resolve its editable control by native role and position.
    XCTAssertTrue(
      try voiceOverAnnounces(["Source language"], service: voiceOver, maxSteps: 16),
      "VoiceOver did not reach the initially visible source-language label")
    let readinessTimeout = min(panelTimeout, 5)
    func fieldBelowLabel(_ label: String) -> XCUIElement? {
      let labelElement = app.descendants(matching: .any).matching(NSPredicate(
        format: "label == %@", label)).firstMatch
      guard labelElement.waitForExistence(timeout: readinessTimeout) else {
        return nil
      }
      let labelFrame = labelElement.frame
      let fields = app.descendants(matching: .any).matching(NSPredicate(
        format: "elementType == %d OR elementType == %d",
        XCUIElement.ElementType.textField.rawValue,
        XCUIElement.ElementType.textView.rawValue)).allElementsBoundByIndex
      return fields.filter { field in
        guard field.exists && field.isHittable else { return false }
        let frame = field.frame
        return frame.minY >= labelFrame.maxY - 1 &&
          min(frame.maxX, labelFrame.maxX) > max(frame.minX, labelFrame.minX)
      }.min { $0.frame.minY < $1.frame.minY }
    }
    guard let sourceLanguage = fieldBelowLabel("Source language") else {
      XCTFail("The source-language label has no visible editable field below it")
      return
    }
    XCTAssertTrue(sourceLanguage.isHittable,
                  "Initial source-language field is not hittable")
    let translation = "macOS panel probe"
    XCTAssertTrue(
      try voiceOverAnnounces(["Translation text 1"], service: voiceOver, maxSteps: 24),
      "VoiceOver did not reach the ordinary workspace translation label")
    guard let field = fieldBelowLabel("Translation text 1") else {
      XCTFail("The translation label has no visible editable field below it")
      return
    }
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
    var previousUtterance: String?
    for _ in 0..<maxSteps {
      let utterance = try service.moveForward().utterance
      if let previousUtterance, utterance == previousUtterance { break }
      previousUtterance = utterance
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
