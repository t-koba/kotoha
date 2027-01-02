import CoreGraphics
import Foundation
import Vision

enum AppleVisionRecognitionLevel: String {
  case accurate
  case fast
}

enum AppleVisionTextRecognitionFailure: Error {
  case languageUnavailable
  case failed
}

enum AppleVisionTextRecognition {
  static func recognize(
    with handler: VNImageRequestHandler,
    sourceLanguage: String,
    level: AppleVisionRecognitionLevel
  ) throws -> [VNRecognizedTextObservation] {
    let request = VNRecognizeTextRequest()
    switch level {
    case .accurate: request.recognitionLevel = .accurate
    case .fast: request.recognitionLevel = .fast
    }
    request.revision = VNRecognizeTextRequest.currentRevision
    request.usesLanguageCorrection = false
    let supportedLanguages: [String]
    do {
      supportedLanguages = try request.supportedRecognitionLanguages().sorted()
    } catch {
      throw AppleVisionTextRecognitionFailure.failed
    }
    guard let language = AppleRecognitionLanguage.match(
      sourceLanguage, supportedLanguages: supportedLanguages
    ) else {
      throw AppleVisionTextRecognitionFailure.languageUnavailable
    }
    request.recognitionLanguages = [language]
    do {
      try handler.perform([request])
    } catch {
      throw AppleVisionTextRecognitionFailure.failed
    }
    return request.results ?? []
  }
}

enum AppleVisionPdfPageFailure: Error {
  case tooLarge
  case languageUnavailable
  case noTextRecognized
  case failed
}

struct AppleVisionPdfTextRegion {
  let bounds: CGRect
  let text: String
}

struct AppleVisionPdfPageText {
  let pageIndex: Int
  let regions: [AppleVisionPdfTextRegion]
}

enum AppleVisionPdfPageRecognition {
  static let maximumInputBytes = 16 * 1024 * 1024

  static func recognize(
    _ bytes: Data,
    pageIndex: Int,
    maxBytes: Int,
    maximumPixels: Int,
    sourceLanguage: String,
    level: AppleVisionRecognitionLevel
  ) throws -> AppleVisionPdfPageText {
    guard (1...maximumInputBytes).contains(maxBytes), bytes.count <= maxBytes else {
      throw AppleVisionPdfPageFailure.tooLarge
    }
    guard maximumPixels > 0, pageIndex >= 0, sourceLanguage.utf8.count <= 64 else {
      throw AppleVisionPdfPageFailure.failed
    }
    guard !sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AppleVisionPdfPageFailure.languageUnavailable
    }
    guard let provider = CGDataProvider(data: bytes as CFData),
      let document = CGPDFDocument(provider),
      pageIndex < document.numberOfPages,
      let page = document.page(at: pageIndex + 1) else {
      throw AppleVisionPdfPageFailure.failed
    }
    let cropBox = page.getBoxRect(.cropBox)
    let cropValues = [cropBox.minX, cropBox.minY, cropBox.width, cropBox.height]
    guard cropValues.allSatisfy(\.isFinite), cropBox.width > 0, cropBox.height > 0 else {
      throw AppleVisionPdfPageFailure.failed
    }
    let rotation = ((page.rotationAngle % 360) + 360) % 360
    guard rotation % 90 == 0 else { throw AppleVisionPdfPageFailure.failed }
    let swapsAxes = rotation == 90 || rotation == 270
    let renderedWidth = swapsAxes ? cropBox.height : cropBox.width
    let renderedHeight = swapsAxes ? cropBox.width : cropBox.height
    let area = Double(renderedWidth) * Double(renderedHeight)
    guard area.isFinite, area > 0 else { throw AppleVisionPdfPageFailure.tooLarge }
    let scale = min(2.0, sqrt(Double(maximumPixels) / area))
    let widthValue = floor(Double(renderedWidth) * scale)
    let heightValue = floor(Double(renderedHeight) * scale)
    guard widthValue.isFinite, heightValue.isFinite,
      widthValue >= 1, heightValue >= 1,
      widthValue <= Double(maximumPixels), heightValue <= Double(maximumPixels) else {
      throw AppleVisionPdfPageFailure.tooLarge
    }
    let width = Int(widthValue)
    let height = Int(heightValue)
    guard width <= maximumPixels / height else { throw AppleVisionPdfPageFailure.tooLarge }
    let renderRect = CGRect(x: 0, y: 0, width: width, height: height)
    let transform = page.getDrawingTransform(
      .cropBox, rect: renderRect, rotate: 0, preserveAspectRatio: true
    )
    let inverse = transform.inverted()
    let transformValues = [transform.a, transform.b, transform.c, transform.d,
                           transform.tx, transform.ty, inverse.a, inverse.b,
                           inverse.c, inverse.d, inverse.tx, inverse.ty]
    guard transformValues.allSatisfy(\.isFinite) else {
      throw AppleVisionPdfPageFailure.failed
    }
    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { throw AppleVisionPdfPageFailure.failed }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(renderRect)
    context.concatenate(transform)
    context.drawPDFPage(page)
    guard let image = context.makeImage() else { throw AppleVisionPdfPageFailure.failed }

    let observations: [VNRecognizedTextObservation]
    do {
      observations = try AppleVisionTextRecognition.recognize(
        with: VNImageRequestHandler(cgImage: image, options: [:]),
        sourceLanguage: sourceLanguage,
        level: level
      )
    } catch AppleVisionTextRecognitionFailure.languageUnavailable {
      throw AppleVisionPdfPageFailure.languageUnavailable
    } catch {
      throw AppleVisionPdfPageFailure.failed
    }

    var regions: [AppleVisionPdfTextRegion] = []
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
      regions.append(AppleVisionPdfTextRegion(bounds: pageBounds, text: text))
    }
    guard !regions.isEmpty else { throw AppleVisionPdfPageFailure.noTextRecognized }
    return AppleVisionPdfPageText(pageIndex: pageIndex, regions: regions)
  }
}
