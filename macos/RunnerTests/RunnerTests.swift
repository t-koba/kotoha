import CoreGraphics
import CoreText
import Foundation
import ImageIO
import XCTest

@testable import Kotoha

final class RunnerTests: XCTestCase {
  func testMacVisionProfileIsExplicitAndBounded() {
    let bundle = Bundle(for: AppDelegate.self)
    XCTAssertEqual(
      bundle.object(forInfoDictionaryKey: "KotohaImageTextRecognitionLevel") as? String,
      "fast"
    )
    XCTAssertEqual(
      (bundle.object(forInfoDictionaryKey: "KotohaImageTextMaxPixels") as? NSNumber)?.intValue,
      16_000_000
    )
  }

  func testFastVisionRecognizesBoundedSyntheticEnglishImage() throws {
    let bytes = try syntheticImage(lines: ["Kotoha OCR 123", "Layout sample 456"])
    let reader = MacImageTextReader(maximumPixels: 16_000_000, recognitionLevel: .fast)
    XCTAssertEqual(
      try reader.recognize(bytes, maxBytes: bytes.count, sourceLanguage: "en-US"),
      "Kotoha OCR 123\nLayout sample 456"
    )
    XCTAssertThrowsError(
      try reader.recognize(bytes, maxBytes: bytes.count, sourceLanguage: "zz")
    )
    XCTAssertThrowsError(
      try MacImageTextReader(maximumPixels: 100, recognitionLevel: .fast)
        .recognize(bytes, maxBytes: bytes.count, sourceLanguage: "en-US")
    )
  }

  private func syntheticImage(lines: [String]) throws -> Data {
    let width = 1200
    let height = 400
    var pixels = Data(count: width * height * 4)
    guard let image = pixels.withUnsafeMutableBytes({ buffer -> CGImage? in
      guard let address = buffer.baseAddress,
        let context = CGContext(
          data: address,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: width * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
      context.setFillColor(CGColor(gray: 1, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
      let baseFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 76, nil)
      for (index, text) in lines.enumerated() {
        let value = text as CFString
        let font = CTFontCreateForString(
          baseFont, value, CFRange(location: 0, length: CFStringGetLength(value))
        )
        let attributes: [NSAttributedString.Key: Any] = [
          NSAttributedString.Key(kCTFontAttributeName as String): font,
          NSAttributedString.Key(kCTForegroundColorAttributeName as String):
            CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(
          NSAttributedString(string: text, attributes: attributes)
        )
        context.textPosition = CGPoint(x: 48, y: index == 0 ? 252 : 88)
        CTLineDraw(line, context)
      }
      return context.makeImage()
    }) else {
      throw CocoaError(.fileWriteUnknown)
    }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      output, "public.png" as CFString, 1, nil
    ) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
      throw CocoaError(.fileWriteUnknown)
    }
    return output as Data
  }
}
