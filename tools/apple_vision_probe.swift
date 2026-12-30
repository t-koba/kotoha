import CoreGraphics
import CoreText
import Foundation
import Vision

// Synthetic, non-gating diagnostic only; revisions are not a product fallback.
private let expectedLines = ["Kotoha OCR 123", "Layout sample 456"]
private let expectedText = expectedLines[0]

private func syntheticTextImage() -> (CGImage, Data)? {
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
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 76, nil)
    let attributes: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    ]
    for (index, text) in expectedLines.enumerated() {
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
      "level": levelName,
      "revision": revision,
      "status": "language-query-failed",
      "error_domain": error.domain,
      "error_code": error.code,
      "error_description": error.localizedDescription,
    ]
  }
  let english = languages.first(where: { $0.lowercased() == "en-us" })
    ?? languages.first(where: { $0.lowercased().hasPrefix("en-") })
    ?? languages.first(where: { $0.lowercased() == "en" })
  guard let english else {
    return [
      "level": levelName,
      "revision": revision,
      "status": "english-unavailable",
      "supported_languages": languages,
    ]
  }

  request.recognitionLanguages = [english]
  do {
    try withExtendedLifetime(pixels) {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    }
  } catch {
    let error = error as NSError
    return [
      "level": levelName,
      "revision": revision,
      "status": "recognition-failed",
      "language": english,
      "supported_languages": languages,
      "error_domain": error.domain,
      "error_code": error.code,
      "error_description": error.localizedDescription,
    ]
  }

  let observations = request.results ?? []
  let recognized = observations.map { $0.topCandidates(1).first?.string ?? "" }
  let normalizedRecognized = recognized.map(normalizedText)
  let normalizedExpected = expectedLines.map(normalizedText)
  let joinedText = normalizedRecognized.joined(separator: " ")
  let exactMatch = joinedText.contains(normalizedText(expectedText))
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
    "level": levelName,
    "revision": revision,
    "status": exactMatch ? "matched" : (recognized.isEmpty ? "no-text" : "mismatch"),
    "language": english,
    "supported_languages": languages,
    "expected_text": expectedText,
    "expected_lines": expectedLines,
    "recognized_text": recognized,
    "exact_match": exactMatch,
    "reading_order_matches_synthetic": normalizedRecognized == normalizedExpected,
    "bounding_box_origin": "normalized-lower-left",
    "normalized_bounding_boxes_valid": normalizedBoundsValid,
    "observations": boxes,
  ]
}

@available(iOS 15.0, macOS 12.0, *)
private func probe() -> [String: Any] {
  guard let (image, pixels) = syntheticTextImage() else {
    return report("synthetic-image-failed")
  }
  let supportedRevisions = VNRecognizeTextRequest.supportedRevisions.sorted()
  let currentRevision = VNRecognizeTextRequest.currentRevision
  let defaultRevision = VNRecognizeTextRequest.defaultRevision
  let results = supportedRevisions.flatMap { revision in
    ["accurate", "fast"].map {
      recognitionResult(
        levelName: $0,
        revision: revision,
        image: image,
        pixels: pixels
      )
    }
  }
  return report("probe-completed", [
    "current_revision": currentRevision,
    "default_revision": defaultRevision,
    "supported_revisions": supportedRevisions,
    "tested_revisions": supportedRevisions,
    "recognition_results": results,
  ])
}

enum AppleVisionProbe {
  @available(iOS 15.0, macOS 12.0, *)
  static func run() -> [String: Any] { probe() }
}

#if APPLE_VISION_PROBE_EXECUTABLE
if #available(macOS 12.0, *) {
  let result = AppleVisionProbe.run()
  let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
  print(data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"status\":\"report-encoding-failed\"}")
} else {
  print("{\"status\":\"api-unavailable\"}")
}
#endif
