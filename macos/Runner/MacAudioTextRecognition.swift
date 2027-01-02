import AVFoundation
import CoreFoundation
import FlutterMacOS
import Foundation
import Speech

private enum MacAudioTextRecognitionFailure: Error {
  case tooLarge
  case languageUnavailable
  case onDeviceUnavailable
  case permissionDenied
  case noSpeech
  case failed

  var channelCode: String {
    switch self {
    case .tooLarge: return "audio_too_large"
    case .languageUnavailable: return "audio_language_unavailable"
    case .onDeviceUnavailable: return "audio_on_device_unavailable"
    case .permissionDenied: return "speech_permission_denied"
    case .noSpeech: return "audio_no_speech"
    case .failed: return "audio_recognition_failed"
    }
  }
}

final class MacAudioTextRecognition {
  static let maximumInputBytes = 16 * 1024 * 1024
  static let supportedFileExtensions: Set<String> = ["aif", "aiff", "caf", "m4a", "mp3", "wav"]

  private final class Request {
    let id: String
    let result: FlutterResult
    let directory: URL
    let includeTiming: Bool
    var task: SFSpeechRecognitionTask?
    var stagingComplete = false
    var cancelled = false

    init(
      id: String,
      result: @escaping FlutterResult,
      directory: URL,
      includeTiming: Bool
    ) {
      self.id = id
      self.result = result
      self.directory = directory
      self.includeTiming = includeTiming
    }
  }

  private let enabled: () -> Bool
  private let durationLimit: () -> TimeInterval?
  private let temporaryRoot: URL
  private var pending: Request?

  private static let abandonedStagingReady: Bool = {
    do {
      try TemporaryMediaWorkspaceCleaner.removeAbandonedDirectories(
        in: FileManager.default.temporaryDirectory, prefix: "kotoha-speech-"
      )
      return true
    } catch {
      return false
    }
  }()

  var isEnabled: Bool { enabled() && Self.abandonedStagingReady }

  init(
    enabled: @escaping () -> Bool = { MacAudioTextRecognition.configuredEnabled() },
    durationLimit: @escaping () -> TimeInterval? = { MacAudioTextRecognition.configuredDurationLimit() },
    temporaryRoot: URL = FileManager.default.temporaryDirectory
  ) {
    _ = Self.abandonedStagingReady
    self.enabled = enabled
    self.durationLimit = durationLimit
    self.temporaryRoot = temporaryRoot
  }

  func recognize(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
      let typed = arguments["bytes"] as? FlutterStandardTypedData,
      let maxBytes = Self.integer(arguments["maxBytes"]),
      (1...Self.maximumInputBytes).contains(maxBytes),
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64,
      let requestId = arguments["requestId"] as? String,
      let includeTiming = arguments["includeTiming"] as? Bool,
      Self.validRequestId(requestId),
      let sourceExtension = arguments["sourceExtension"] as? String,
      Self.supportedFileExtensions.contains(sourceExtension.lowercased()) else {
      result(Self.failure(.failed))
      return
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result(Self.failure(.languageUnavailable))
      return
    }
    guard isEnabled else {
      result(FlutterError(code: "audio_feature_disabled", message: nil, details: nil))
      return
    }
    guard pending == nil else {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    guard let maxDuration = durationLimit(), maxDuration.isFinite, maxDuration > 0 else {
      result(Self.failure(.failed))
      return
    }
    let bytes = typed.data
    guard !bytes.isEmpty else {
      result(Self.failure(.failed))
      return
    }
    guard bytes.count <= maxBytes else {
      result(Self.failure(.tooLarge))
      return
    }

    let directory = temporaryRoot.appendingPathComponent(
      "kotoha-speech-\(UUID().uuidString)", isDirectory: true
    )
    let request = Request(
      id: requestId,
      result: result,
      directory: directory,
      includeTiming: includeTiming
    )
    pending = request
    let audioURL = directory.appendingPathComponent(
      "selected.\(sourceExtension.lowercased())", isDirectory: false
    )
    DispatchQueue.global(qos: .userInitiated).async {
      let staged: Result<Void, MacAudioTextRecognitionFailure>
      do {
        try FileManager.default.createDirectory(
          at: directory,
          withIntermediateDirectories: false,
          attributes: [.posixPermissions: 0o700]
        )
        try bytes.write(to: audioURL, options: .atomic)
        let duration = try Self.duration(of: audioURL)
        guard duration <= maxDuration else {
          throw MacAudioTextRecognitionFailure.tooLarge
        }
        staged = .success(())
      } catch let failure as MacAudioTextRecognitionFailure {
        staged = .failure(failure)
      } catch {
        staged = .failure(.failed)
      }
      DispatchQueue.main.async {
        guard self.pending === request else {
          self.removeTemporaryDirectory(request)
          return
        }
        request.stagingComplete = true
        if request.cancelled {
          self.finish(request, value: nil)
          return
        }
        switch staged {
        case .failure(let failure):
          self.finish(request, value: Self.failure(failure))
        case .success:
          self.startSpeechRecognition(
            audioURL: audioURL,
            sourceLanguage: sourceLanguage,
            request: request
          )
        }
      }
    }
  }

  func cancel(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let requestId = (arguments as? [String: Any])?["requestId"] as? String,
      Self.validRequestId(requestId) else {
      result(Self.failure(.failed))
      return
    }
    guard let request = pending, request.id == requestId else {
      result(nil)
      return
    }
    if !request.stagingComplete && request.task == nil {
      request.cancelled = true
    } else {
      finish(request, value: nil)
    }
    result(nil)
  }

  func detach() {
    guard let request = pending else { return }
    request.cancelled = true
    finish(request, value: Self.failure(.failed))
  }

  static func makeOnDeviceSpeechRequest(
    url: URL,
    supported: Bool,
    includeTiming: Bool
  ) -> SFSpeechURLRecognitionRequest? {
    guard supported else { return nil }
    let request = SFSpeechURLRecognitionRequest(url: url)
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    if #available(iOS 16.0, macOS 13.0, *) {
      request.addsPunctuation = includeTiming
    }
    return request
  }

  static func duration(of url: URL) throws -> TimeInterval {
    let file = try AVAudioFile(forReading: url)
    let duration = Double(file.length) / file.processingFormat.sampleRate
    guard duration.isFinite, duration > 0 else {
      throw MacAudioTextRecognitionFailure.noSpeech
    }
    return duration
  }

  private func startSpeechRecognition(
    audioURL: URL,
    sourceLanguage: String,
    request: Request
  ) {
    let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier)
    guard let language = AppleRecognitionLanguage.match(
      sourceLanguage, supportedLanguages: supported
    ), let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
      finish(request, value: Self.failure(.languageUnavailable))
      return
    }
    guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      finish(request, value: Self.failure(.onDeviceUnavailable))
      return
    }
    SFSpeechRecognizer.requestAuthorization { [weak self, weak request] status in
      DispatchQueue.main.async {
        guard let self = self, let request = request, self.pending === request else { return }
        guard status == .authorized else {
          self.finish(request, value: Self.failure(.permissionDenied))
          return
        }
        guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition,
          let speechRequest = Self.makeOnDeviceSpeechRequest(
            url: audioURL,
            supported: recognizer.supportsOnDeviceRecognition,
            includeTiming: request.includeTiming
          ) else {
          self.finish(request, value: Self.failure(.onDeviceUnavailable))
          return
        }
        let task = recognizer.recognitionTask(with: speechRequest) { [weak self, weak request] result, error in
          DispatchQueue.main.async {
            guard let self = self, let request = request, self.pending === request else { return }
            if error != nil {
              self.finish(request, value: Self.failure(.failed))
              return
            }
            guard let result = result, result.isFinal else { return }
            request.task = nil
            let transcription = result.bestTranscription
            let formattedText = transcription.formattedString
            if formattedText
              .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              self.finish(request, value: Self.failure(.noSpeech))
            } else if request.includeTiming {
              let segments = transcription.segments.map { segment in
                [
                  "startSeconds": segment.timestamp,
                  "durationSeconds": segment.duration,
                  "textRangeStart": segment.substringRange.location,
                  "textRangeLength": segment.substringRange.length,
                ] as [String: Any]
              }
              self.finish(
                request,
                value: ["text": formattedText, "segments": segments]
              )
            } else {
              self.finish(
                request,
                value: formattedText.trimmingCharacters(in: .whitespacesAndNewlines)
              )
            }
          }
        }
        request.task = task
      }
    }
  }

  private func finish(_ request: Request, value: Any?) {
    guard pending === request else { return }
    pending = nil
    request.task?.cancel()
    request.task = nil
    if request.stagingComplete { removeTemporaryDirectory(request) }
    request.result(value)
  }

  private func removeTemporaryDirectory(_ request: Request) {
    try? FileManager.default.removeItem(at: request.directory)
  }

  static func configuredEnabled() -> Bool {
    guard let number = Bundle(for: MacTextImportPlugin.self)
      .object(forInfoDictionaryKey: "KotohaAudioTextEnabled") as? NSNumber,
      CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
    return number.boolValue
  }

  static func configuredDurationLimit() -> TimeInterval? {
    guard let number = Bundle(for: MacTextImportPlugin.self)
      .object(forInfoDictionaryKey: "KotohaAudioTextMaxSeconds") as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)),
      let seconds = number as? Int, seconds > 0 else { return nil }
    return TimeInterval(seconds)
  }

  private static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
    return number as? Int
  }

  private static func validRequestId(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 64 && value.allSatisfy {
      $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
    }
  }

  private static func failure(_ error: MacAudioTextRecognitionFailure) -> FlutterError {
    FlutterError(code: error.channelCode, message: nil, details: nil)
  }
}
