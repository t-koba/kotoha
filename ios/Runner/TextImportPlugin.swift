import CoreFoundation
import AVFoundation
import CoreGraphics
import Flutter
import ImageIO
import Speech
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
  case audioTooLarge
  case audioLanguageUnavailable
  case audioOnDeviceUnavailable
  case speechPermissionDenied
  case audioNoSpeech
  case audioRecognitionFailed

  var channelCode: String {
    switch self {
    case .unsupportedType: return "unsupported_type"
    case .tooLarge: return "too_large"
    case .imageLanguageUnavailable: return "image_language_unavailable"
    case .noTextRecognized: return "no_text_recognized"
    case .imageRecognitionFailed: return "image_recognition_failed"
    case .audioTooLarge: return "audio_too_large"
    case .audioLanguageUnavailable: return "audio_language_unavailable"
    case .audioOnDeviceUnavailable: return "audio_on_device_unavailable"
    case .speechPermissionDenied: return "speech_permission_denied"
    case .audioNoSpeech: return "audio_no_speech"
    case .audioRecognitionFailed: return "audio_recognition_failed"
    }
  }
}

// Owns the unique app-private temporary directory and active AVFoundation
// export for one selected movie so cancellation can stop both promptly.
final class AudioExtractionWorkspace {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("kotoha-audio-" + UUID().uuidString, isDirectory: true)

  private let lock = NSLock()
  private var cancelled = false
  private var exportSession: AVAssetExportSession?

  func createDirectory() throws {
    lock.lock()
    defer { lock.unlock() }
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
  }

  var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func attach(exportSession: AVAssetExportSession) -> Bool {
    lock.lock()
    if cancelled {
      lock.unlock()
      exportSession.cancelExport()
      return false
    }
    self.exportSession = exportSession
    lock.unlock()
    return true
  }

  func detach(exportSession: AVAssetExportSession) {
    lock.lock()
    if let current = self.exportSession, current === exportSession {
      self.exportSession = nil
    }
    lock.unlock()
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let active = exportSession
    exportSession = nil
    lock.unlock()
    active?.cancelExport()
  }

  func removeDirectory() {
    lock.lock()
    defer { lock.unlock() }
    try? FileManager.default.removeItem(at: directory)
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

  var audioTextEnabled: () -> Bool = {
    guard let number = Bundle(for: TextImportPlugin.self)
      .object(forInfoDictionaryKey: "KotohaAudioTextEnabled") as? NSNumber,
      CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
    return number.boolValue
  }
  var audioDurationLimit: () -> TimeInterval? = {
    guard let number = Bundle(for: TextImportPlugin.self)
      .object(forInfoDictionaryKey: "KotohaAudioTextMaxSeconds") as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)),
      let value = number as? Int, value > 0 else { return nil }
    return TimeInterval(value)
  }
  var audioDuration: (URL) throws -> TimeInterval = { url in
    let file = try AVAudioFile(forReading: url)
    let duration = Double(file.length) / file.processingFormat.sampleRate
    guard duration.isFinite, duration > 0 else {
      throw TextImportFailure.audioNoSpeech
    }
    return duration
  }
  var exportMovieAudio: (AVAssetExportSession, @escaping (Result<Void, Error>) -> Void) -> Void = {
    session, completion in
    session.exportAsynchronously {
      if session.status == .completed {
        completion(.success(()))
      } else {
        completion(.failure(session.error ?? CocoaError(.fileWriteUnknown)))
      }
    }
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
  var streamCopy: (URL, URL, Int, () -> Bool) throws -> Void = {
    source, destination, maxBytes, isCancelled in
    if isCancelled() { throw TextImportFailure.audioRecognitionFailed }
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    guard FileManager.default.createFile(
      atPath: destination.path,
      contents: nil,
      attributes: [.posixPermissions: 0o600]
    ) else { throw CocoaError(.fileWriteUnknown) }
    let output = try FileHandle(forWritingTo: destination)
    defer { try? output.close() }
    var copied = 0
    while true {
      if isCancelled() { throw TextImportFailure.audioRecognitionFailed }
      guard let chunk = try input.read(upToCount: min(64 * 1024, maxBytes - copied + 1)),
        !chunk.isEmpty else { break }
      guard chunk.count <= maxBytes - copied else { throw TextImportFailure.audioTooLarge }
      try output.write(contentsOf: chunk)
      copied += chunk.count
    }
    guard copied > 0 else { throw TextImportFailure.audioRecognitionFailed }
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

  static func matchingRecognitionLanguage(
    _ sourceLanguage: String,
    supportedLanguages: [String]
  ) -> String? {
    let requested = sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
    guard !requested.isEmpty else { return nil }
    let supported = supportedLanguages.sorted()
    if let exact = supported.first(where: {
      $0.replacingOccurrences(of: "_", with: "-")
        .caseInsensitiveCompare(requested) == .orderedSame
    }) { return exact }
    let base = requested.split(separator: "-").first.map(String.init) ?? ""
    let matches = supported.filter {
      let candidateBase = $0.replacingOccurrences(of: "_", with: "-")
        .split(separator: "-").first.map(String.init) ?? ""
      return !base.isEmpty && candidateBase.caseInsensitiveCompare(base) == .orderedSame
    }
    return matches.count == 1 ? matches.first : nil
  }

  static func isMovieSelection(_ url: URL) -> Bool {
    guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else {
      return false
    }
    return type.conforms(to: .movie) || type.conforms(to: .video)
  }

  func beginAudioAccess(
    _ url: URL,
    maxBytes: Int
  ) throws -> (stop: () -> Void, duration: TimeInterval) {
    guard (1...Self.maxReadBytes).contains(maxBytes),
      let durationLimit = audioDurationLimit() else {
      throw TextImportFailure.audioRecognitionFailed
    }
    let scoped = startScope(url)
    do {
      var duration: TimeInterval?
      var readError: Error?
      try coordinate(url) { readableURL in
        do {
          let size = try fileSize(readableURL)
          guard (1...maxBytes).contains(size) else {
            throw TextImportFailure.audioTooLarge
          }
          duration = try audioDuration(readableURL)
          guard let duration = duration, duration <= durationLimit else {
            throw TextImportFailure.audioTooLarge
          }
        } catch { readError = error }
      }
      if let readError = readError { throw readError }
      guard let duration = duration else { throw TextImportFailure.audioRecognitionFailed }
      let stop = { if scoped { self.stopScope(url) } }
      return (stop, duration)
    } catch {
      if scoped { stopScope(url) }
      throw error
    }
  }

  private func snapshotMovie(
    _ url: URL,
    maxBytes: Int,
    to destination: URL,
    isCancelled: () -> Bool
  ) throws {
    let scoped = startScope(url)
    defer { if scoped { stopScope(url) } }
    var copyError: Error?
    try coordinate(url) { readableURL in
      do {
        let size = try fileSize(readableURL)
        guard (1...maxBytes).contains(size) else {
          throw TextImportFailure.audioTooLarge
        }
        try streamCopy(readableURL, destination, maxBytes, isCancelled)
      } catch { copyError = error }
    }
    if let copyError = copyError { throw copyError }
  }

  private static func snapshotExtension(for url: URL) -> String {
    let ext = url.pathExtension.lowercased()
    guard !ext.isEmpty, ext.count <= 16,
      ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
      return ".mov"
    }
    return "." + ext
  }

  // Call on a background queue: the bounded snapshot copy is synchronous and
  // must finish inside coordinated access before asynchronous extraction starts.
  func beginMovieAudioAccess(
    _ url: URL,
    maxBytes: Int,
    workspace: AudioExtractionWorkspace,
    completion: @escaping (
      Result<(url: URL, duration: TimeInterval, stop: () -> Void), TextImportFailure>
    ) -> Void
  ) {
    let fail: (TextImportFailure) -> Void = { failure in
      workspace.cancel()
      workspace.removeDirectory()
      completion(.failure(failure))
    }
    guard (1...Self.maxReadBytes).contains(maxBytes),
      let durationLimit = audioDurationLimit() else {
      fail(.audioRecognitionFailed)
      return
    }
    let snapshotURL = workspace.directory
      .appendingPathComponent("source" + Self.snapshotExtension(for: url))
    let outputURL = workspace.directory.appendingPathComponent("audio.m4a")
    do {
      try workspace.createDirectory()
      guard !workspace.isCancelled else { throw TextImportFailure.audioRecognitionFailed }
      try snapshotMovie(
        url, maxBytes: maxBytes, to: snapshotURL,
        isCancelled: { workspace.isCancelled }
      )
    } catch let error as TextImportFailure {
      fail(error)
      return
    } catch {
      fail(.audioRecognitionFailed)
      return
    }
    let asset = AVURLAsset(url: snapshotURL)
    let exportMovieAudio = self.exportMovieAudio
    asset.loadValuesAsynchronously(forKeys: ["tracks", "duration"]) {
      do {
        guard !workspace.isCancelled else { throw TextImportFailure.audioRecognitionFailed }
        var tracksError: NSError?
        guard asset.statusOfValue(forKey: "tracks", error: &tracksError) == .loaded else {
          if let error = tracksError { throw error }
          throw TextImportFailure.audioRecognitionFailed
        }
        var durationError: NSError?
        guard asset.statusOfValue(forKey: "duration", error: &durationError) == .loaded else {
          if let error = durationError { throw error }
          throw TextImportFailure.audioRecognitionFailed
        }
        let audioTracks = asset.tracks(withMediaType: .audio)
        guard audioTracks.count == 1, let audioTrack = audioTracks.first else {
          throw TextImportFailure.audioRecognitionFailed
        }
        let seconds = CMTimeGetSeconds(asset.duration)
        guard seconds.isFinite, seconds > 0 else { throw TextImportFailure.audioNoSpeech }
        guard seconds <= durationLimit else { throw TextImportFailure.audioTooLarge }
        let trackRange = audioTrack.timeRange
        let trackSeconds = CMTimeGetSeconds(trackRange.duration)
        guard trackSeconds.isFinite, trackSeconds > 0 else {
          throw TextImportFailure.audioNoSpeech
        }
        let composition = AVMutableComposition()
        guard let compositionTrack = composition.addMutableTrack(
          withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw TextImportFailure.audioRecognitionFailed }
        try compositionTrack.insertTimeRange(
          CMTimeRange(start: trackRange.start, duration: trackRange.duration),
          of: audioTrack, at: .zero
        )
        guard let exporter = AVAssetExportSession(
          asset: composition, presetName: AVAssetExportPresetAppleM4A
        ) else { throw TextImportFailure.audioRecognitionFailed }
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        exporter.shouldOptimizeForNetworkUse = false
        guard workspace.attach(exportSession: exporter) else {
          throw TextImportFailure.audioRecognitionFailed
        }
        exportMovieAudio(exporter) { result in
          workspace.detach(exportSession: exporter)
          if workspace.isCancelled {
            fail(.audioRecognitionFailed)
            return
          }
          switch result {
          case .failure:
            fail(.audioRecognitionFailed)
          case .success:
            guard !workspace.isCancelled else {
              fail(.audioRecognitionFailed)
              return
            }
            let stop: () -> Void = {
              workspace.cancel()
              workspace.removeDirectory()
            }
            completion(.success((url: outputURL, duration: seconds, stop: stop)))
          }
        }
        // Cancellation can race between attach and exportAsynchronously. Make
        // sure a session started in that interval is cancelled too.
        if workspace.isCancelled { exporter.cancelExport() }
      } catch let error as TextImportFailure {
        fail(error)
      } catch {
        fail(.audioRecognitionFailed)
      }
    }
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
    let observations = try recognize(
      with: VNImageRequestHandler(data: bytes, orientation: orientation, options: [:]),
      sourceLanguage: sourceLanguage
    )
    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
      .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !lines.isEmpty else { throw TextImportFailure.noTextRecognized }
    return lines.joined(separator: "\n")
  }

  private func recognize(
    with handler: VNImageRequestHandler,
    sourceLanguage: String
  ) throws -> [VNRecognizedTextObservation] {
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
    guard let language = Self.matchingRecognitionLanguage(
      sourceLanguage, supportedLanguages: supportedLanguages
    ) else {
      throw TextImportFailure.imageLanguageUnavailable
    }
    request.recognitionLanguages = [language]
    do {
      try handler.perform([request])
    } catch {
      throw TextImportFailure.imageRecognitionFailed
    }
    return request.results ?? []
  }

  func recognizePdfPageText(
    _ bytes: Data,
    pageIndex: Int,
    maxBytes: Int = TextDocumentReader.maxReadBytes,
    sourceLanguage: String
  ) throws -> [String: Any] {
    guard (1...Self.maxReadBytes).contains(maxBytes), bytes.count <= maxBytes else {
      throw TextImportFailure.tooLarge
    }
    guard let maxImagePixels = imagePixelLimit(),
      let provider = CGDataProvider(data: bytes as CFData),
      let document = CGPDFDocument(provider),
      pageIndex >= 0, pageIndex < document.numberOfPages,
      let page = document.page(at: pageIndex + 1) else {
      throw TextImportFailure.imageRecognitionFailed
    }
    let cropBox = page.getBoxRect(.cropBox)
    let cropValues = [cropBox.minX, cropBox.minY, cropBox.width, cropBox.height]
    guard cropValues.allSatisfy(\.isFinite), cropBox.width > 0, cropBox.height > 0 else {
      throw TextImportFailure.imageRecognitionFailed
    }
    let rotation = ((page.rotationAngle % 360) + 360) % 360
    guard rotation % 90 == 0 else { throw TextImportFailure.imageRecognitionFailed }
    let swapsAxes = rotation == 90 || rotation == 270
    let renderedWidth = swapsAxes ? cropBox.height : cropBox.width
    let renderedHeight = swapsAxes ? cropBox.width : cropBox.height
    let area = Double(renderedWidth) * Double(renderedHeight)
    guard area.isFinite, area > 0 else { throw TextImportFailure.tooLarge }
    let scale = min(2.0, sqrt(Double(maxImagePixels) / area))
    let widthValue = floor(Double(renderedWidth) * scale)
    let heightValue = floor(Double(renderedHeight) * scale)
    guard widthValue.isFinite, heightValue.isFinite,
      widthValue >= 1, heightValue >= 1,
      widthValue <= Double(maxImagePixels), heightValue <= Double(maxImagePixels) else {
      throw TextImportFailure.tooLarge
    }
    let width = Int(widthValue)
    let height = Int(heightValue)
    guard width <= maxImagePixels / height else { throw TextImportFailure.tooLarge }
    let renderRect = CGRect(x: 0, y: 0, width: width, height: height)
    let transform = page.getDrawingTransform(
      .cropBox, rect: renderRect, rotate: 0, preserveAspectRatio: true
    )
    let inverse = transform.inverted()
    let transformValues = [transform.a, transform.b, transform.c, transform.d,
                           transform.tx, transform.ty, inverse.a, inverse.b,
                           inverse.c, inverse.d, inverse.tx, inverse.ty]
    guard transformValues.allSatisfy(\.isFinite) else {
      throw TextImportFailure.imageRecognitionFailed
    }
    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { throw TextImportFailure.imageRecognitionFailed }
    context.setFillColor(UIColor.white.cgColor)
    context.fill(renderRect)
    context.concatenate(transform)
    context.drawPDFPage(page)
    guard let image = context.makeImage() else {
      throw TextImportFailure.imageRecognitionFailed
    }
    let observations = try recognize(
      with: VNImageRequestHandler(cgImage: image, options: [:]),
      sourceLanguage: sourceLanguage
    )
    var regions: [[String: Any]] = []
    for observation in observations {
      guard let text = observation.topCandidates(1).first?.string,
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
      let box = observation.boundingBox
      let boxValues = [box.minX, box.minY, box.width, box.height]
      guard boxValues.allSatisfy(\.isFinite), box.width > 0, box.height > 0 else { continue }
      let rasterBounds = CGRect(
        x: box.minX * CGFloat(width), y: box.minY * CGFloat(height),
        width: box.width * CGFloat(width), height: box.height * CGFloat(height)
      )
      let pageBounds = rasterBounds.applying(inverse).intersection(cropBox)
      guard !pageBounds.isNull, pageBounds.width > 0, pageBounds.height > 0 else { continue }
      regions.append([
        "left": Double(pageBounds.minX), "bottom": Double(pageBounds.minY),
        "right": Double(pageBounds.maxX), "top": Double(pageBounds.maxY), "text": text,
      ])
    }
    guard !regions.isEmpty else { throw TextImportFailure.noTextRecognized }
    return ["pageIndex": pageIndex, "regions": regions]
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
    case audioTextOpen
    case backupOpen
    case backupCreate
  }

  private final class Request {
    let kind: RequestKind
    let maxBytes: Int
    let suggestedName: String?
    let tempURL: URL?
    let sourceLanguage: String?
    let requestId: String?
    var result: FlutterResult?
    var reading = false
    var speechTask: SFSpeechRecognitionTask?
    var stopAudioAccess: (() -> Void)?
    var audioWorkspace: AudioExtractionWorkspace?
    init(_ result: @escaping FlutterResult, kind: RequestKind, maxBytes: Int,
         suggestedName: String? = nil, tempURL: URL? = nil, sourceLanguage: String? = nil,
         requestId: String? = nil) {
      self.result = result
      self.kind = kind
      self.maxBytes = maxBytes
      self.suggestedName = suggestedName
      self.tempURL = tempURL
      self.sourceLanguage = sourceLanguage
      self.requestId = requestId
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

  private enum PickerContent {
    case data
    case image
    case audio
  }

  private static func makePicker(
    presenter: UIViewController,
    content: PickerContent = .data
  ) -> UIDocumentPickerViewController {
    // Filters are advisory. Text accepts data so a provider's unknown Markdown
    // UTI is not excluded; image and audio/video routes request their OS media types.
    let contentTypes: [UTType]
    switch content {
    case .data: contentTypes = [.data]
    case .image: contentTypes = [.image]
    case .audio: contentTypes = [.audio, .movie, .video]
    }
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
    case "recognizePdfPageText": recognizePdfPageText(call, result: result)
    case "openAudioText": openAudioText(call, result: result)
    case "cancelAudioText": cancelAudioText(call, result: result)
    case "audioTextEnabled": result(reader.audioTextEnabled())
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

  private func recognizePdfPageText(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard let arguments = call.arguments as? [String: Any],
      let maxBytes = Self.validatedMaxBytes(arguments),
      let typed = arguments["bytes"] as? FlutterStandardTypedData,
      let pageNumber = arguments["pageIndex"] as? NSNumber,
      CFGetTypeID(pageNumber) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: pageNumber.objCType)),
      let pageIndex = pageNumber as? Int, pageIndex >= 0,
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64 else {
      result(Self.failure("invalid_request")); return
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result(Self.failure(TextImportFailure.imageLanguageUnavailable.channelCode)); return
    }
    let reader = self.reader
    let bytes = typed.data
    DispatchQueue.global(qos: .userInitiated).async {
      let value: Any
      do {
        value = try reader.recognizePdfPageText(
          bytes, pageIndex: pageIndex, maxBytes: maxBytes, sourceLanguage: sourceLanguage
        )
      } catch let error as TextImportFailure {
        value = Self.failure(error.channelCode)
      } catch {
        value = Self.failure(TextImportFailure.imageRecognitionFailed.channelCode)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func openAudioText(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
      let maxBytes = Self.validatedMaxBytes(arguments),
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64,
      let requestId = arguments["requestId"] as? String,
      !requestId.isEmpty, requestId.utf8.count <= 64,
      requestId.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result(Self.failure(TextImportFailure.audioLanguageUnavailable.channelCode)); return
    }
    guard reader.audioTextEnabled() else {
      result(Self.failure("audio_feature_disabled")); return
    }
    presentOpenPicker(kind: .audioTextOpen, maxBytes: maxBytes,
                      sourceLanguage: sourceLanguage, requestId: requestId, result: result)
  }

  private func cancelAudioText(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let requestId = (call.arguments as? [String: Any])?["requestId"] as? String,
      !requestId.isEmpty, requestId.utf8.count <= 64 else {
      result(Self.failure("invalid_limit")); return
    }
    guard let request = pending, request.kind == .audioTextOpen,
      request.requestId == requestId else {
      result(nil); return
    }
    let presented = picker
    finish(request, value: nil)
    if let presented = presented { dismissPicker(presented) }
    result(nil)
  }

  private func openBackup(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let maxBytes = Self.validatedMaxBytes(call.arguments) else {
      logDiagnostic(.requestRejectedInvalidLimit)
      result(Self.failure("invalid_limit")); return
    }
    presentOpenPicker(kind: .backupOpen, maxBytes: maxBytes, result: result)
  }

  private func presentOpenPicker(kind: RequestKind, maxBytes: Int,
                                 sourceLanguage: String? = nil, requestId: String? = nil,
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
                          sourceLanguage: sourceLanguage, requestId: requestId)
    pending = request
    logDiagnostic(.requestAccepted)
    let content: PickerContent = kind == .imageTextOpen ? .image :
      (kind == .audioTextOpen ? .audio : .data)
    let picker = Self.makePicker(presenter: presenter, content: content)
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
    if request.kind == .audioTextOpen {
      startAudioTextRecognition(url, request: request)
      return
    }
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
        case .audioTextOpen:
          value = Self.failure(TextImportFailure.audioRecognitionFailed.channelCode)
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

  private func startAudioTextRecognition(_ url: URL, request: Request) {
    guard let sourceLanguage = request.sourceLanguage else {
      finish(request, value: Self.failure(TextImportFailure.audioLanguageUnavailable.channelCode))
      return
    }
    let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier)
    guard let language = TextDocumentReader.matchingRecognitionLanguage(
      sourceLanguage, supportedLanguages: supported
    ), let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
      finish(request, value: Self.failure(TextImportFailure.audioLanguageUnavailable.channelCode))
      return
    }
    guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      finish(request, value: Self.failure(TextImportFailure.audioOnDeviceUnavailable.channelCode))
      return
    }
    SFSpeechRecognizer.requestAuthorization { [weak self, weak request] status in
      DispatchQueue.main.async {
        guard let self = self, let request = request, self.pending === request else { return }
        guard status == .authorized else {
          self.finish(request, value: Self.failure(TextImportFailure.speechPermissionDenied.channelCode))
          return
        }
        guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
          self.finish(request, value: Self.failure(TextImportFailure.audioOnDeviceUnavailable.channelCode))
          return
        }
        let reader = self.reader
        let maxBytes = request.maxBytes
        if TextDocumentReader.isMovieSelection(url) {
          let workspace = AudioExtractionWorkspace()
          request.audioWorkspace = workspace
          DispatchQueue.global(qos: .userInitiated).async { [weak self, weak request] in
            reader.beginMovieAudioAccess(
              url, maxBytes: maxBytes, workspace: workspace
            ) { result in
              DispatchQueue.main.async {
                guard let self = self, let request = request, self.pending === request else {
                  workspace.cancel()
                  workspace.removeDirectory()
                  return
                }
                switch result {
                case .failure(let failure):
                  self.finish(request, value: Self.failure(failure.channelCode))
                case .success(let access):
                  request.audioWorkspace = nil
                  self.startSpeechRecognition(
                    recognizer, audioURL: access.url, request: request,
                    stopAudioAccess: access.stop
                  )
                }
              }
            }
          }
          return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak request] in
          do {
            let access = try reader.beginAudioAccess(url, maxBytes: maxBytes)
            DispatchQueue.main.async {
              guard let self = self, let request = request, self.pending === request else {
                access.stop()
                return
              }
              self.startSpeechRecognition(
                recognizer, audioURL: url, request: request,
                stopAudioAccess: access.stop
              )
            }
          } catch let error as TextImportFailure {
            DispatchQueue.main.async {
              guard let self = self, let request = request, self.pending === request else { return }
              self.finish(request, value: Self.failure(error.channelCode))
            }
          } catch {
            DispatchQueue.main.async {
              guard let self = self, let request = request, self.pending === request else { return }
              self.finish(request, value: Self.failure(TextImportFailure.audioRecognitionFailed.channelCode))
            }
          }
        }
      }
    }
  }

  private func startSpeechRecognition(
    _ recognizer: SFSpeechRecognizer,
    audioURL: URL,
    request: Request,
    stopAudioAccess: @escaping () -> Void
  ) {
    guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      stopAudioAccess()
      finish(request, value: Self.failure(TextImportFailure.audioOnDeviceUnavailable.channelCode))
      return
    }
    guard recognizer.isAvailable,
      let speechRequest = Self.makeOnDeviceSpeechRequest(
        url: audioURL, supported: recognizer.supportsOnDeviceRecognition
      ) else {
      stopAudioAccess()
      finish(request, value: Self.failure(TextImportFailure.audioOnDeviceUnavailable.channelCode))
      return
    }
    request.stopAudioAccess = stopAudioAccess
    let task = recognizer.recognitionTask(with: speechRequest) { [weak self, weak request] result, error in
      DispatchQueue.main.async {
        guard let self = self, let request = request, self.pending === request else { return }
        if error != nil {
          self.finish(request, value: Self.failure(TextImportFailure.audioRecognitionFailed.channelCode))
          return
        }
        guard let result = result, result.isFinal else { return }
        request.speechTask = nil
        let text = result.bestTranscription.formattedString
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
          self.finish(request, value: Self.failure(TextImportFailure.audioNoSpeech.channelCode))
        } else {
          self.finish(request, value: text)
        }
      }
    }
    if pending === request {
      request.speechTask = task
    } else {
      task.cancel()
    }
  }

  static func makeOnDeviceSpeechRequest(
    url: URL,
    supported: Bool
  ) -> SFSpeechURLRecognitionRequest? {
    guard supported else { return nil }
    let request = SFSpeechURLRecognitionRequest(url: url)
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    return request
  }

  private static func failure(_ code: String) -> FlutterError {
    FlutterError(code: code, message: "Could not import this document.", details: nil)
  }

  private func finish(_ request: Request, value: Any?) {
    guard pending === request else { return }
    pending = nil
    request.speechTask?.cancel()
    request.speechTask = nil
    request.stopAudioAccess?()
    request.stopAudioAccess = nil
    // The extraction callback owns temporary-file removal. Deleting here can
    // race an AVAssetExportSession that is still unwinding after cancellation.
    request.audioWorkspace?.cancel()
    request.audioWorkspace = nil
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
