import CoreFoundation
import CoreGraphics
import FlutterMacOS
import Foundation
import ImageIO
import Vision

private enum ImageTextRecognitionFailure: Error {
  case tooLarge
  case languageUnavailable
  case noTextRecognized
  case failed

  var channelCode: String {
    switch self {
    case .tooLarge: return "too_large"
    case .languageUnavailable: return "image_language_unavailable"
    case .noTextRecognized: return "no_text_recognized"
    case .failed: return "image_recognition_failed"
    }
  }
}

struct MacImageTextReader {
  static let maximumInputBytes = 8 * 1024 * 1024

  let maximumPixels: Int
  let recognitionLevel: AppleVisionRecognitionLevel

  func recognize(
    _ bytes: Data,
    maxBytes: Int,
    sourceLanguage: String
  ) throws -> String {
    guard (1...Self.maximumInputBytes).contains(maxBytes) else {
      throw ImageTextRecognitionFailure.failed
    }
    guard bytes.count <= maxBytes else { throw ImageTextRecognitionFailure.tooLarge }
    guard maximumPixels > 0, sourceLanguage.utf8.count <= 64 else {
      throw ImageTextRecognitionFailure.failed
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ImageTextRecognitionFailure.languageUnavailable
    }
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0 else {
      throw ImageTextRecognitionFailure.failed
    }
    let orientation: CGImagePropertyOrientation
    if let rawOrientation = properties[kCGImagePropertyOrientation] {
      guard let number = rawOrientation as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID(),
        !["f", "d"].contains(String(cString: number.objCType)),
        let rawValue = UInt32(exactly: number.int64Value),
        let value = CGImagePropertyOrientation(rawValue: rawValue) else {
        throw ImageTextRecognitionFailure.failed
      }
      orientation = value
    } else {
      orientation = .up
    }
    guard width <= maximumPixels / height else {
      throw ImageTextRecognitionFailure.tooLarge
    }
    let observations: [VNRecognizedTextObservation]
    do {
      observations = try AppleVisionTextRecognition.recognize(
        with: VNImageRequestHandler(data: bytes, orientation: orientation, options: [:]),
        sourceLanguage: sourceLanguage,
        level: recognitionLevel
      )
    } catch AppleVisionTextRecognitionFailure.languageUnavailable {
      throw ImageTextRecognitionFailure.languageUnavailable
    } catch {
      throw ImageTextRecognitionFailure.failed
    }
    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
      .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !lines.isEmpty else { throw ImageTextRecognitionFailure.noTextRecognized }
    return lines.joined(separator: "\n")
  }
}

final class MacTextImportPlugin: NSObject, FlutterPlugin {
  private let audioRecognition: MacAudioTextRecognition

  init(audioRecognition: MacAudioTextRecognition = MacAudioTextRecognition()) {
    self.audioRecognition = audioRecognition
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "org.kotoha/text_import", binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(MacTextImportPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "audioTextEnabled":
      result(audioRecognition.isEnabled)
    case "recognizeAudioBytes":
      audioRecognition.recognize(call.arguments, result: result)
    case "cancelAudioText":
      audioRecognition.cancel(call.arguments, result: result)
    case "recognizeImageBytes":
      recognizeImageBytes(call, result: result)
    case "recognizePdfPageText":
      recognizePdfPageText(call, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    audioRecognition.detach()
  }

  private func recognizeImageBytes(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
      let typed = arguments["bytes"] as? FlutterStandardTypedData,
      let maxBytes = Self.integer(arguments["maxBytes"]),
      (1...MacImageTextReader.maximumInputBytes).contains(maxBytes),
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64 else {
      result(Self.failure(ImageTextRecognitionFailure.failed))
      return
    }
    guard let maximumPixels = Self.integer(
      Bundle.main.object(forInfoDictionaryKey: "KotohaImageTextMaxPixels")
    ), maximumPixels > 0,
      let configuredLevel = Bundle.main.object(
        forInfoDictionaryKey: "KotohaImageTextRecognitionLevel"
      ) as? String,
      let recognitionLevel = AppleVisionRecognitionLevel(rawValue: configuredLevel) else {
      result(Self.failure(ImageTextRecognitionFailure.failed))
      return
    }
    let reader = MacImageTextReader(
      maximumPixels: maximumPixels, recognitionLevel: recognitionLevel
    )
    let bytes = typed.data
    DispatchQueue.global(qos: .userInitiated).async {
      let value: Any
      do {
        value = try reader.recognize(
          bytes, maxBytes: maxBytes, sourceLanguage: sourceLanguage
        )
      } catch let error as ImageTextRecognitionFailure {
        value = Self.failure(error)
      } catch {
        value = Self.failure(.failed)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func recognizePdfPageText(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard let arguments = call.arguments as? [String: Any],
      let typed = arguments["bytes"] as? FlutterStandardTypedData,
      let maxBytes = Self.integer(arguments["maxBytes"]),
      (1...MacImageTextReader.maximumInputBytes).contains(maxBytes),
      let pageIndex = Self.integer(arguments["pageIndex"]), pageIndex >= 0,
      let sourceLanguage = arguments["sourceLanguage"] as? String,
      sourceLanguage.utf8.count <= 64 else {
      result(Self.failure(.failed))
      return
    }
    guard let maximumPixels = Self.integer(
      Bundle.main.object(forInfoDictionaryKey: "KotohaImageTextMaxPixels")
    ), maximumPixels > 0,
      let configuredLevel = Bundle.main.object(
        forInfoDictionaryKey: "KotohaImageTextRecognitionLevel"
      ) as? String,
      let recognitionLevel = AppleVisionRecognitionLevel(rawValue: configuredLevel) else {
      result(Self.failure(.failed))
      return
    }
    let bytes = typed.data
    DispatchQueue.global(qos: .userInitiated).async {
      let value: Any
      do {
        let page = try AppleVisionPdfPageRecognition.recognize(
          bytes,
          pageIndex: pageIndex,
          maxBytes: maxBytes,
          maximumPixels: maximumPixels,
          sourceLanguage: sourceLanguage,
          level: recognitionLevel
        )
        value = [
          "pageIndex": page.pageIndex,
          "regions": page.regions.map { region in
            [
              "left": Double(region.bounds.minX), "bottom": Double(region.bounds.minY),
              "right": Double(region.bounds.maxX), "top": Double(region.bounds.maxY),
              "text": region.text,
            ]
          },
        ]
      } catch AppleVisionPdfPageFailure.tooLarge {
        value = Self.failure(.tooLarge)
      } catch AppleVisionPdfPageFailure.languageUnavailable {
        value = Self.failure(.languageUnavailable)
      } catch AppleVisionPdfPageFailure.noTextRecognized {
        value = Self.failure(.noTextRecognized)
      } catch {
        value = Self.failure(.failed)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber,
      CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
    return number as? Int
  }

  private static func failure(_ error: ImageTextRecognitionFailure) -> FlutterError {
    FlutterError(code: error.channelCode, message: nil, details: nil)
  }
}
