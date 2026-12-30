import CoreFoundation
import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

// Typed adapter failures let Dart restore distinguish a wrong file type or an
// oversized document; the channel message stays generic and path-free.
enum TextImportFailure: Error {
  case unsupportedType
  case tooLarge
  case imageLanguageUnavailable
  case noTextRecognized
  case imageRecognitionFailed

  var channelCode: String {
    switch self {
    case .unsupportedType: return "unsupported_type"
    case .tooLarge: return "too_large"
    case .imageLanguageUnavailable: return "image_language_unavailable"
    case .noTextRecognized: return "no_text_recognized"
    case .imageRecognitionFailed: return "image_recognition_failed"
    }
  }
}

// Injectable system operations let tests distinguish balanced scope ownership
// from synthetic local-file reads (which do not prove provider scope behavior).
struct TextDocumentReader {
  // Native byte ceiling also permits the opt-in direct-reader CI profile.
  static let maxReadBytes = 16 * 1024 * 1024

  // The deployment owns this resource policy in Info.plist. A missing,
  // fractional or malformed value fails closed before reading image bytes.
  var imagePixelLimit: () -> Int? = {
    guard let number = Bundle(for: TextImportPlugin.self)
      .object(forInfoDictionaryKey: "KotohaImageTextMaxPixels") as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)),
      let value = number as? Int, value > 0 else { return nil }
    return value
  }

  var startScope: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
  var stopScope: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
  var coordinate: (URL, (URL) -> Void) throws -> Void = { url, accessor in
    var error: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error, byAccessor: accessor)
    if let error = error { throw error }
  }
  var fileSize: (URL) throws -> Int = { url in
    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
      throw CocoaError(.fileReadUnknown)
    }
    return size
  }
  var load: (URL, Int) throws -> Data = { url, maxBytes in
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var bytes = Data()
    // Also bound reads if the file size changed or was inaccurate.
    while let chunk = try file.read(upToCount: min(64 * 1024, maxBytes - bytes.count + 1)), !chunk.isEmpty {
      guard chunk.count <= maxBytes - bytes.count else { throw CocoaError(.fileReadTooLarge) }
      bytes.append(chunk)
    }
    return bytes
  }

  // Shared bounded load: scope, name policy, coordinate, pre-size check,
  // chunked read and post-size check. Text validates its suffix inside the
  // security scope exactly as before the backup route shared this path;
  // the backup entry point passes no name policy.
  private func loadBounded(
    _ url: URL,
    maxBytes: Int,
    validateName: ((URL) throws -> Void)? = nil
  ) throws -> Data {
    guard (1...Self.maxReadBytes).contains(maxBytes) else { throw CocoaError(.fileReadTooLarge) }
    let scoped = startScope(url)
    defer { if scoped { stopScope(url) } }
    try validateName?(url)
    // A false start can mean a local URL needs no scope. Try the real read.
    var bytes: Data?
    var readError: Error?
    try coordinate(url) { readableURL in
      do {
        guard (0...maxBytes).contains(try fileSize(readableURL)) else { throw TextImportFailure.tooLarge }
        bytes = try load(readableURL, maxBytes)
      } catch { readError = error }
    }
    if let readError = readError { throw readError }
    guard let bytes = bytes else { throw CocoaError(.fileReadUnknown) }
    guard bytes.count <= maxBytes else { throw TextImportFailure.tooLarge }
    return bytes
  }

  func read(_ url: URL, maxBytes: Int = TextDocumentReader.maxReadBytes) throws -> [String: Any] {
    let bytes = try loadBounded(url, maxBytes: maxBytes) { candidate in
      let name = candidate.lastPathComponent
      guard [".txt", ".md", ".markdown", ".srt", ".vtt", ".docx", ".odt", ".ods", ".odp", ".html", ".htm", ".epub", ".pptx", ".xlsx", ".pdf", ".json", ".csv", ".tsv", ".xml"].contains(where: name.lowercased().hasSuffix) else {
        throw TextImportFailure.unsupportedType
      }
    }
    return ["name": url.lastPathComponent, "bytes": FlutterStandardTypedData(bytes: bytes)]
  }

  func readImageText(_ url: URL, maxBytes: Int = TextDocumentReader.maxReadBytes,
                     sourceLanguage: String) throws -> String {
    guard let maxImagePixels = imagePixelLimit() else {
      throw TextImportFailure.imageRecognitionFailed
    }
    let bytes = try loadBounded(url, maxBytes: maxBytes)
    guard let imageSource = CGImageSourceCreateWithData(bytes as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil)
        as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0
    else { throw TextImportFailure.imageRecognitionFailed }
    let orientation: CGImagePropertyOrientation
    if let rawOrientation = properties[kCGImagePropertyOrientation] {
      guard let number = rawOrientation as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID(),
        !["f", "d"].contains(String(cString: number.objCType)),
        let rawValue = UInt32(exactly: number.int64Value),
        let value = CGImagePropertyOrientation(rawValue: rawValue) else {
        throw TextImportFailure.imageRecognitionFailed
      }
      orientation = value
    } else {
      orientation = .up
    }
    guard width <= maxImagePixels / height else {
      throw TextImportFailure.tooLarge
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.revision = VNRecognizeTextRequest.currentRevision
    request.usesLanguageCorrection = false

    let supportedLanguages: [String]
    do {
      supportedLanguages = try request.supportedRecognitionLanguages().sorted()
    } catch {
      throw TextImportFailure.imageRecognitionFailed
    }
    let requested = sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
    let exact = supportedLanguages.first {
      $0.caseInsensitiveCompare(requested) == .orderedSame
    }
    let base = requested.split(separator: "-").first.map(String.init) ?? ""
    let baseMatches = supportedLanguages.filter {
      let supportedBase = $0.split(separator: "-").first.map(String.init) ?? ""
      return !base.isEmpty && supportedBase.caseInsensitiveCompare(base) == .orderedSame
    }
    guard let language = exact ?? (baseMatches.count == 1 ? baseMatches.first : nil) else {
      throw TextImportFailure.imageLanguageUnavailable
    }
    request.recognitionLanguages = [language]

    do {
      try VNImageRequestHandler(data: bytes, orientation: orientation, options: [:])
        .perform([request])
    } catch {
      throw TextImportFailure.imageRecognitionFailed
    }
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
      .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !lines.isEmpty else { throw TextImportFailure.noTextRecognized }
    return lines.joined(separator: "\n")
  }

  // Backup restore accepts any file name; only the byte bound is enforced.
  func readBackup(_ url: URL, maxBytes: Int = TextDocumentReader.maxReadBytes) throws -> [String: Any] {
    let bytes = try loadBounded(url, maxBytes: maxBytes)
    return ["name": url.lastPathComponent, "bytes": FlutterStandardTypedData(bytes: bytes)]
  }
}

final class TextImportPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  private enum DiagnosticSignal: String {
    case requestRejectedInvalidLimit = "nativeRequest=rejected_invalidLimit"
    case requestRejectedDetached = "nativeRequest=rejected_detached"
    case requestRejectedBusy = "nativeRequest=rejected_busy"
    case requestRejectedNoActiveScene = "nativeRequest=rejected_noActiveScene"
    case requestRejectedWriteFailed = "nativeRequest=rejected_writeFailed"
    case requestAccepted = "nativeRequest=accepted"
    case presentationAttempted = "nativePresentation=attempted"
    case presentationFailed = "nativePresentation=failed"
    case presentationShown = "nativePresentation=shown"
    case presentationAbandoned = "nativePresentation=abandoned"
    case adaptiveDismissal = "nativeDismissal=adaptive"
    case pickerCancellation = "nativeDismissal=pickerCancelled"
  }

  private enum RequestKind {
    case textOpen
    case imageTextOpen
    case backupOpen
    case backupCreate
  }

  private final class Request {
    let kind: RequestKind
    let maxBytes: Int
    let suggestedName: String?
    let tempURL: URL?
    let sourceLanguage: String?
    var result: FlutterResult?
    var reading = false
    init(_ result: @escaping FlutterResult, kind: RequestKind, maxBytes: Int,
         suggestedName: String? = nil, tempURL: URL? = nil, sourceLanguage: String? = nil) {
      self.result = result
      self.kind = kind
      self.maxBytes = maxBytes
      self.suggestedName = suggestedName
      self.tempURL = tempURL
      self.sourceLanguage = sourceLanguage
    }
  }
  private var attached = true
  private var pending: Request?
  private(set) var picker: UIDocumentPickerViewController?
  private weak var activePresentationController: UIPresentationController?
  var reader = TextDocumentReader()
  // The default uses UIKit. Native unit tests inject a non-presenting boundary so
  // they can exercise request/delegate lifecycle without launching Files UI.
  // Pass the controller created by UIKit back through the same delegate path.
  var presentPicker: (UIViewController, UIDocumentPickerViewController,
                      @escaping (UIPresentationController?) -> Void) -> Void = {
    presenter, picker, completion in
    presenter.present(picker, animated: true) { completion(picker.presentationController) }
  }
  var pickerIsPresented: (UIDocumentPickerViewController) -> Bool = { $0.presentingViewController != nil }
  var dismissPicker: (UIDocumentPickerViewController) -> Void = { $0.dismiss(animated: false) }

  // Fixed, debug-only lifecycle categories let hosted XCUI failures distinguish
  // channel rejection, UIKit presentation, and dismissal without document data.
  private func logDiagnostic(_ signal: DiagnosticSignal) {
    #if DEBUG
    NSLog("[KotohaTextImport] %@", signal.rawValue)
    #endif
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = TextImportPlugin()
    let channel = FlutterMethodChannel(name: "org.kotoha/text_import", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: channel)
    registrar.publish(plugin)
  }

  static func activePresenter() -> UIViewController? {
    // Kotoha is single-scene. Never guess between several active windows.
    let windows = UIApplication.shared.connectedScenes
      .filter { $0.activationState == .foregroundActive }
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }.filter { $0.isKeyWindow }
    guard windows.count == 1, var presenter = windows.first?.rootViewController else { return nil }
    while let presented = presenter.presentedViewController { presenter = presented }
    guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
      presenter.transitionCoordinator == nil, presenter.viewIfLoaded?.window != nil else { return nil }
    return presenter
  }

  static func makePicker(presenter: UIViewController, imageOnly: Bool = false) -> UIDocumentPickerViewController {
    // Filters are advisory. Text accepts data so a provider's unknown Markdown
    // UTI is not excluded; image recognition asks for the OS image type.
    let contentTypes: [UTType] = imageOnly ? [.image] : [.data]
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
    picker.allowsMultipleSelection = false
    picker.modalPresentationStyle = .formSheet
    if let popover = picker.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = presenter.view.bounds
    }
    return picker
  }

  static func makeExportPicker(presenter: UIViewController, sourceURL: URL) -> UIDocumentPickerViewController {
    // Deployment target is iOS 15, so forExporting:asCopy: (iOS 14+) is available
    // without a version guard. asCopy:true lets the system copy the temp file;
    // the plugin never moves or deletes the export destination.
    let picker = UIDocumentPickerViewController(forExporting: [sourceURL], asCopy: true)
    picker.allowsMultipleSelection = false
    picker.modalPresentationStyle = .formSheet
    if let popover = picker.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = presenter.view.bounds
    }
    return picker
  }

  private static func validatedMaxBytes(_ arguments: Any?) -> Int? {
    guard let number = (arguments as? [String: Any])?["maxBytes"] as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)),
      let maxBytes = number as? Int, (1...TextDocumentReader.maxReadBytes).contains(maxBytes) else {
      return nil
    }
    return maxBytes
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "open": openText(call, result: result)
    case "openImageText": openImageText(call, result: result)
    case "openBackup": openBackup(call, result: result)
    case "createBackup": createBackup(call, result: result)
    default: result(FlutterMethodNotImplemented); return
    }
  }

  private func openText(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let maxBytes = Self.validatedMaxBytes(call.arguments) else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    presentOpenPicker(kind: .textOpen, maxBytes: maxBytes, result: result)
  }

  private func openImageText(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
      let maxBytes = Self.validatedMaxBytes(arguments),
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64 else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result(Self.failure(TextImportFailure.imageLanguageUnavailable.channelCode)); return
    }
    presentOpenPicker(kind: .imageTextOpen, maxBytes: maxBytes,
                      sourceLanguage: sourceLanguage, result: result)
  }

  private func openBackup(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let maxBytes = Self.validatedMaxBytes(call.arguments) else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    presentOpenPicker(kind: .backupOpen, maxBytes: maxBytes, result: result)
  }

  private func presentOpenPicker(kind: RequestKind, maxBytes: Int,
                                 sourceLanguage: String? = nil,
                                 result: @escaping FlutterResult) {
    guard attached else {
      logDiagnostic(.requestRejectedDetached)
      result(Self.failure("detached")); return
    }
    guard pending == nil else {
      logDiagnostic(.requestRejectedBusy)
      result(FlutterError(code: "busy", message: "Import already active.", details: nil)); return
    }
    guard let presenter = Self.activePresenter() else {
      logDiagnostic(.requestRejectedNoActiveScene)
      result(FlutterError(code: "unavailable", message: "No active scene.", details: nil)); return
    }
    let request = Request(result, kind: kind, maxBytes: maxBytes,
                          sourceLanguage: sourceLanguage)
    pending = request
    logDiagnostic(.requestAccepted)
    let picker = Self.makePicker(presenter: presenter, imageOnly: kind == .imageTextOpen)
    self.picker = picker
    picker.delegate = self
    present(picker, request: request, presenter: presenter)
  }

  private func createBackup(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Mirrors the Android bridge: malformed name/payload is invalid_limit.
    // Dart pre-validates; this stays defensive.
    guard let args = call.arguments as? [String: Any],
      let name = args["name"] as? String,
      !name.isEmpty, !name.contains("/"), !name.contains("\\") else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    let payload: Data?
    if let typed = args["bytes"] as? FlutterStandardTypedData {
      payload = typed.data
    } else if let raw = args["bytes"] as? Data {
      payload = raw
    } else {
      payload = nil
    }
    guard let bytes = payload, (1...TextDocumentReader.maxReadBytes).contains(bytes.count) else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    guard attached else {
      logDiagnostic(.requestRejectedDetached)
      result(Self.failure("detached")); return
    }
    guard pending == nil else {
      logDiagnostic(.requestRejectedBusy)
      result(FlutterError(code: "busy", message: "Import already active.", details: nil)); return
    }
    guard let presenter = Self.activePresenter() else {
      logDiagnostic(.requestRejectedNoActiveScene)
      result(FlutterError(code: "unavailable", message: "No active scene.", details: nil)); return
    }
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: tempURL.path) {
      try? FileManager.default.removeItem(at: tempURL)
    }
    do {
      try bytes.write(to: tempURL, options: .atomic)
    } catch {
      logDiagnostic(.requestRejectedWriteFailed)
      result(Self.failure("write_failed")); return
    }
    let request = Request(result, kind: .backupCreate, maxBytes: bytes.count,
                          suggestedName: name, tempURL: tempURL)
    pending = request
    logDiagnostic(.requestAccepted)
    let picker = Self.makeExportPicker(presenter: presenter, sourceURL: tempURL)
    self.picker = picker
    picker.delegate = self
    present(picker, request: request, presenter: presenter)
  }

  private func present(_ picker: UIDocumentPickerViewController, request: Request, presenter: UIViewController) {
    logDiagnostic(.presentationAttempted)
    presentPicker(presenter, picker) { [weak self, weak picker] presentationController in
      // Detach or a failed presentation must not leave a pending channel call.
      guard let picker = picker else { return }
      guard let self = self else { picker.dismiss(animated: false); return }
      guard self.pending === request else {
        self.logDiagnostic(.presentationAbandoned)
        self.dismissPicker(picker)
        return
      }
      guard self.pickerIsPresented(picker) else {
        self.logDiagnostic(.presentationFailed)
        self.finish(request, value: Self.failure("presentation_failed"))
        return
      }
      self.logDiagnostic(.presentationShown)
      // UIKit creates this controller during presentation; install dismissal
      // handling only after that creation is complete. Retain it weakly so the
      // same delegate assignment is cleared when this request finishes.
      self.activePresentationController = presentationController
      presentationController?.delegate = self
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard presentationController.presentedViewController === picker,
      let request = pending, !request.reading else { return }
    logDiagnostic(.adaptiveDismissal)
    finish(request, value: nil)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard controller === picker, let request = pending, !request.reading else { return }
    logDiagnostic(.pickerCancellation)
    finish(request, value: nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard controller === picker, let request = pending, !request.reading else { return }
    guard urls.count == 1, let url = urls.first, url.isFileURL else {
      finish(request, value: Self.failure("invalid_selection")); return
    }
    if request.kind == .backupCreate {
      // asCopy:true already copied the temp file to the destination; report
      // the suggested name without moving or deleting the destination.
      finish(request, value: ["name": request.suggestedName ?? url.lastPathComponent])
      return
    }
    request.reading = true
    let reader = self.reader
    let kind = request.kind
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let value: Any
      do {
        switch kind {
        case .textOpen:
          value = try reader.read(url, maxBytes: request.maxBytes)
        case .imageTextOpen:
          guard let sourceLanguage = request.sourceLanguage else {
            throw TextImportFailure.imageLanguageUnavailable
          }
          value = try reader.readImageText(url, maxBytes: request.maxBytes,
                                           sourceLanguage: sourceLanguage)
        case .backupOpen:
          value = try reader.readBackup(url, maxBytes: request.maxBytes)
        case .backupCreate:
          value = Self.failure("invalid_selection")
        }
      } catch let error as TextImportFailure {
        value = Self.failure(error.channelCode)
      } catch let error as CocoaError where error.code == .fileReadTooLarge {
        value = Self.failure("too_large")
      } catch {
        value = Self.failure("read_failed")
      }
      DispatchQueue.main.async { [weak self] in self?.finish(request, value: value) }
    }
  }

  private static func failure(_ code: String) -> FlutterError {
    FlutterError(code: code, message: "Could not import this document.", details: nil)
  }

  private func finish(_ request: Request, value: Any?) {
    guard pending === request else { return }
    pending = nil
    picker?.delegate = nil
    activePresentationController?.delegate = nil
    activePresentationController = nil
    picker = nil
    if request.kind == .backupCreate, let tempURL = request.tempURL {
      try? FileManager.default.removeItem(at: tempURL)
    }
    let result = request.result
    request.result = nil
    result?(value)
  }

  func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    attached = false
    let presented = picker
    if let request = pending { finish(request, value: Self.failure("detached")) }
    presented?.delegate = nil
    if let presented = presented { dismissPicker(presented) }
  }
}
