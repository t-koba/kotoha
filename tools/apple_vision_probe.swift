import CoreGraphics
import CoreText
import Foundation
import Vision

// Self-authored, non-gating fixtures. Revisions are diagnostics, not fallbacks.
private struct Fixture {
  let language: String
  let lines: [String]
}

private let fixtures = [
  Fixture(language: "en-US", lines: ["Kotoha OCR 123", "Layout sample 456"]),
  Fixture(language: "ja-JP", lines: ["こんにちは 123", "日本語テスト 456"]),
  Fixture(language: "ar-SA", lines: ["مرحبا 123", "لغة عربية 456"]),
]

private func syntheticTextImage(lines: [String]) -> (CGImage, Data)? {
  let width = 1200
  let height = 400
  let colorSpace = CGColorSpaceCreateDeviceRGB()
  var pixels = Data(count: width * height * 4)
  let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
    guard let address = buffer.baseAddress,
      let context = CGContext(
        data: address,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return nil }

    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let baseFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 76, nil)
    for (index, text) in lines.enumerated() {
      let cfText = text as CFString
      let font = CTFontCreateForString(
        baseFont,
        cfText,
        CFRange(location: 0, length: CFStringGetLength(cfText))
      )
      let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
      ]
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes)
      )
      context.textPosition = CGPoint(x: 48, y: index == 0 ? 252 : 88)
      CTLineDraw(line, context)
    }
    return context.makeImage()
  }
  guard let image else { return nil }
  return (image, pixels)
}

private func report(_ status: String, _ details: [String: Any] = [:]) -> [String: Any] {
  var result = details
  result["status"] = status
  result["os_version"] = ProcessInfo.processInfo.operatingSystemVersionString
  return result
}

private func normalizedText(_ text: String) -> String {
  text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
}

@available(iOS 15.0, macOS 12.0, *)
private func recognitionResult(
  fixture: Fixture,
  levelName: String,
  revision: Int,
  image: CGImage,
  pixels: Data
) -> [String: Any] {
  let request = VNRecognizeTextRequest()
  request.recognitionLevel = levelName == "accurate" ? .accurate : .fast
  request.revision = revision
  request.usesLanguageCorrection = false

  let languages: [String]
  do { languages = try request.supportedRecognitionLanguages().sorted() }
  catch {
    let error = error as NSError
    return [
      "fixture_language": fixture.language,
      "level": levelName,
      "revision": revision,
      "status": "language-query-failed",
      "error_domain": error.domain,
      "error_code": error.code,
      "error_description": error.localizedDescription,
    ]
  }
  guard let language = languages.first(where: {
    $0.caseInsensitiveCompare(fixture.language) == .orderedSame
  }) else {
    return [
      "fixture_language": fixture.language,
      "level": levelName,
      "revision": revision,
      "status": "language-unavailable",
      "supported_languages": languages,
    ]
  }

  request.recognitionLanguages = [language]
  do {
    try withExtendedLifetime(pixels) {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    }
  } catch {
    let error = error as NSError
    return [
      "fixture_language": fixture.language,
      "level": levelName,
      "revision": revision,
      "status": "recognition-failed",
      "language": language,
      "supported_languages": languages,
      "error_domain": error.domain,
      "error_code": error.code,
      "error_description": error.localizedDescription,
    ]
  }

  let observations = request.results ?? []
  let recognized = observations.map { $0.topCandidates(1).first?.string ?? "" }
  let normalizedRecognized = recognized.map(normalizedText)
  let normalizedExpected = fixture.lines.map(normalizedText)
  let exactMatch = normalizedRecognized == normalizedExpected
  let boxes: [[String: Any]] = observations.enumerated().map { index, observation in
    let box = observation.boundingBox
    return [
      "index": index,
      "text": recognized[index],
      "normalized_bounding_box": [
        Double(box.minX), Double(box.minY), Double(box.width), Double(box.height),
      ],
    ]
  }
  let normalizedBoundsValid = !observations.isEmpty &&
    observations.allSatisfy { observation in
      let box = observation.boundingBox
      return box.minX >= 0 && box.minY >= 0 &&
        box.maxX <= 1 && box.maxY <= 1
    }

  return [
    "fixture_language": fixture.language,
    "level": levelName,
    "revision": revision,
    "status": exactMatch ? "matched" : (recognized.isEmpty ? "no-text" : "mismatch"),
    "language": language,
    "supported_languages": languages,
    "expected_text": fixture.lines.joined(separator: " "),
    "expected_lines": fixture.lines,
    "recognized_text": recognized,
    "exact_match": exactMatch,
    "reading_order_matches_synthetic": exactMatch,
    "bounding_box_origin": "normalized-lower-left",
    "normalized_bounding_boxes_valid": normalizedBoundsValid,
    "observations": boxes,
  ]
}

@available(iOS 15.0, macOS 12.0, *)
private func probe() -> [String: Any] {
  let supportedRevisions = VNRecognizeTextRequest.supportedRevisions.sorted()
  let currentRevision = VNRecognizeTextRequest.currentRevision
  let defaultRevision = VNRecognizeTextRequest.defaultRevision
  let results = fixtures.flatMap { fixture -> [[String: Any]] in
    guard let (image, pixels) = syntheticTextImage(lines: fixture.lines) else {
      return [["fixture_language": fixture.language, "status": "synthetic-image-failed"]]
    }
    return supportedRevisions.flatMap { revision in
      ["accurate", "fast"].map {
        recognitionResult(
          fixture: fixture,
          levelName: $0,
          revision: revision,
          image: image,
          pixels: pixels
        )
      }
    }
  }
  return report("probe-completed", [
    "current_revision": currentRevision,
    "default_revision": defaultRevision,
    "fixture_languages": fixtures.map(\.language),
    "supported_revisions": supportedRevisions,
    "tested_revisions": supportedRevisions,
    "recognition_results": results,
  ])
}

enum AppleVisionProbe {
  @available(iOS 15.0, macOS 12.0, *)
  static func run() -> [String: Any] { probe() }
}
