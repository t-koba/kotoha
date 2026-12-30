import Foundation
import AppKit
import CoreGraphics
import XCTest

final class NativeExportPanelUITests: XCTestCase {
  private let app = XCUIApplication()
  private var panelTimeout: TimeInterval = 0
  private var diagnosticsAttached = false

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
  private func attachFailureDiagnostics(
    lifetime: XCTAttachment.Lifetime = .deleteOnSuccess
  ) {
    guard !diagnosticsAttached else { return }
    diagnosticsAttached = true
    let hierarchy = XCTAttachment(string: String(app.debugDescription.prefix(16_384)))
    hierarchy.name = "XCTest accessibility hierarchy"
    hierarchy.lifetime = lifetime
    add(hierarchy)
    let windowAttachment = XCTAttachment(screenshot: app.screenshot())
    windowAttachment.name = "XCTest application window"
    windowAttachment.lifetime = lifetime
    add(windowAttachment)
  }

  @MainActor
  func testVoiceOverSourceLanguageEditorName() throws {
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

    // Query by native role first: a missing AX name must not hide the editor
    // from the diagnostic itself. The source-language editor is the first
    // TextField in the workspace's native hierarchy.
    let readinessTimeout = min(panelTimeout, 5)
    let sourceLanguage = app.textFields.firstMatch
    XCTAssertTrue(sourceLanguage.waitForExistence(timeout: readinessTimeout),
                  "Source-language editor was not exposed to XCUI by native role")
    XCTAssertTrue(sourceLanguage.isHittable,
                  "Source-language editor was not hittable")

    let missingName = sourceLanguage.label.isEmpty
    let announcesName = try voiceOverAnnounces(
      ["Source language"], service: voiceOver, maxSteps: 16)
    let announcementStatus = announcesName.map { value in
      value ? "present" : "absent"
    } ?? "unavailable"
    print("VoiceOverSourceEditor nativeLabelPresent=\(!missingName) " +
          "announcementPresent=\(announcementStatus)")
    if missingName {
      // Expected failures pass the XCTest case, so retain the evidence
      // explicitly rather than relying on failure-only teardown attachments.
      attachFailureDiagnostics(lifetime: .keepAlways)
    }

    XCTExpectFailure(
      "<https://github.com/flutter/flutter/issues/120779> missing native source-language editor name",
      strict: true
    ) {
      XCTAssertFalse(missingName,
                     "The native source-language editor has no accessible name")
    }
    if let announcesName {
      XCTExpectFailure(
        "<https://github.com/flutter/flutter/issues/120779> VoiceOver announcement for an unlabeled editor",
        strict: true
      ) {
        XCTAssertFalse(missingName && !announcesName,
                       "VoiceOver did not announce the unlabeled source-language editor")
      }
    }
  }

  @MainActor
  @available(macOS 27.0, *)
  private func voiceOverAnnounces(
    _ phrases: [String],
    service: XCUIVoiceOverService,
    maxSteps: Int
  ) throws -> Bool? {
    var remaining = phrases
    var previousUtterance: String?
    for _ in 0..<maxSteps {
      let utterance: String
      do {
        utterance = try service.moveForward().utterance
      } catch {
        let failure = error as NSError
        if failure.domain == "com.apple.xctest.voiceoverservice" && failure.code == 3 {
          // The host reports VoiceOver enabled but has no speech backend. Preserve
          // the editor-name result while recording speech as unavailable, not false.
          return nil
        }
        throw error
      }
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
