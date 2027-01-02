import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import FlutterMacOS
import Speech
import ImageIO
import PDFKit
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


  @MainActor
  func testMacPdfPageRecognitionPreservesRotatedBoundsAndFailsClosed() throws {
    let bytes = try syntheticScannedPDF(
      lines: ["Kotoha PDF 123", "Page OCR 456"], rotation: 90
    )
    guard let provider = CGDataProvider(data: bytes as CFData),
      let document = CGPDFDocument(provider), let pdfPage = document.page(at: 1) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    XCTAssertEqual(pdfPage.rotationAngle, 90)
    let cropBox = pdfPage.getBoxRect(.cropBox)
    let plugin = MacTextImportPlugin(
      audioRecognition: MacAudioTextRecognition(enabled: { false }, durationLimit: { nil })
    )

    func recognize(
      _ input: Data,
      sourceLanguage: String,
      pageIndex: Int = 0,
      maxBytes: Int = MacImageTextReader.maximumInputBytes
    ) throws -> Any? {
      let completed = expectation(description: "Mac PDF page recognition")
      var response: Any?
      plugin.handle(
        FlutterMethodCall(
          methodName: "recognizePdfPageText",
          arguments: [
            "bytes": FlutterStandardTypedData(bytes: input),
            "pageIndex": pageIndex,
            "sourceLanguage": sourceLanguage,
            "maxBytes": maxBytes,
          ]
        )
      ) { value in
        response = value
        completed.fulfill()
      }
      wait(for: [completed], timeout: 30)
      return response
    }

    let reply = try recognize(bytes, sourceLanguage: "en-US")
    let failureCode = (reply as? FlutterError)?.code ?? "unexpected response"
    let result = try XCTUnwrap(
      reply as? [String: Any], "Expected PDF OCR regions; got FlutterError \(failureCode)"
    )
    XCTAssertEqual(result["pageIndex"] as? Int, 0)
    let regions = try XCTUnwrap(result["regions"] as? [[String: Any]])
    XCTAssertEqual(regions.count, 2)
    XCTAssertEqual(regions[0]["text"] as? String, "Kotoha PDF 123")
    for region in regions {
      let left = try XCTUnwrap(region["left"] as? Double)
      let bottom = try XCTUnwrap(region["bottom"] as? Double)
      let right = try XCTUnwrap(region["right"] as? Double)
      let top = try XCTUnwrap(region["top"] as? Double)
      XCTAssertGreaterThan(right, left)
      XCTAssertGreaterThan(top, bottom)
      XCTAssertGreaterThan(top - bottom, right - left)
      XCTAssertGreaterThanOrEqual(left, cropBox.minX - 1)
      XCTAssertGreaterThanOrEqual(bottom, cropBox.minY - 1)
      XCTAssertLessThanOrEqual(right, cropBox.maxX + 1)
      XCTAssertLessThanOrEqual(top, cropBox.maxY + 1)
    }

    let unsupported = try XCTUnwrap(try recognize(bytes, sourceLanguage: "zz") as? FlutterError)
    XCTAssertEqual(unsupported.code, "image_language_unavailable")
    let oversized = try XCTUnwrap(
      try recognize(bytes, sourceLanguage: "en-US", maxBytes: bytes.count - 1) as? FlutterError
    )
    XCTAssertEqual(oversized.code, "too_large")
    let missingPage = try XCTUnwrap(
      try recognize(bytes, sourceLanguage: "en-US", pageIndex: 1) as? FlutterError
    )
    XCTAssertEqual(missingPage.code, "image_recognition_failed")
    let blankBytes = try syntheticScannedPDF(lines: [], rotation: 0)
    let blank = try XCTUnwrap(
      try recognize(blankBytes, sourceLanguage: "en-US") as? FlutterError
    )
    XCTAssertEqual(blank.code, "no_text_recognized")
  }

  func testMacSpeechConfigurationAndOnDeviceRequestAreExplicit() throws {
    let bundle = Bundle(for: AppDelegate.self)
    XCTAssertEqual(
      (bundle.object(forInfoDictionaryKey: "KotohaAudioTextEnabled") as? NSNumber)?.boolValue,
      true
    )
    XCTAssertEqual(
      (bundle.object(forInfoDictionaryKey: "KotohaAudioTextMaxSeconds") as? NSNumber)?.intValue,
      300
    )
    XCTAssertNotNil(
      bundle.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String
    )
    XCTAssertNil(bundle.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription"))

    let url = URL(fileURLWithPath: "/synthetic/audio.wav")
    XCTAssertNil(
      MacAudioTextRecognition.makeOnDeviceSpeechRequest(
        url: url, supported: false, includeTiming: true
      )
    )
    let plain = try XCTUnwrap(
      MacAudioTextRecognition.makeOnDeviceSpeechRequest(
        url: url, supported: true, includeTiming: false
      )
    )
    let timed = try XCTUnwrap(
      MacAudioTextRecognition.makeOnDeviceSpeechRequest(
        url: url, supported: true, includeTiming: true
      )
    )
    for request in [plain, timed] {
      XCTAssertTrue(request.requiresOnDeviceRecognition)
      XCTAssertFalse(request.shouldReportPartialResults)
    }
    if #available(iOS 16.0, macOS 13.0, *) {
      XCTAssertFalse(plain.addsPunctuation)
      XCTAssertTrue(timed.addsPunctuation)
    }
  }

  func testAppleRecognitionLanguageNeedsExactOrUniqueBaseMatch() {
    XCTAssertEqual(
      AppleRecognitionLanguage.match("en-us", supportedLanguages: ["fr-FR", "en_US"]),
      "en_US"
    )
    XCTAssertEqual(
      AppleRecognitionLanguage.match("en", supportedLanguages: ["en-US"]),
      "en-US"
    )
    XCTAssertNil(
      AppleRecognitionLanguage.match("en", supportedLanguages: ["en-US", "en-GB"])
    )
    XCTAssertNil(AppleRecognitionLanguage.match("  ", supportedLanguages: ["en-US"]))
  }

  func testMacAudioBoundsAndCancellationRemoveTemporaryFiles() throws {
    let sourceURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: sourceURL) }
    try writeSilenceAudio(to: sourceURL, seconds: 2)
    let bytes = try Data(contentsOf: sourceURL)
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }

    let bounded = MacAudioTextRecognition(
      enabled: { true }, durationLimit: { 1 }, temporaryRoot: root
    )
    let tooLarge = expectation(description: "over-duration audio rejected")
    var durationResponse: Any?
    bounded.recognize(
      audioArguments(bytes: bytes, maxBytes: 16 * 1024 * 1024, requestId: "duration")) {
        value in
        durationResponse = value
        tooLarge.fulfill()
      }
    wait(for: [tooLarge], timeout: 10)
    XCTAssertEqual((durationResponse as? FlutterError)?.code, "audio_too_large")
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])

    let cancelRoot = root.appendingPathComponent("cancel", isDirectory: true)
    try FileManager.default.createDirectory(at: cancelRoot, withIntermediateDirectories: false)
    let cancellable = MacAudioTextRecognition(
      enabled: { true }, durationLimit: { 60 }, temporaryRoot: cancelRoot
    )
    let cancelled = expectation(description: "cancelled audio staging completes without recognition")
    var cancellationResponse: Any?
    cancellable.recognize(
      audioArguments(bytes: bytes, maxBytes: 16 * 1024 * 1024, requestId: "cancel-audio")) {
        value in
        cancellationResponse = value
        cancelled.fulfill()
      }
    cancellable.cancel(["requestId": "cancel-audio"]) { _ in }
    wait(for: [cancelled], timeout: 10)
    XCTAssertNil(cancellationResponse)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cancelRoot.path), [])
  }

  @MainActor
  func testMacSelectedAudioRunsOnDeviceWhenHostSupportsIt() throws {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      print("KotohaMacAudioTranscriptionSkip reason=speech-authorization-not-granted")
      throw XCTSkip("Speech authorization is not granted on this Mac runner")
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
      recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      print("KotohaMacAudioTranscriptionSkip reason=on-device-speech-unavailable")
      throw XCTSkip("The Mac runner does not report en-US on-device Speech support")
    }
    guard AVSpeechSynthesisVoice(language: "en-US") != nil else {
      print("KotohaMacAudioTranscriptionSkip reason=speech-voice-unavailable")
      throw XCTSkip("The Mac runner has no en-US speech synthesis voice")
    }
    let sourceURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: sourceURL) }
    try writeSpeechSample(to: sourceURL, phrase: "Hello, this is a short speech test")

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let recognition = MacAudioTextRecognition(
      enabled: { true }, durationLimit: { 60 }, temporaryRoot: root
    )
    let completed = expectation(description: "on-device Mac audio transcription")
    var response: Any?
    recognition.recognize(
      audioArguments(
        bytes: try Data(contentsOf: sourceURL),
        maxBytes: 16 * 1024 * 1024,
        requestId: "mac-speech-e2e",
        includeTiming: true
      )
    ) { value in
      response = value
      completed.fulfill()
    }
    wait(for: [completed], timeout: 120)
    let payload = try XCTUnwrap(
      response as? [String: Any],
      "Speech should return timed text"
    )
    let transcript = try XCTUnwrap(payload["text"] as? String)
    XCTAssertFalse(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    let segments = try XCTUnwrap(payload["segments"] as? [[String: Any]])
    XCTAssertFalse(segments.isEmpty)
    var previousStart = -1.0
    for segment in segments {
      let start = try XCTUnwrap(segment["startSeconds"] as? Double)
      let duration = try XCTUnwrap(segment["durationSeconds"] as? Double)
      let rangeStart = try XCTUnwrap(segment["textRangeStart"] as? Int)
      let rangeLength = try XCTUnwrap(segment["textRangeLength"] as? Int)
      XCTAssertGreaterThanOrEqual(start, previousStart)
      XCTAssertGreaterThanOrEqual(start, 0)
      XCTAssertGreaterThan(duration, 0)
      XCTAssertGreaterThanOrEqual(rangeStart, 0)
      XCTAssertGreaterThan(rangeLength, 0)
      XCTAssertLessThanOrEqual(rangeStart + rangeLength, transcript.utf16.count)
      previousStart = start
    }
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
  }

  private func audioArguments(
    bytes: Data,
    maxBytes: Int,
    requestId: String,
    includeTiming: Bool = false
  ) -> [String: Any] {
    [
      "bytes": FlutterStandardTypedData(bytes: bytes),
      "maxBytes": maxBytes,
      "sourceLanguage": "en-US",
      "requestId": requestId,
      "sourceExtension": "wav",
      "includeTiming": includeTiming,
    ]
  }

  private func writeSilenceAudio(to url: URL, seconds: TimeInterval) throws {
    let format = try XCTUnwrap(
      AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
    )
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(seconds * format.sampleRate)
    let buffer = try XCTUnwrap(
      AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
    )
    buffer.frameLength = frames
    for channel in 0..<Int(file.processingFormat.channelCount) {
      guard let samples = buffer.floatChannelData?[channel] else {
        XCTFail("Synthetic audio must expose float samples")
        return
      }
      samples.initialize(repeating: 0, count: Int(frames))
    }
    try file.write(from: buffer)
  }

  @MainActor
  private func writeSpeechSample(to url: URL, phrase: String) throws {
    guard let voice = AVSpeechSynthesisVoice(language: "en-US") else {
      throw XCTSkip("The Mac runner has no en-US speech synthesis voice")
    }
    let utterance = AVSpeechUtterance(string: phrase)
    utterance.voice = voice
    let synthesizer = AVSpeechSynthesizer()
    let completed = expectation(description: "synthetic Mac speech file")
    var output: AVAudioFile?
    var writeError: Error?
    var didFinish = false
    let lock = NSLock()
    synthesizer.write(utterance) { audioBuffer in
      guard let buffer = audioBuffer as? AVAudioPCMBuffer else { return }
      lock.lock()
      defer { lock.unlock() }
      guard !didFinish else { return }
      if buffer.frameLength == 0 {
        didFinish = true
        completed.fulfill()
        return
      }
      do {
        if output == nil {
          output = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
        }
        try output?.write(from: buffer)
      } catch {
        didFinish = true
        writeError = error
        completed.fulfill()
      }
    }
    wait(for: [completed], timeout: 30)
    lock.lock()
    let error = writeError
    output = nil
    lock.unlock()
    if let error = error { throw error }
    let generated = try AVAudioFile(forReading: url)
    XCTAssertGreaterThan(generated.length, 0)
  }

  private func syntheticScannedPDF(lines: [String], rotation: Int) throws -> Data {
    let bytes = try syntheticImage(lines: lines)
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let pageImage: CGImage
    if rotation == 90 {
      // The PDF page rotation restores readable text while exercising rotated page bounds.
      guard let context = CGContext(
        data: nil,
        width: image.height,
        height: image.width,
        bitsPerComponent: 8,
        bytesPerRow: image.height * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      ) else { throw CocoaError(.fileWriteUnknown) }
      context.setFillColor(CGColor(gray: 1, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: image.height, height: image.width))
      context.translateBy(x: CGFloat(image.height), y: 0)
      context.rotate(by: .pi / 2)
      context.draw(
        image,
        in: CGRect(x: 0, y: 0, width: image.width, height: image.height)
      )
      guard let counterRotated = context.makeImage() else {
        throw CocoaError(.fileWriteUnknown)
      }
      pageImage = counterRotated
    } else {
      pageImage = image
    }
    let document = PDFDocument()
    guard let page = PDFPage(
      image: NSImage(
        cgImage: pageImage,
        size: NSSize(width: CGFloat(pageImage.width), height: CGFloat(pageImage.height))
      )
    ) else {
      throw CocoaError(.fileWriteUnknown)
    }
    page.rotation = rotation
    document.insert(page, at: 0)
    guard let result = document.dataRepresentation() else {
      throw CocoaError(.fileWriteUnknown)
    }
    return result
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
