import CoreGraphics
import CoreText
import Foundation
import Vision

// Synthetic, non-gating diagnostic only; revisions are not a product fallback.
private let expectedText = "Kotoha OCR 123"

private func syntheticTextImage() -> (CGImage, Data)? {
  let width = 1200
  let height = 320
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
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: expectedText, attributes: attributes)
    )
    context.textPosition = CGPoint(x: 48, y: 128)
    CTLineDraw(line, context)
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
      "error_domain": error.domain,
      "error_code": error.code,
      "error_description": error.localizedDescription,
    ]
  }

  let recognized = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
  let normalized = recognized.joined(separator: " ").split(whereSeparator: { $0.isWhitespace })
    .joined(separator: " ").lowercased()
  let exactMatch = normalized.contains(expectedText.lowercased())
  return [
    "level": levelName,
    "revision": revision,
    "status": exactMatch ? "matched" : (recognized.isEmpty ? "no-text" : "mismatch"),
    "language": english,
    "supported_languages": languages,
    "expected_text": expectedText,
    "recognized_text": recognized,
    "exact_match": exactMatch,
  ]
}

private func probe() -> [String: Any] {
  guard let (image, pixels) = syntheticTextImage() else {
    return report("synthetic-image-failed")
  }
  let supportedRevisions = VNRecognizeTextRequest.supportedRevisions.sorted()
  let currentRevision = VNRecognizeTextRequest.currentRevision
  let defaultRevision = VNRecognizeTextRequest.defaultRevision
  var testedRevisions = [defaultRevision]
  if let previousRevision = supportedRevisions.filter({ $0 < defaultRevision }).last {
    testedRevisions.append(previousRevision)
  }
  let results = testedRevisions.flatMap { revision in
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
    "tested_revisions": testedRevisions,
    "recognition_results": results,
  ])
}

let result = probe()
let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
print(data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"status\":\"report-encoding-failed\"}")
