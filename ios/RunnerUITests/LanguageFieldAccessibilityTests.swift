import UIKit
import XCTest

private extension XCUIElement {
  // XCTest exposes keyboard focus as an accessibility attribute rather than a
  // Swift property. Use the same key the failure diagnostics already query.
  var hasKeyboardFocus: Bool {
    (value(forKey: "hasKeyboardFocus") as? Bool) ?? false
  }
}

// Simulator XCUI tree and synthesized input only: no VoiceOver speech/gestures,
// physical devices/keyboards, or OS task-switcher thumbnail validation. Widget tests
// own direction/caret policy and the complete forward/reverse Flutter focus order.
final class LanguageFieldAccessibilityTests: XCTestCase {
  private let app = XCUIApplication()
  // Test policy default, overridable in the Runner scheme/build setting.
  private var timeout: TimeInterval = 10

  // Resolve Cancel by identifier first, then exact label across element types.
  // Prefer a hittable match; otherwise return a candidate so the existing
  // hittability assertion reports the failure.
  // Candidate resolution never weakens the presentation, Cancel or draft
  // assertions, and makes no device or provider claim.
  private var pickerCancel: XCUIElement {
    let buttons = app.buttons.matching(identifier: "Cancel")
    for index in 0..<buttons.count {
      let button = buttons.element(boundBy: index)
      if button.exists && button.isHittable { return button }
    }
    let candidates = app.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@", "Cancel"))
    for index in 0..<candidates.count {
      let candidate = candidates.element(boundBy: index)
      if candidate.exists && candidate.isHittable { return candidate }
    }
    let direct = buttons.firstMatch
    return direct.exists ? direct : candidates.firstMatch
  }

  // Rebuild both queries on every poll: the first lookup may find neither
  // shape, and a visible candidate may not yet be hittable.
  private func waitForCancel(timeout: TimeInterval, requireHittable: Bool) -> XCUIElement? {
    var match: XCUIElement?
    let predicate = NSPredicate { [self] _, _ in
      let candidate = pickerCancel
      guard candidate.exists, !requireHittable || candidate.isHittable else { return false }
      match = candidate
      return true
    }
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    _ = XCTWaiter.wait(for: [expectation], timeout: timeout)
    return match
  }

  override func setUpWithError() throws {
    continueAfterFailure = false
    // Hosted arm64 simulators can exceed XCTest's default two-minute allowance.
    // Give the suite room without changing assertions or the element timeout.
    executionTimeAllowance = 300
    let configured = ProcessInfo.processInfo.environment["KOTOHA_AX_TIMEOUT_SECONDS"] ?? ""
    if !configured.isEmpty {
      timeout = try XCTUnwrap(Double(configured), "Invalid accessibility wait budget")
    }
    XCTAssertTrue(timeout > 0 && timeout.isFinite)
    // Keep OS edit-menu labels deterministic. English tests use these launch
    // arguments; the Japanese tests switch the interface language through the UI.
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
  }

  override func tearDownWithError() throws {
    if (testRun?.totalFailureCount ?? 0) > 0 {
      retainFailureDiagnostics()
    }
    UIPasteboard.general.items = [] // Only synthetic test text was placed here.
    app.terminate()
  }

  // Keep each locale/field sequence within the existing per-test execution budget.
  func testEnglishSourceLanguageField() {
    // Launch arguments already select English. Re-opening the locale menu to
    // choose the active language was the flaky step; checkField asserts the label.
    checkField("source-language", label: "Source language", nextID: "source-text",
               nextLabel: "Source text")
  }

  func testEnglishTargetLanguageField() {
    // Launch arguments already select English. Re-opening the locale menu to
    // choose the active language was the flaky step; checkField asserts the label.
    checkField("target-language-0", label: "Target language 1", nextID: "translation-text-0",
               nextLabel: "Translation text 1", predecessorID: "source-text")
  }

  func testJapaneseSourceLanguageField() {
    selectLocale("日本語")
    checkField("source-language", label: "原文の言語", nextID: "source-text", nextLabel: "原文")
  }

  func testJapaneseTargetLanguageField() {
    selectLocale("日本語")
    checkField("target-language-0", label: "1件目の訳先の言語", nextID: "translation-text-0",
               nextLabel: "1件目の訳文欄", predecessorID: "source-text")
  }

  func testImportChannelPresentsSystemPickerAndCancellationKeepsDraft() {
    // Real Dart -> implicit-engine channel -> active-scene UIKit presentation.
    // No fixture is selected here: provider read/scope paths are unit-tested separately.
    let source = reveal("source-text")
    source.tap()
    app.typeText("unsaved source")
    // Two explicit transactions: the first open is not a rehearsal. Every call
    // keeps its own presentation, Cancel hittability and exact draft assertions;
    // with continueAfterFailure = false a failed first call stops the test.
    presentCancelAndAssertDraftPreserved("unsaved source", transaction: 1)
    presentCancelAndAssertDraftPreserved("unsaved source", transaction: 2)
  }

  private func retainFailureDiagnostics() {
    let hierarchy = XCTAttachment(string: String(app.debugDescription.prefix(16_384)))
    hierarchy.name = "XCTest accessibility hierarchy"
    hierarchy.lifetime = .deleteOnSuccess
    add(hierarchy)

    let window = XCTAttachment(screenshot: app.screenshot())
    window.name = "XCTest application window"
    window.lifetime = .deleteOnSuccess
    add(window)
  }

  // Bounded XCUI observations remain scalar-only; TextImportPlugin emits
  // separate fixed native lifecycle markers. The separate failure-only
  // hierarchy/window attachments belong to this synthetic-data test.
  private func importDiagnostics(
    transaction: Int,
    attempt: Int? = nil,
    request: String = "pending",
    presentation: String = "pending",
    dismissal: String = "pending",
    cancelLookup: String = "pending",
    signals: String = "pending"
  ) -> String {
    let attemptText = attempt.map { ", attempt=\($0)" } ?? ""
    return "transaction=\(transaction)\(attemptText), xcuiRequest[\(request)], "
      + "xcuiPresentation[\(presentation)], xcuiPostCancel[\(dismissal)], "
      + "xcuiCancel[\(cancelLookup)], xcuiSignals[\(signals)]"
  }

  // One complete presentation/cancel/draft transaction. The bounded re-tap only
  // covers button discovery/presentation; it never starts another transaction.
  private func presentCancelAndAssertDraftPreserved(_ expected: String, transaction: Int) {
    let sourceID = "source-text"
    let sourceLabel = "Source text"
    let importID = "Import text"

    // A canceled picker can leave the editor scrolled or without a focused
    // native node. Reveal/focus only when needed; the caller typed the draft
    // once and this helper never re-enters it.
    let editable = field(sourceID)
    if !editable.exists || !editable.isHittable || !editable.hasKeyboardFocus {
      _ = focusField(sourceID)
    }

    // A scroll/locale rebuild can replace the native button node between
    // discovery and tap. Re-resolve it on each bounded attempt; the system
    // picker's Cancel control remains the presentation assertion.
    // A hittable importer tap can precede picker discovery. Keep a bounded
    // 30 s presentation wait; the presentation, Cancel and draft assertions
    // remain unchanged.
    let pickerTimeout = max(timeout, 30)
    var presented: XCUIElement?
    var lastAttempt = 0
    var request = "pending"
    var presentation = "pending"
    var cancelLookup = "pending"
    var signals = "pending"
    for attempt in 1...2 {
      lastAttempt = attempt
      let importButton = app.buttons[importID]
      if !importButton.exists || !importButton.isHittable { app.swipeDown() }
      XCTAssertTrue(importButton.waitForExistence(timeout: timeout))
      let requestExists = importButton.exists
      let requestEnabled = requestExists && importButton.isEnabled
      let requestHittable = requestExists && importButton.isHittable
      let tapped = requestEnabled && requestHittable
      if tapped { importButton.tap() }
      // Always allow the full wait: a presentation may already be opening.
      let observed = waitForCancel(timeout: pickerTimeout, requireHittable: false)
      // A Cancel candidate may become hittable just after discovery. Re-resolve
      // once before deciding whether the transaction succeeded.
      let didWait = observed != nil
      var cancel = observed ?? pickerCancel
      if didWait || cancel.exists {
        cancel = waitForCancel(timeout: min(timeout, 10), requireHittable: true) ?? pickerCancel
      }
      let cancelExists = cancel.exists
      let cancelHittable = cancelExists && cancel.isHittable
      let alertCount = app.alerts.count
      let errorNotice = app.descendants(matching: .any).matching(NSPredicate(
        format: "label == %@",
        "Could not import this document. Choose a UTF-8 .txt, .md, .markdown, .srt, .vtt, .docx, .odt, .ods, .odp, .html, .htm, .epub, .pptx, .xlsx, .pdf, .json, .csv, .tsv or .xml file.")).firstMatch.exists
      request = "exists=\(requestExists), enabled=\(requestEnabled), "
        + "hittable=\(requestHittable), tapped=\(tapped)"
      presentation = "wait=\(didWait), exists=\(cancelExists), hittable=\(cancelHittable)"
      let cancelButton = app.buttons.matching(identifier: "Cancel").firstMatch
      cancelLookup = "cancelButtons=\(app.buttons.matching(identifier: "Cancel").count), "
        + "cancelButtonHittable=\(cancelButton.exists && cancelButton.isHittable), "
        + "cancelElements=\(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Cancel'")).count), "
        + "cancelHittable=\(cancelHittable)"
      signals = "alerts=\(alertCount), errorNotice=\(errorNotice)"
      if cancelHittable { presented = cancel; break }
      // Only an enabled, hittable importer is eligible for the bounded re-tap.
      guard requestExists, importButton.exists, importButton.isEnabled, importButton.isHittable else { break }
    }
    guard let cancel = presented else {
      // Recent Files pickers expose an out-of-process browsing root in the
      // host-app tree. These scalar observations distinguish a missing
      // presentation from an XCUI scope/label mismatch; they never satisfy the
      // real Cancel, dismissal, or exact-draft assertions above.
      let filesBrowser = app.otherElements.matching(NSPredicate(
        format: "identifier BEGINSWITH %@", "DOC.browsingRoot Source:")).firstMatch
      let filesCancel = filesBrowser.descendants(matching: .button).matching(
        NSPredicate(format: "label == %@", "Cancel")).firstMatch
      let documentsAppState = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp").state.rawValue
      let filesState = "filesRoot=\(filesBrowser.exists), "
        + "filesCancel=\(filesCancel.exists), "
        + "filesCancelHittable=\(filesCancel.exists && filesCancel.isHittable), "
        + "documentsAppState=\(documentsAppState)"
      XCTFail("System document picker must be presented; "
        + importDiagnostics(transaction: transaction, attempt: lastAttempt, request: request,
                            presentation: presentation, cancelLookup: cancelLookup,
                            signals: signals) + ", " + filesState)
      return
    }
    XCTAssertTrue(cancel.exists && cancel.isHittable,
                  "System document picker Cancel control must be hittable; "
                    + importDiagnostics(transaction: transaction, attempt: lastAttempt, request: request,
                                        presentation: presentation, cancelLookup: cancelLookup,
                                        signals: signals))
    cancel.tap()
    // Keep verification independent of the editor's current scroll position.
    if !field(sourceID).exists { _ = reveal(sourceID) }
    // XCUI snapshot after dismissal: importer idle state and the immediate exact
    // value observation. assertField still owns the bounded exact-value check.
    let settled = field(sourceID)
    let importer = app.buttons[importID]
    let importerExists = importer.exists
    let dismissal = "importerExists=\(importerExists), "
      + "importerEnabled=\(importerExists && importer.isEnabled), "
      + "importerHittable=\(importerExists && importer.isHittable), "
      + "draftMatches=\(matchesField(settled, label: sourceLabel, expected: expected))"
    assertField(sourceID, label: sourceLabel, value: expected,
                context: importDiagnostics(transaction: transaction, attempt: lastAttempt, request: request,
                                           presentation: presentation, dismissal: dismissal,
                                           cancelLookup: cancelLookup, signals: signals))
  }

  // Only the Japanese tests switch locale through the UI; English tests use the
  // launch arguments. A locale rebuild can replace the popup nodes between tap
  // and lookup, so allow one re-tap and then fail with bounded diagnostics.
  private func selectLocale(_ locale: String) {
    XCTAssertTrue(app.buttons["Interface language"].waitForExistence(timeout: timeout))
    for _ in 1...2 {
      // Resolve menu and choice afresh each time: either node may be recycled.
      app.buttons["Interface language"].tap()
      let choice = app.descendants(matching: .any).matching(
        NSPredicate(format: "label == %@", locale)).firstMatch
      guard choice.waitForExistence(timeout: timeout) else { continue }
      choice.tap()
      // Let the locale rebuild dismiss the popup before the next field lookup.
      // The dismissal wait is short and bounded; assertions keep their full budget.
      let dismissed = NSPredicate { [self] _, _ in
        !app.descendants(matching: .any).matching(
          NSPredicate(format: "label == %@", locale)).firstMatch.exists
      }
      _ = XCTWaiter.wait(
        for: [XCTNSPredicateExpectation(predicate: dismissed, object: nil)],
        timeout: min(3, timeout))
      return
    }
    // One re-tap only: more attempts would inflate the per-test budget without
    // new signal. Fail explicitly; never proceed in the wrong locale.
    let menu = app.buttons["Interface language"]
    let choices = app.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@", locale)).count
    XCTFail("Locale choice unavailable; locale=\(locale), taps=2, "
      + "menuExists=\(menu.exists), menuHittable=\(menu.isHittable), choices=\(choices)")
  }

  // A focused empty field can include its example hint in the label. Locate by
  // identity instead; assert the localized label separately after entering text.
  private func field(_ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier == %@ AND (elementType == %d OR elementType == %d)", id,
      XCUIElement.ElementType.textField.rawValue,
      XCUIElement.ElementType.textView.rawValue)).firstMatch
  }

  private func hasUsableFrame(_ frame: CGRect) -> Bool {
    return frame.origin.x.isFinite && frame.origin.y.isFinite
      && frame.width.isFinite && frame.height.isFinite
      && frame.width > 0 && frame.height > 0
  }

  private func reveal(_ id: String, after predecessorID: String? = nil) -> XCUIElement {
    // Hosted XCUI scrolls can be slow; allow at least 60 seconds for discovery
    // while keeping visibility and hittability as required outcomes.
    let revealTimeout = max(timeout, 60)
    let revealStartedAt = ProcessInfo.processInfo.systemUptime
    var swipes = 0
    // The default describes the only non-guard exit: the deadline. Every
    // geometry break records its reason before leaving the loop; later XCUI
    // snapshots are reported separately and cannot rewrite this observation.
    var loopExitReason = "deadline"
    // Scalar counts reuse geometry already queried by the reveal loop; they add no
    // screenshots, text, accessibility-tree dumps, retries, or extra waits.
    var targetFrameSamples = 0
    var usableTargetFrameSamples = 0
    var firstTargetMidY: CGFloat?
    var lastTargetMidY: CGFloat?
    var anchorFrameSamples = 0
    var firstAnchorMidY: CGFloat?
    var lastAnchorMidY: CGFloat?
    var upwardSwipes = 0
    var downwardSwipes = 0
    var directionChanges = 0
    var previousSwipeUp: Bool?
    var loopCycles = 0
    var totalQueryDuration: TimeInterval = 0
    var maxQueryDuration: TimeInterval = 0
    var totalDragDuration: TimeInterval = 0
    var maxDragDuration: TimeInterval = 0
    var firstUsableTargetMilliseconds: Int?
    var cyclesStartedAfterThreshold = 0
    var successfulQueryStartedMilliseconds: Int?
    // Emit slow successes only after the former per-reveal deadline is crossed.
    let slowRevealDiagnosticThresholdMilliseconds = 30_000

    func elapsedMilliseconds(since start: TimeInterval) -> Int {
      max(0, Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
    }

    func recordQueryCycle(since start: TimeInterval) {
      let duration = ProcessInfo.processInfo.systemUptime - start
      totalQueryDuration += duration
      maxQueryDuration = max(maxQueryDuration, duration)
    }

    func logSlowReveal(outcome: String) {
      let elapsed = elapsedMilliseconds(since: revealStartedAt)
      guard elapsed >= slowRevealDiagnosticThresholdMilliseconds else { return }
      let firstUsable = firstUsableTargetMilliseconds.map { String($0) } ?? "none"
      print(
        "XCUI slow reveal field=\(id), outcome=\(outcome), elapsed_ms=\(elapsed), "
          + "budget_ms=\(Int(revealTimeout * 1000)), cycles=\(loopCycles), swipes=\(swipes), "
          + "query_total_ms=\(Int(totalQueryDuration * 1000)), "
          + "query_max_ms=\(Int(maxQueryDuration * 1000)), "
          + "drag_total_ms=\(Int(totalDragDuration * 1000)), "
          + "drag_max_ms=\(Int(maxDragDuration * 1000)), "
          + "first_usable_frame_ms=\(firstUsable), "
          + "success_query_started_ms=\(successfulQueryStartedMilliseconds.map { String($0) } ?? "none"), cycles_after_30s=\(cyclesStartedAfterThreshold), "
          + "frame_samples=\(targetFrameSamples)/\(usableTargetFrameSamples), "
          + "swipe_up=\(upwardSwipes), swipe_down=\(downwardSwipes), "
          + "direction_changes=\(directionChanges)")
    }

    while ProcessInfo.processInfo.systemUptime - revealStartedAt < revealTimeout {
      loopCycles += 1
      // Cycles entered at/after the former 30s deadline are work the old loop would not have started; a query started before 30s completing after it is not evidence the extension helped.
      if elapsedMilliseconds(since: revealStartedAt) >= slowRevealDiagnosticThresholdMilliseconds { cyclesStartedAfterThreshold += 1 }
      let queryStartedAt = ProcessInfo.processInfo.systemUptime
      // Re-resolve the field after every scroll; direction changes can replace its
      // native semantics node. Do not retain a recycled ScrollView or target.
      let element = field(id)
      let targetExists = element.exists
      let targetFrame = targetExists ? element.frame : .null
      if targetExists {
        targetFrameSamples += 1
        if hasUsableFrame(targetFrame) {
          usableTargetFrameSamples += 1
          if firstUsableTargetMilliseconds == nil {
            firstUsableTargetMilliseconds = elapsedMilliseconds(since: revealStartedAt)
          }
          if firstTargetMidY == nil { firstTargetMidY = targetFrame.midY }
          lastTargetMidY = targetFrame.midY
        }
      }
      if hasUsableFrame(targetFrame) && element.isHittable {
        successfulQueryStartedMilliseconds = max(0, Int((queryStartedAt - revealStartedAt) * 1000))
        recordQueryCycle(since: queryStartedAt)
        logSlowReveal(outcome: "hittable")
        return element
      }

      let appFrame = app.frame
      guard hasUsableFrame(appFrame) else {
        recordQueryCycle(since: queryStartedAt)
        loopExitReason = "invalid-app-frame"
        break
      }
      let keyboard = app.keyboards.firstMatch
      let keyboardExists = keyboard.exists
      let keyboardFrame = keyboardExists ? keyboard.frame : .null
      // Never fall back to a full-window gesture over a keyboard with unknown bounds.
      guard !keyboardExists || hasUsableFrame(keyboardFrame) else {
        recordQueryCycle(since: queryStartedAt)
        loopExitReason = "unusable-keyboard-frame"
        break
      }
      let top = appFrame.minY + 8
      // The app-level coordinates are clipped above the software keyboard. The
      // editor ListView dismisses the keyboard on drag, then scrolls its content.
      let bottom = min(
        appFrame.maxY - 8,
        keyboardFrame.isNull ? appFrame.maxY - 8 : keyboardFrame.minY - 8)
      let height = bottom - top
      guard height > 48 else {
        recordQueryCycle(since: queryStartedAt)
        loopExitReason = "insufficient-scroll-area"
        break
      }

      let midpoint = (top + bottom) / 2
      // A usable target frame tells us the nearest direction. A collapsed node
      // cannot distinguish above from below. If this reveal follows a field
      // whose value was just verified, workspace order establishes the target
      // as its later successor; keep moving toward later rows even after that
      // predecessor leaves the lazy tree. Otherwise use the stable first input
      // as the anchor, and return toward the top only when no forward relation
      // is known and that anchor is absent.
      let swipeUp: Bool
      if hasUsableFrame(targetFrame) {
        swipeUp = targetFrame.midY >= midpoint;
      } else if predecessorID != nil {
        swipeUp = true;
      } else {
        let anchor = field("source-language")
        let anchorExists = anchor.exists
        let anchorFrame: CGRect = anchorExists ? anchor.frame : .null
        if anchorExists && hasUsableFrame(anchorFrame) {
          anchorFrameSamples += 1
          if firstAnchorMidY == nil { firstAnchorMidY = anchorFrame.midY }
          lastAnchorMidY = anchorFrame.midY
        }
        if (id != "source-language" && hasUsableFrame(anchorFrame)) {
          swipeUp = true;
        } else if hasUsableFrame(anchorFrame) {
          swipeUp = anchorFrame.midY >= midpoint;
        } else {
          swipeUp = false;
        }
      }
      let distance = min(240, height * 0.6)
      // Start inside the available region, away from the status bar/window edges.
      let startY = top + height * (swipeUp ? 0.8 : 0.2)
      let endY = swipeUp ? max(top, startY - distance) : min(bottom, startY + distance)
      if let previousSwipeUp, previousSwipeUp != swipeUp { directionChanges += 1 }
      previousSwipeUp = swipeUp
      if swipeUp { upwardSwipes += 1 } else { downwardSwipes += 1 }
      let start = app.coordinate(withNormalizedOffset: CGVector(
        dx: 0.5, dy: (startY - appFrame.minY) / appFrame.height))
      let end = app.coordinate(withNormalizedOffset: CGVector(
        dx: 0.5, dy: (endY - appFrame.minY) / appFrame.height))
      recordQueryCycle(since: queryStartedAt)
      let dragStartedAt = ProcessInfo.processInfo.systemUptime
      start.press(forDuration: 0.05, thenDragTo: end)
      let dragDuration = ProcessInfo.processInfo.systemUptime - dragStartedAt
      totalDragDuration += dragDuration
      maxDragDuration = max(maxDragDuration, dragDuration)
      swipes += 1
    }

    let loopElapsedMilliseconds = elapsedMilliseconds(since: revealStartedAt)
    let finalQueryStartedAt = ProcessInfo.processInfo.systemUptime
    let current = field(id)
    let currentExists = current.exists
    let currentFrame = currentExists ? current.frame : .null
    let currentHasUsableFrame = currentExists && hasUsableFrame(currentFrame)
    if currentHasUsableFrame && firstUsableTargetMilliseconds == nil {
      firstUsableTargetMilliseconds = elapsedMilliseconds(since: revealStartedAt)
    }
    let currentHittable = currentHasUsableFrame && current.isHittable
    recordQueryCycle(since: finalQueryStartedAt)
    if currentHittable {
      successfulQueryStartedMilliseconds = max(0, Int((finalQueryStartedAt - revealStartedAt) * 1000))
      logSlowReveal(outcome: "post-loop-hittable")
      return current
    }
    let postLoopElapsedMilliseconds = elapsedMilliseconds(since: revealStartedAt)
    let keyboard = app.keyboards.firstMatch
    let targetExists = current.exists
    XCTFail(
      "Native editable field unavailable after targeted scrolling: \(id); "
        + "loopExit=\(loopExitReason), budgetMs=\(Int(revealTimeout * 1000)), "
        + "loopElapsedMs=\(loopElapsedMilliseconds), "
        + "postLoopElapsedMs=\(postLoopElapsedMilliseconds), "
        + "cycles=\(loopCycles), cyclesAfter30s=\(cyclesStartedAfterThreshold), swipes=\(swipes), "
        + "queryTotalMs=\(Int(totalQueryDuration * 1000)), "
        + "queryMaxMs=\(Int(maxQueryDuration * 1000)), "
        + "dragTotalMs=\(Int(totalDragDuration * 1000)), "
        + "dragMaxMs=\(Int(maxDragDuration * 1000)), "
        + "firstUsableFrameMs=\(firstUsableTargetMilliseconds.map { String($0) } ?? "none"), "
        + "postLoopApp=\(String(describing: app.frame)), "
        + "postLoopKeyboard=\(keyboard.exists ? String(describing: keyboard.frame) : "<absent>"), "
        + "targetExists=\(targetExists), "
        + "postLoopTarget=\(targetExists ? String(describing: current.frame) : "<absent>"), "
        + "hittable=\(targetExists && current.isHittable), "
        + "frameSamples=\(targetFrameSamples)/\(usableTargetFrameSamples), "
        + "targetMidYFirstLast=\(String(describing: firstTargetMidY))/\(String(describing: lastTargetMidY)), "
        + "anchorFrameSamples=\(anchorFrameSamples), "
        + "anchorMidYFirstLast=\(String(describing: firstAnchorMidY))/\(String(describing: lastAnchorMidY)), "
        + "swipeUp=\(upwardSwipes), swipeDown=\(downwardSwipes), "
        + "directionChanges=\(directionChanges)")
    return current
  }

  // Acceptance is keyboard focus on the target field. Software-keyboard visibility
  // is not a reliable proxy in hosted simulators: the field can hold focus and accept
  // typed text while no keyboard element appears in the XCUI tree.
  private func focusWaitResult(_ id: String, timeout: TimeInterval) -> XCTWaiter.Result {
    let focused = NSPredicate { [self] _, _ in
      // Re-resolve on each poll; Flutter can replace the semantics node when the
      // field direction changes from RTL to LTR.
      let current = field(id)
      return current.exists && current.hasKeyboardFocus
    }
    let expectation = XCTNSPredicateExpectation(predicate: focused, object: nil)
    return XCTWaiter.wait(for: [expectation], timeout: timeout)
  }

  private func assertKeyboardFocus(_ id: String) {
    let result = focusWaitResult(id, timeout: timeout)
    guard result == .completed else {
      // XCTest can stop waiting before a late focus change. Check one fresh
      // snapshot without polling again; focus on the target is the acceptance
      // condition, so an interrupted wait may still be a pass.
      let current = field(id)
      if current.exists && current.hasKeyboardFocus {
        return
      }
      // Scalar-only diagnostics: no UI tree, draft text or picker contents.
      let targetExists = current.exists
      let keyboard = app.keyboards.firstMatch
      let focused = app.descendants(matching: .any).matching(
        NSPredicate(format: "hasKeyboardFocus == 1")).count
      XCTFail("Expected keyboard focus on native field \(id); wait=\(result). "
        + "exists=\(targetExists), hittable=\(targetExists && current.isHittable), "
        + "frame=\(targetExists ? String(describing: current.frame) : "<absent>"), "
        + "keyboard=\(keyboard.exists), focusedElements=\(focused), "
        + "hasKeyboardFocus=\(targetExists && current.hasKeyboardFocus)")
      return
    }
  }

  private func assertField(_ id: String, label: String, value: String, context: String = "") {
    let state = NSPredicate { [self] _, _ in
      // Resolve the identity on each poll; Flutter can replace its semantics node
      // when the field direction changes from RTL to LTR.
      matchesField(field(id), label: label, expected: value)
    }
    let expectation = XCTNSPredicateExpectation(predicate: state, object: nil)
    let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
    guard result == .completed else {
      // XCTest may stop waiting for reasons other than timeout even after the
      // UI reaches the expected state. Check one fresh snapshot without polling
      // again; the exact label/value remains the acceptance condition.
      let current = field(id)
      if matchesField(current, label: label, expected: value) {
        return
      }
      // Keep failure details bounded while preserving scalar-level clues.
      let exists = current.exists
      let observedValue = exists ? current.value : nil
      let actual = observedValue as? String
      let scalarPrefix = actual.map { text in
        text.unicodeScalars.prefix(32)
          .map { String($0.value, radix: 16) }
          .joined(separator: " ")
      } ?? "<non-string>"
      let scalarCount = actual?.unicodeScalars.count ?? 0
      let valueType = observedValue.map { String(describing: type(of: $0)) } ?? "nil"
      let focusedField = app.descendants(matching: .any).matching(NSPredicate(
        format: "identifier == %@ AND hasKeyboardFocus == 1", id)).firstMatch
      let keyboardVisible = app.keyboards.firstMatch.exists
      XCTFail(
        "Expected native field \(label) value=\(value); wait=\(result). "
          + "Post-wait observation: exists=\(exists), enabled=\(exists && current.isEnabled), "
          + "label=\(exists ? current.label : "<absent>"), valueType=\(valueType), "
          + "scalarPrefix=[\(scalarPrefix)], scalarCount=\(scalarCount), "
          + "fieldKeyboardFocus=\(focusedField.exists), keyboardVisible=\(keyboardVisible)"
          + (context.isEmpty ? "" : ", \(context)"))
      return
    }
  }

  private func matchesField(_ current: XCUIElement, label: String, expected: String) -> Bool {
    guard current.exists, current.isEnabled,
          let actual = current.value as? String else { return false }
    // An empty field may append its example placeholder to the native label.
    // Keep the populated label exact; allow only the stable base label prefix while empty.
    let labelMatches = current.label == label ||
      (expected.isEmpty && current.label.hasPrefix(label))
    return labelMatches && actual == expected
  }

  // Locale/scroll rebuilds can replace a target field's native node between
  // `reveal` and `tap`, leaving the first synthesized tap on a stale frame.
  // Resolve again immediately before each tap and retry once only: bounded taps
  // keep the per-test budget, and the full-budget focus assertion is unchanged.
  private func focusField(_ id: String, after predecessorID: String? = nil) -> XCUIElement {
    _ = reveal(id, after: predecessorID)
    field(id).tap()
    if focusWaitResult(id, timeout: min(3, timeout)) != .completed {
      _ = reveal(id, after: predecessorID)
      field(id).tap()
    }
    assertKeyboardFocus(id)
    return field(id)
  }

  // iOS may present its first-use swipe-typing tutorial after the field has
  // already acquired focus. If it hides Delete, wait for and dismiss the
  // system Continue button, then keep the real Delete-key assertion below.
  private func dismissSwipeTypingIntroductionIfBlockingKeyboard() {
    let continueButton = app.buttons["Continue"]
    let hittable = NSPredicate { _, _ in
      continueButton.exists && continueButton.isHittable
    }
    _ = XCTWaiter.wait(
      for: [XCTNSPredicateExpectation(predicate: hittable, object: nil)],
      timeout: min(5, timeout))
    if continueButton.exists && continueButton.isHittable {
      continueButton.tap()
    }
  }

  private func checkField(
    _ id: String,
    label: String,
    nextID: String,
    nextLabel: String,
    predecessorID: String? = nil
  ) {
    let element = focusField(id, after: predecessorID)
    // Use the public Paste UI for Arabic: typeText cannot synthesize every Unicode
    // character on an English software keyboard. Only synthetic text; no app test hook.
    UIPasteboard.general.string = "العربية"
    element.press(forDuration: 1)
    let paste = app.descendants(matching: .any).matching(NSPredicate(
      format: "label == 'Paste' AND (elementType == %d OR elementType == %d)",
      XCUIElement.ElementType.menuItem.rawValue,
      XCUIElement.ElementType.button.rawValue)).firstMatch
    XCTAssertTrue(paste.waitForExistence(timeout: timeout))
    paste.tap()
    assertField(id, label: label, value: "العربية")
    assertKeyboardFocus(id)

    // Keep the RTL clear and LTR insertion as separate keyboard transactions.
    // The field rebuilds when direction changes; check the empty LTR state and
    // retained focus before typing, without retapping to mask a focus loss.
    // This is input-focus evidence, not VoiceOver/accessibility focus.
    // XCTest's synthesized DEL batch can leave the focused native field unchanged
    // even though the software keyboard is present. Tap the actual visible key so
    // this transition follows the same input path as a user pressing Backspace.
    var expectedAfterDelete = "العربية"
    for _ in expectedAfterDelete {
      let deleteKey = app.keys.matching(identifier: "delete").firstMatch
      XCTAssertTrue(deleteKey.waitForExistence(timeout: timeout),
                    "Software keyboard Delete key must exist while editing \(id)")
      if !deleteKey.isHittable {
        dismissSwipeTypingIntroductionIfBlockingKeyboard()
      }
      let currentDeleteKey = app.keys.matching(identifier: "delete").firstMatch
      let hittable = NSPredicate { _, _ in
        currentDeleteKey.exists && currentDeleteKey.isHittable
      }
      _ = XCTWaiter.wait(
        for: [XCTNSPredicateExpectation(predicate: hittable, object: nil)],
        timeout: min(3, timeout))
      XCTAssertTrue(currentDeleteKey.isHittable,
                    "Software keyboard Delete key must be hittable while editing \(id)")
      currentDeleteKey.tap()
      expectedAfterDelete.removeLast()
      // Observe each value change before the next tap, so a missing transition
      // is attributed to the exact key instead of only the final empty state.
      assertField(id, label: label, value: expectedAfterDelete)
    }
    assertKeyboardFocus(id)
    app.typeText("Latin")
    assertField(id, label: label, value: "Latin")
    // Tap the next native field and verify it receives keyboard input. Flutter widget
    // tests separately cover keyboard traversal order; iPhone XCUI has no Tab key API.
    _ = focusField(nextID, after: id)
    app.typeText("z")
    assertField(nextID, label: nextLabel, value: "z")
    assertField(id, label: label, value: "Latin")
  }
}
