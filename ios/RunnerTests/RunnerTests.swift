import AVFoundation
import CoreGraphics
import CoreMedia
import CoreText
import CoreVideo
import ImageIO
import PDFKit
import Darwin
import Speech
import Flutter
import UIKit
import XCTest

@testable import Runner

class RunnerTests: XCTestCase {
  @MainActor
  private func waitForPredicate(_ expectation: XCTestExpectation, timeout: TimeInterval, context: String) {
    let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
    XCTAssertEqual(result, .completed, "Timed out waiting for \(context) after \(timeout) seconds")
  }
  @MainActor
  func testPrivacyCoverIsIdempotentAndLeavesContentAttached() throws {
    // Use Runner's connected scene and installed delegate so removing either
    // lifecycle callback's cover operation breaks this regression. These direct
    // callbacks do not change UIApplication state or inspect Dart drafts/focus
    // or an actual app-switcher snapshot.
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .filter { $0.delegate is SceneDelegate }
    XCTAssertEqual(scenes.count, 1, "Runner is configured for a single hosted scene")
    let scene = try XCTUnwrap(scenes.first, "The hosted Runner scene must be connected")
    let delegate = try XCTUnwrap(scene.delegate as? SceneDelegate)
    let window = try XCTUnwrap(delegate.window)
    XCTAssertTrue(window.windowScene === scene)
    let content = try XCTUnwrap(window.rootViewController)
    defer {
      // Restore the active state, including on an unwrap failure.
      delegate.sceneDidBecomeActive(scene)
    }

    // Resume before any cover, then repeat the cycle to catch a stale reference.
    delegate.sceneDidBecomeActive(scene)
    window.layoutIfNeeded()
    let originalSubviews = window.subviews
    XCTAssertTrue(content.view.isDescendant(of: window))
    for _ in 0..<2 {
      delegate.sceneWillResignActive(scene)
      let cover = try XCTUnwrap(window.subviews.last)
      XCTAssertEqual(window.subviews.count, originalSubviews.count + 1)
      XCTAssertFalse(originalSubviews.contains(cover))
      XCTAssertEqual(cover.frame, window.bounds)
      XCTAssertEqual(cover.backgroundColor, UIColor.black)
      XCTAssertTrue(cover.isOpaque)
      XCTAssertEqual(cover.alpha, 1)
      XCTAssertFalse(cover.isHidden)
      XCTAssertFalse(cover.isAccessibilityElement)
      XCTAssertTrue(cover.accessibilityElementsHidden)
      // Check resizing policy without changing scene-managed window geometry.
      XCTAssertEqual(cover.autoresizingMask, [.flexibleWidth, .flexibleHeight])

      delegate.sceneWillResignActive(scene)
      XCTAssertEqual(window.subviews.count, originalSubviews.count + 1)
      XCTAssertTrue(window.subviews.last === cover)

      XCTAssertTrue(window.rootViewController === content)
      XCTAssertTrue(content.view.isDescendant(of: window))

      delegate.sceneDidBecomeActive(scene)
      delegate.sceneDidBecomeActive(scene)
      XCTAssertNil(cover.superview)
      XCTAssertEqual(window.subviews, originalSubviews)
      XCTAssertTrue(window.rootViewController === content)
      XCTAssertTrue(content.view.isDescendant(of: window))
    }
  }

  func testOptInNativeReadMemoryProfile() throws {
    let configured = ProcessInfo.processInfo.environment["KOTOHA_IMPORT_PROFILE_BYTES"] ?? ""
    guard !configured.isEmpty else { throw XCTSkip("Opt-in memory profile") }
    let requested = try XCTUnwrap(Int(configured))
    let validProfileSize = (1024...(16 * 1024 * 1024)).contains(requested)
    XCTAssertTrue(validProfileSize, "Profile fixture is bounded to 16 MiB")
    guard validProfileSize else { return }
    let chunk = Data((String(repeating: "a", count: 1003) + "日本語 مرحبا\n").utf8)
    XCTAssertEqual(chunk.count, 1024, "Multilingual profile chunk must be exactly 1 KiB")
    guard requested % chunk.count == 0 else {
      XCTFail("KOTOHA_IMPORT_PROFILE_BYTES must use complete 1-KiB UTF-8 fixture chunks")
      return
    }
    let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    defer { try? FileManager.default.removeItem(at: local) }
    XCTAssertTrue(FileManager.default.createFile(atPath: local.path, contents: nil))
    let file = try FileHandle(forWritingTo: local)
    do {
      for _ in 0..<(requested / chunk.count) { try file.write(contentsOf: chunk) }
      try file.close()
    } catch { try? file.close(); throw error }
    var before = rusage()
    XCTAssertEqual(getrusage(RUSAGE_SELF, &before), 0)
    let start = ProcessInfo.processInfo.systemUptime
    let result = try TextDocumentReader().read(local)
    let bytes = try XCTUnwrap(result["bytes"] as? FlutterStandardTypedData)
    XCTAssertEqual(bytes.data.count, requested, "Native profile must return exactly the requested bytes")
    var after = rusage()
    XCTAssertEqual(getrusage(RUSAGE_SELF, &after), 0)
    print("KotohaImportProfile native-read bytes=\(bytes.data.count) seconds=\(ProcessInfo.processInfo.systemUptime - start) peakBeforeBytes=\(before.ru_maxrss) peakAfterBytes=\(after.ru_maxrss) os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
  }

  func testSpeechLanguageSelectionRequiresExactOrUniqueBaseMatch() {
    XCTAssertEqual(
      AppleRecognitionLanguage.match(
        "en-us", supportedLanguages: ["fr-FR", "en_US"]
      ),
      "en_US"
    )
    XCTAssertEqual(
      AppleRecognitionLanguage.match(
        "en", supportedLanguages: ["en-US"]
      ),
      "en-US"
    )
    XCTAssertNil(
      AppleRecognitionLanguage.match(
        "en", supportedLanguages: ["en-US", "en-GB"]
      )
    )
    XCTAssertNil(
      AppleRecognitionLanguage.match("  ", supportedLanguages: ["en-US"])
    )
  }

  func testAudioImportBoundsAndScopedAccessLifetime() throws {
    let url = URL(fileURLWithPath: "/synthetic/audio.m4a")
    var starts = 0
    var stops = 0
    var reader = TextDocumentReader()
    reader.audioDurationLimit = { 10 }
    reader.startScope = { _ in starts += 1; return true }
    reader.stopScope = { _ in stops += 1 }
    reader.coordinate = { selected, accessor in
      XCTAssertEqual(selected, url)
      accessor(selected)
    }
    reader.fileSize = { _ in 1024 }
    reader.audioDuration = { _ in 5 }

    let access = try reader.beginAudioAccess(url, maxBytes: 1024)
    XCTAssertEqual(access.duration, 5)
    XCTAssertEqual(starts, 1)
    XCTAssertEqual(stops, 0, "The selected file remains scoped through recognition")
    access.stop()
    XCTAssertEqual(stops, 1)

    reader.fileSize = { _ in 1025 }
    XCTAssertThrowsError(try reader.beginAudioAccess(url, maxBytes: 1024))
    XCTAssertEqual(starts, 2)
    XCTAssertEqual(stops, 2, "A rejected file releases its scope immediately")

    reader.fileSize = { _ in 1024 }
    reader.audioDuration = { _ in 11 }
    XCTAssertThrowsError(try reader.beginAudioAccess(url, maxBytes: 1024))
    XCTAssertEqual(starts, 3)
    XCTAssertEqual(stops, 3, "An over-duration file releases its scope immediately")
  }

  func testSpeechRequestUsesPunctuationOnlyForTimedSubtitles() throws {
    let url = URL(fileURLWithPath: "/synthetic/audio.m4a")
    XCTAssertNil(
      TextImportPlugin.makeOnDeviceSpeechRequest(
        url: url, supported: false, includeTiming: true
      )
    )
    let plain = try XCTUnwrap(
      TextImportPlugin.makeOnDeviceSpeechRequest(
        url: url, supported: true, includeTiming: false
      )
    )
    let timed = try XCTUnwrap(
      TextImportPlugin.makeOnDeviceSpeechRequest(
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

  private func writeSilenceAudio(to url: URL, seconds: TimeInterval) throws {
    let format = try XCTUnwrap(
      AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
    )
    let audioFile = try AVAudioFile(forWriting: url, settings: format.settings)
    let frameCount = AVAudioFrameCount(seconds * format.sampleRate)
    let buffer = try XCTUnwrap(
      AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: frameCount)
    )
    buffer.frameLength = frameCount
    for channel in 0..<Int(audioFile.processingFormat.channelCount) {
      guard let samples = buffer.floatChannelData?[channel] else {
        XCTFail("Synthetic PCM format must expose float samples")
        return
      }
      samples.initialize(repeating: 0, count: Int(frameCount))
    }
    try audioFile.write(from: buffer)
  }

  func testAudioReaderEnforcesRealFileDurationLimit() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeSilenceAudio(to: url, seconds: 2)

    var reader = TextDocumentReader()
    reader.audioDurationLimit = { 3 }
    let access = try reader.beginAudioAccess(url, maxBytes: 16 * 1024 * 1024)
    XCTAssertEqual(access.duration, 2, accuracy: 0.01)
    access.stop()

    reader.audioDurationLimit = { 1 }
    XCTAssertThrowsError(
      try reader.beginAudioAccess(url, maxBytes: 16 * 1024 * 1024)
    ) { error in
      guard let failure = error as? TextImportFailure,
        case .audioTooLarge = failure else {
        XCTFail("An over-duration file must be refused before Speech submission")
        return
      }
    }
  }

  private func makeAudioSampleBuffer(
    format: AVAudioFormat,
    frameCount: AVAudioFrameCount
  ) throws -> CMSampleBuffer {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
      throw CocoaError(.fileWriteUnknown)
    }
    buffer.frameLength = frameCount
    guard let channels = buffer.floatChannelData else {
      throw CocoaError(.fileWriteUnknown)
    }
    for channel in 0..<Int(format.channelCount) {
      channels[channel].initialize(repeating: 0, count: Int(frameCount))
    }
    var asbd = format.streamDescription.pointee
    var formatDescription: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault,
      asbd: &asbd,
      layoutSize: 0,
      layout: nil,
      magicCookieSize: 0,
      magicCookie: nil,
      extensions: nil,
      formatDescriptionOut: &formatDescription
    ) == noErr, let formatDescription = formatDescription else {
      throw CocoaError(.fileWriteUnknown)
    }
    let audioBuffer = buffer.audioBufferList.pointee.mBuffers
    let byteCount = Int(audioBuffer.mDataByteSize)
    guard byteCount > 0, let data = audioBuffer.mData else {
      throw CocoaError(.fileWriteUnknown)
    }
    var blockBuffer: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: byteCount,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: byteCount,
      flags: 0,
      blockBufferOut: &blockBuffer
    ) == kCMBlockBufferNoErr, let blockBuffer = blockBuffer else {
      throw CocoaError(.fileWriteUnknown)
    }
    guard CMBlockBufferReplaceDataBytes(
      with: data,
      blockBuffer: blockBuffer,
      offsetIntoDestination: 0,
      dataLength: byteCount
    ) == kCMBlockBufferNoErr else {
      throw CocoaError(.fileWriteUnknown)
    }
    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
      presentationTimeStamp: .zero,
      decodeTimeStamp: .invalid
    )
    var sampleBuffer: CMSampleBuffer?
    guard CMSampleBufferCreate(
      allocator: kCFAllocatorDefault,
      dataBuffer: blockBuffer,
      dataReady: true,
      makeDataReadyCallback: nil,
      refcon: nil,
      formatDescription: formatDescription,
      sampleCount: CMItemCount(frameCount),
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleSizeEntryCount: 0,
      sampleSizeArray: nil,
      sampleBufferOut: &sampleBuffer
    ) == noErr, let sampleBuffer = sampleBuffer else {
      throw CocoaError(.fileWriteUnknown)
    }
    return sampleBuffer
  }

  @MainActor
  private func writeSyntheticMovie(
    to url: URL,
    video: Bool = true,
    audioTracks: Int = 1,
    seconds: Double = 1
  ) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    var videoInput: AVAssetWriterInput?
    var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    if video {
      let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 64,
        AVVideoHeightKey: 64,
      ])
      input.expectsMediaDataInRealTime = false
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: 64,
          kCVPixelBufferHeightKey as String: 64,
        ]
      )
      guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
      writer.add(input)
      videoInput = input
      pixelAdaptor = adaptor
    }
    var audioInputs: [AVAssetWriterInput] = []
    for _ in 0..<audioTracks {
      let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 32_000,
      ])
      input.expectsMediaDataInRealTime = false
      guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
      writer.add(input)
      audioInputs.append(input)
    }
    guard writer.startWriting() else {
      throw writer.error ?? CocoaError(.fileWriteUnknown)
    }
    writer.startSession(atSourceTime: .zero)
    let lock = NSLock()
    var writeFailure: Error?
    func record(_ error: Error?) {
      lock.lock()
      if writeFailure == nil { writeFailure = error }
      lock.unlock()
    }
    let group = DispatchGroup()
    if let input = videoInput, let adaptor = pixelAdaptor {
      group.enter()
      let queue = DispatchQueue(label: "kotoha.synthetic.movie.video")
      let totalFrames = 10
      var frame = 0
      var finished = false
      input.requestMediaDataWhenReady(on: queue) {
        while !finished && input.isReadyForMoreMediaData {
          if frame == totalFrames {
            finished = true
            input.markAsFinished()
            group.leave()
            return
          }
          guard let pool = adaptor.pixelBufferPool else {
            record(CocoaError(.fileWriteUnknown))
            finished = true
            input.markAsFinished()
            group.leave()
            return
          }
          var pixelBuffer: CVPixelBuffer?
          guard CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault, pool, &pixelBuffer
          ) == kCVReturnSuccess, let pixelBuffer = pixelBuffer else {
            record(CocoaError(.fileWriteUnknown))
            finished = true
            input.markAsFinished()
            group.leave()
            return
          }
          CVPixelBufferLockBaseAddress(pixelBuffer, [])
          if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, 0x80, CVPixelBufferGetDataSize(pixelBuffer))
          }
          CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
          let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(totalFrames))
          if !adaptor.append(pixelBuffer, withPresentationTime: time) {
            record(writer.error ?? CocoaError(.fileWriteUnknown))
            finished = true
            input.markAsFinished()
            group.leave()
            return
          }
          frame += 1
        }
      }
    }
    if !audioInputs.isEmpty {
      let format = try XCTUnwrap(
        AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
      )
      let frameCount = AVAudioFrameCount(seconds * format.sampleRate)
      for input in audioInputs {
        let sampleBuffer = try makeAudioSampleBuffer(format: format, frameCount: frameCount)
        group.enter()
        let queue = DispatchQueue(label: "kotoha.synthetic.movie.audio")
        var finished = false
        input.requestMediaDataWhenReady(on: queue) {
          guard !finished, input.isReadyForMoreMediaData else { return }
          finished = true
          if !input.append(sampleBuffer) {
            record(writer.error ?? CocoaError(.fileWriteUnknown))
          }
          input.markAsFinished()
          group.leave()
        }
      }
    }
    let completed = expectation(description: "synthetic movie written")
    group.notify(queue: .global(qos: .userInitiated)) {
      writer.finishWriting {
        record(writer.error)
        completed.fulfill()
      }
    }
    wait(for: [completed], timeout: 30)
    lock.lock()
    let failure = writeFailure
    lock.unlock()
    if let failure = failure { throw failure }
    guard writer.status == .completed else {
      throw writer.error ?? CocoaError(.fileWriteUnknown)
    }
  }

  @MainActor
  private func runMoviePreparation(
    _ reader: TextDocumentReader,
    url: URL,
    maxBytes: Int,
    workspace: AudioExtractionWorkspace
  ) throws -> Result<(url: URL, duration: TimeInterval, stop: () -> Void), TextImportFailure> {
    let completed = expectation(description: "movie audio preparation")
    var result: Result<(url: URL, duration: TimeInterval, stop: () -> Void), TextImportFailure>?
    DispatchQueue.global(qos: .userInitiated).async {
      reader.beginMovieAudioAccess(url, maxBytes: maxBytes, workspace: workspace) {
        result = $0
        completed.fulfill()
      }
    }
    wait(for: [completed], timeout: 30)
    return try XCTUnwrap(result)
  }

  @MainActor
  func testMovieAudioExtractionProducesPlayableM4AAndRemovesTemp() throws {
    let movie = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: movie) }
    try writeSyntheticMovie(to: movie, video: true, audioTracks: 1, seconds: 1)
    XCTAssertTrue(TextDocumentReader.isMovieSelection(movie))
    XCTAssertFalse(
      TextDocumentReader.isMovieSelection(
        FileManager.default.temporaryDirectory.appendingPathComponent("audio.m4a")
      )
    )
    var reader = TextDocumentReader()
    reader.audioDurationLimit = { 5 }
    let scopeLock = NSLock()
    var scopeStarts = 0
    var scopeStops = 0
    reader.startScope = { _ in
      scopeLock.lock()
      scopeStarts += 1
      scopeLock.unlock()
      return true
    }
    reader.stopScope = { _ in
      scopeLock.lock()
      scopeStops += 1
      scopeLock.unlock()
    }
    let workspace = AudioExtractionWorkspace()
    let result = try runMoviePreparation(
      reader, url: movie, maxBytes: 16 * 1024 * 1024, workspace: workspace
    )
    let access = try result.get()
    scopeLock.lock()
    let starts = scopeStarts
    let stops = scopeStops
    scopeLock.unlock()
    XCTAssertEqual(starts, 1)
    XCTAssertEqual(stops, 1, "Provider scope ends before asynchronous export completes")
    XCTAssertEqual(access.duration, 1, accuracy: 0.3)
    XCTAssertEqual(access.url.pathExtension, "m4a")
    XCTAssertTrue(access.url.path.hasPrefix(workspace.directory.path + "/"))
    let extracted = try AVAudioFile(forReading: access.url)
    let extractedDuration = Double(extracted.length) / extracted.processingFormat.sampleRate
    XCTAssertEqual(extractedDuration, 1, accuracy: 0.3)
    XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.directory.path))
    access.stop()
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: workspace.directory.path),
      "Movie snapshot and extracted audio must be removed after success"
    )
  }

  @MainActor
  func testMovieAudioExtractionFailsClosedWithoutSingleAudioTrack() throws {
    let directory = FileManager.default.temporaryDirectory
    let noAudio = directory.appendingPathComponent(UUID().uuidString + ".mov")
    let twoAudio = directory.appendingPathComponent(UUID().uuidString + ".mov")
    defer {
      try? FileManager.default.removeItem(at: noAudio)
      try? FileManager.default.removeItem(at: twoAudio)
    }
    try writeSyntheticMovie(to: noAudio, video: true, audioTracks: 0, seconds: 1)
    try writeSyntheticMovie(to: twoAudio, video: true, audioTracks: 2, seconds: 1)
    for movie in [noAudio, twoAudio] {
      var reader = TextDocumentReader()
      reader.audioDurationLimit = { 5 }
      let workspace = AudioExtractionWorkspace()
      let result = try runMoviePreparation(
        reader, url: movie, maxBytes: 16 * 1024 * 1024, workspace: workspace
      )
      guard case .failure(let failure) = result else {
        XCTFail("A movie without exactly one audio track must fail closed")
        continue
      }
      guard case .audioRecognitionFailed = failure else {
        XCTFail("Unexpected failure: \(failure)")
        continue
      }
      XCTAssertFalse(
        FileManager.default.fileExists(atPath: workspace.directory.path),
        "A rejected movie must remove its temporary directory"
      )
    }
  }

  @MainActor
  func testMovieAudioExtractionEnforcesSourceSizeAndDurationBounds() throws {
    let movie = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: movie) }
    try writeSyntheticMovie(to: movie, video: true, audioTracks: 1, seconds: 1)

    var sizeReader = TextDocumentReader()
    sizeReader.audioDurationLimit = { 5 }
    sizeReader.fileSize = { _ in 1 }
    let sizeWorkspace = AudioExtractionWorkspace()
    let sizeResult = try runMoviePreparation(
      sizeReader, url: movie, maxBytes: 64, workspace: sizeWorkspace
    )
    guard case .failure(let sizeFailure) = sizeResult else {
      XCTFail("The streaming snapshot must enforce the actual source byte count")
      return
    }
    guard case .audioTooLarge = sizeFailure else {
      XCTFail("Unexpected size failure: \(sizeFailure)")
      return
    }
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: sizeWorkspace.directory.path),
      "An over-bound snapshot must remove its temporary directory"
    )

    var durationReader = TextDocumentReader()
    durationReader.audioDurationLimit = { 0.5 }
    let durationWorkspace = AudioExtractionWorkspace()
    let durationResult = try runMoviePreparation(
      durationReader, url: movie, maxBytes: 16 * 1024 * 1024, workspace: durationWorkspace
    )
    guard case .failure(let durationFailure) = durationResult else {
      XCTFail("A movie over the duration limit must fail closed")
      return
    }
    guard case .audioTooLarge = durationFailure else {
      XCTFail("Unexpected duration failure: \(durationFailure)")
      return
    }
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: durationWorkspace.directory.path),
      "An over-duration movie must remove its temporary directory"
    )
  }

  @MainActor
  func testMovieAudioExtractionCancellationIgnoresLateExportAndRemovesTemp() throws {
    let movie = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: movie) }
    try writeSyntheticMovie(to: movie, video: true, audioTracks: 1, seconds: 1)

    var reader = TextDocumentReader()
    reader.audioDurationLimit = { 5 }
    let exportStarted = expectation(description: "movie export started")
    let completed = expectation(description: "movie extraction cancelled")
    let lock = NSLock()
    var pendingExport: ((Result<Void, Error>) -> Void)?
    reader.exportMovieAudio = { _, completion in
      lock.lock()
      pendingExport = completion
      lock.unlock()
      exportStarted.fulfill()
    }
    let workspace = AudioExtractionWorkspace()
    var result: Result<(url: URL, duration: TimeInterval, stop: () -> Void), TextImportFailure>?
    DispatchQueue.global(qos: .userInitiated).async {
      reader.beginMovieAudioAccess(
        movie, maxBytes: 16 * 1024 * 1024, workspace: workspace
      ) {
        result = $0
        completed.fulfill()
      }
    }
    wait(for: [exportStarted], timeout: 30)
    workspace.cancel()
    lock.lock()
    let lateExport = pendingExport
    lock.unlock()
    lateExport?(.success(()))
    wait(for: [completed], timeout: 10)
    guard case .failure(let failure)? = result else {
      XCTFail("Cancellation must reject the late export completion")
      return
    }
    guard case .audioRecognitionFailed = failure else {
      XCTFail("Unexpected cancellation failure: \(failure)")
      return
    }
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: workspace.directory.path),
      "Cancellation must remove the temporary directory"
    )
  }

  func testTextImportReaderScopeAndReadFailures() throws {
    let url = URL(fileURLWithPath: "/synthetic/sample.MaRkDoWn")
    let bytes = Data("# 日本語\nمرحبا".utf8)
    for scoped in [false, true] {
      for failure in ["none", "coordinate", "read", "name"] {
        var starts = 0
        var stops = 0
        var loads = 0
        var reader = TextDocumentReader()
        reader.startScope = { _ in starts += 1; return scoped }
        reader.stopScope = { _ in stops += 1 }
        reader.coordinate = { selected, accessor in
          XCTAssertEqual(selected, url)
          if failure == "coordinate" { throw CocoaError(.fileReadUnknown) }
          accessor(selected)
        }
        reader.fileSize = { _ in bytes.count }
        reader.load = { _, _ in
          loads += 1
          if failure == "read" { throw CocoaError(.fileReadNoPermission) }
          return bytes
        }
        if failure == "none" {
          let result = try reader.read(url)
          XCTAssertEqual(result["name"] as? String, "sample.MaRkDoWn")
          XCTAssertEqual((result["bytes"] as? FlutterStandardTypedData)?.data, bytes)
        } else {
          let selected = failure == "name" ? url.deletingLastPathComponent() : url
          XCTAssertThrowsError(try reader.read(selected))
        }
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, scoped ? 1 : 0)
        XCTAssertEqual(loads, failure == "none" || failure == "read" ? 1 : 0)
      }
    }
    // Real Foundation coordination/Data on a synthetic local URL; no claim that
    // this fixture exercises an external provider's security-scoped grant.
    for suffix in [".txt", ".md", ".markdown", ".srt", ".vtt", ".docx", ".html", ".htm"] {
      let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + suffix)
      try bytes.write(to: local)
      let result = try TextDocumentReader().read(local)
      XCTAssertEqual((result["bytes"] as? FlutterStandardTypedData)?.data, bytes)
      try FileManager.default.removeItem(at: local)
      XCTAssertThrowsError(try TextDocumentReader().read(local))
    }
  }

  func testTextImportReaderEnforcesSizeBeforeAndDuringRead() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    let bytes = Data([65, 66, 67])
    try bytes.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    var reader = TextDocumentReader()
    let result = try reader.read(url, maxBytes: bytes.count)
    XCTAssertEqual((result["bytes"] as? FlutterStandardTypedData)?.data, bytes)
    let maxBytes = bytes.count - 1
    let boundedLoad = reader.load
    reader.load = { _, _ in
      XCTFail("An oversized file must be rejected before loading")
      return bytes
    }
    XCTAssertThrowsError(try reader.read(url, maxBytes: maxBytes))

    // Simulate stale metadata, then verify a default read and a custom reply both fail.
    reader.fileSize = { _ in maxBytes }
    reader.load = boundedLoad
    XCTAssertThrowsError(try reader.read(url, maxBytes: maxBytes))
    reader.load = { _, _ in bytes }
    XCTAssertThrowsError(try reader.read(url, maxBytes: maxBytes))
  }

  private func syntheticImage(lines: [String]) throws -> Data {
    let width = 1200
    let height = 400
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = Data(count: width * height * 4)
    guard let image = pixels.withUnsafeMutableBytes({ buffer -> CGImage? in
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
      context.fill(
        CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
      )
      let baseFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 76, nil)
      for (index, text) in lines.enumerated() {
        let value = text as CFString
        let font = CTFontCreateForString(
          baseFont,
          value,
          CFRange(location: 0, length: CFStringGetLength(value))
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
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return output as Data
  }

  private func syntheticScannedPDF(lines: [String], rotation: Int) throws -> Data {
    let bytes = try syntheticImage(lines: lines)
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let page = PDFPage(image: UIImage(cgImage: image)) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    page.rotation = rotation
    let document = PDFDocument()
    document.insert(page, at: 0)
    guard let data = document.dataRepresentation() else {
      throw CocoaError(.fileWriteUnknown)
    }
    return data
  }

  private func rotatedExifImage(lines: [String]) throws -> Data {
    let baseBytes = try syntheticImage(lines: lines)
    guard let source = CGImageSourceCreateWithData(baseBytes as CFData, nil),
      let base = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw CocoaError(.fileReadCorruptFile) }
    let width = base.height
    let height = base.width
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = Data(count: width * height * 4)
    guard let raw = pixels.withUnsafeMutableBytes({ buffer -> CGImage? in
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
      context.translateBy(x: CGFloat(width), y: 0)
      context.rotate(by: .pi / 2)
      context.draw(
        base,
        in: CGRect(
          x: 0, y: 0, width: CGFloat(base.width), height: CGFloat(base.height)
        )
      )
      return context.makeImage()
    }) else { throw CocoaError(.fileWriteUnknown) }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      output, "public.jpeg" as CFString, 1, nil
    ) else { throw CocoaError(.fileWriteUnknown) }
    let properties: [CFString: Any] = [
      kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
      kCGImageDestinationLossyCompressionQuality: 1.0,
    ]
    CGImageDestinationAddImage(destination, raw, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return output as Data
  }

  func testImageTextRecognitionProfileIsExplicit() {
    let bundle = Bundle(for: TextImportPlugin.self)
    XCTAssertEqual(
      bundle.object(forInfoDictionaryKey: "KotohaImageTextRecognitionLevel") as? String,
      "accurate"
    )
  }

  func testImageTextReaderUsesRuntimeLanguageAndFailsClosed() throws {
    var reader = TextDocumentReader()
    let image = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".png")
    let imageBytes = try syntheticImage(lines: ["Kotoha OCR 123", "Layout sample 456"])
    try imageBytes.write(to: image)
    defer { try? FileManager.default.removeItem(at: image) }
    XCTAssertEqual(
      try reader.readImageText(image, maxBytes: imageBytes.count, sourceLanguage: "en-US"),
      "Kotoha OCR 123\nLayout sample 456"
    )
    let rotated = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".jpg")
    let rotatedBytes = try rotatedExifImage(
      lines: ["Kotoha OCR 123", "Layout sample 456"]
    )
    guard let rotatedSource = CGImageSourceCreateWithData(rotatedBytes as CFData, nil),
      let rotatedProperties = CGImageSourceCopyPropertiesAtIndex(rotatedSource, 0, nil)
        as? [CFString: Any],
      let storedOrientation = rotatedProperties[kCGImagePropertyOrientation] as? NSNumber
    else { throw CocoaError(.fileReadCorruptFile) }
    XCTAssertEqual(storedOrientation.intValue, Int(CGImagePropertyOrientation.right.rawValue))
    try rotatedBytes.write(to: rotated)
    defer { try? FileManager.default.removeItem(at: rotated) }
    XCTAssertEqual(
      try reader.readImageText(
        rotated, maxBytes: rotatedBytes.count, sourceLanguage: "en-US"
      ),
      "Kotoha OCR 123\nLayout sample 456"
    )
    XCTAssertThrowsError(
      try reader.readImageText(image, maxBytes: imageBytes.count, sourceLanguage: "zz")
    ) { error in
      guard let failure = error as? TextImportFailure,
        case .imageLanguageUnavailable = failure else {
        XCTFail("Unsupported source language must fail closed")
        return
      }
    }
    var boundedReader = TextDocumentReader()
    boundedReader.imagePixelLimit = { 400_000 }
    XCTAssertThrowsError(
      try boundedReader.readImageText(
        image, maxBytes: imageBytes.count, sourceLanguage: "en-US"
      )
    ) { error in
      guard let failure = error as? TextImportFailure, case .tooLarge = failure else {
        XCTFail("The configured raster budget must be enforced before recognition")
        return
      }
    }
    boundedReader.imagePixelLimit = { nil }
    XCTAssertThrowsError(
      try boundedReader.readImageText(
        image, maxBytes: imageBytes.count, sourceLanguage: "en-US"
      )
    ) { error in
      guard let failure = error as? TextImportFailure,
        case .imageRecognitionFailed = failure else {
        XCTFail("Missing raster policy must fail closed")
        return
      }
    }

    let blank = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".png")
    let blankBytes = try syntheticImage(lines: [])
    try blankBytes.write(to: blank)
    defer { try? FileManager.default.removeItem(at: blank) }
    XCTAssertThrowsError(
      try reader.readImageText(blank, maxBytes: blankBytes.count, sourceLanguage: "en-US")
    ) { error in
      guard let failure = error as? TextImportFailure,
        case .noTextRecognized = failure else {
        XCTFail("No text must not become an empty source replacement")
        return
      }
    }
  }

  func testPdfImageRecognitionPreservesRotatedPageBounds() throws {
    var reader = TextDocumentReader()
    let bytes = try syntheticScannedPDF(
      lines: ["Kotoha PDF 123", "Page OCR 456"], rotation: 90
    )
    guard let provider = CGDataProvider(data: bytes as CFData),
      let document = CGPDFDocument(provider), let page = document.page(at: 1) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let cropBox = page.getBoxRect(.cropBox)
    let result = try reader.recognizePdfPageText(
      bytes, pageIndex: 0, maxBytes: bytes.count, sourceLanguage: "en-US"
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
      XCTAssertGreaterThanOrEqual(left, cropBox.minX - 1)
      XCTAssertGreaterThanOrEqual(bottom, cropBox.minY - 1)
      XCTAssertLessThanOrEqual(right, cropBox.maxX + 1)
      XCTAssertLessThanOrEqual(top, cropBox.maxY + 1)
    }

    let blank = try syntheticScannedPDF(lines: [], rotation: 0)
    XCTAssertThrowsError(
      try reader.recognizePdfPageText(
        blank, pageIndex: 0, maxBytes: blank.count, sourceLanguage: "en-US"
      )
    ) { error in
      guard let failure = error as? TextImportFailure, case .noTextRecognized = failure else {
        XCTFail("A blank image-only page must not replace the source with empty text")
        return
      }
    }
  }

  @MainActor
  func testTextImportOpenRejectsMissingOrInvalidLimit() {
    let plugin = TextImportPlugin()
    let arguments: [Any?] = [nil, "not a map", [:], ["maxBytes": "8"], ["maxBytes": 8.5],
                             ["maxBytes": true], ["maxBytes": 0], ["maxBytes": 16 * 1024 * 1024 + 1]]
    for value in arguments {
      var completions = 0
      plugin.handle(FlutterMethodCall(methodName: "open", arguments: value)) { result in
        completions += 1
        XCTAssertEqual((result as? FlutterError)?.code, "invalid_limit")
      }
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
    }
  }

  @MainActor
  func testImageTextOpenRejectsInvalidArgumentsAndEmptyLanguage() {
    let plugin = TextImportPlugin()
    let invalid: [Any?] = [
      nil,
      "not a map",
      [:],
      ["maxBytes": 8],
      ["maxBytes": 8, "sourceLanguage": 8],
      ["maxBytes": 8, "sourceLanguage": String(repeating: "x", count: 65)],
    ]
    for arguments in invalid {
      var completions = 0
      plugin.handle(
        FlutterMethodCall(methodName: "openImageText", arguments: arguments)
      ) { result in
        completions += 1
        XCTAssertEqual((result as? FlutterError)?.code, "invalid_limit")
      }
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
    }

    var completions = 0
    plugin.handle(
      FlutterMethodCall(
        methodName: "openImageText",
        arguments: ["maxBytes": 8, "sourceLanguage": "  "]
      )
    ) { result in
      completions += 1
      XCTAssertEqual(
        (result as? FlutterError)?.code,
        TextImportFailure.imageLanguageUnavailable.channelCode
      )
    }
    XCTAssertEqual(completions, 1)
    XCTAssertNil(plugin.picker)
  }

  @MainActor
  func testAudioTextRouteIsEnabledByDeploymentDefault() {
    let plugin = TextImportPlugin()
    XCTAssertTrue(plugin.reader.audioTextEnabled())
    plugin.handle(
      FlutterMethodCall(methodName: "audioTextEnabled", arguments: nil)
    ) { result in
      XCTAssertEqual(result as? Bool, true)
    }
  }

  func testTemporaryMediaCleanupRemovesOnlyOwnedUuidDirectories() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory
      .appendingPathComponent("kotoha-cleanup-\(UUID().uuidString)", isDirectory: true)
    try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fileManager.removeItem(at: root) }

    let speech = root.appendingPathComponent("kotoha-speech-\(UUID().uuidString)", isDirectory: true)
    let audio = root.appendingPathComponent("kotoha-audio-\(UUID().uuidString)", isDirectory: true)
    let link = root.appendingPathComponent("kotoha-speech-\(UUID().uuidString)", isDirectory: true)
    let other = root.appendingPathComponent("other-\(UUID().uuidString)", isDirectory: true)
    let nearMatch = root.appendingPathComponent("kotoha-speech-not-a-uuid", isDirectory: true)
    try fileManager.createDirectory(at: speech, withIntermediateDirectories: false)
    try fileManager.createDirectory(at: audio, withIntermediateDirectories: false)
    try fileManager.createDirectory(at: other, withIntermediateDirectories: false)
    try fileManager.createDirectory(at: nearMatch, withIntermediateDirectories: false)
    try Data([1, 2, 3]).write(to: speech.appendingPathComponent("selected.wav"))
    try Data([4, 5, 6]).write(to: audio.appendingPathComponent("selected.m4a"))
    let originalBytes = Data([9, 8, 7])
    let original = root.appendingPathComponent("selected.wav")
    try originalBytes.write(to: original)
    try fileManager.createSymbolicLink(at: link, withDestinationURL: original)

    try TemporaryMediaWorkspaceCleaner.removeAbandonedDirectories(
      in: root, prefix: "kotoha-speech-"
    )
    XCTAssertFalse(fileManager.fileExists(atPath: speech.path))
    XCTAssertTrue(fileManager.fileExists(atPath: audio.path))
    XCTAssertTrue(fileManager.fileExists(atPath: other.path))
    XCTAssertTrue(fileManager.fileExists(atPath: nearMatch.path))
    XCTAssertNoThrow(try fileManager.destinationOfSymbolicLink(atPath: link.path))
    XCTAssertEqual(try Data(contentsOf: original), originalBytes)

    try TemporaryMediaWorkspaceCleaner.removeAbandonedDirectories(
      in: root, prefix: "kotoha-audio-"
    )
    XCTAssertFalse(fileManager.fileExists(atPath: audio.path))
    XCTAssertEqual(try Data(contentsOf: original), originalBytes)
  }

  @MainActor
  func testAudioTextRouteFailsClosedWhenStartupStagingCleanupFails() {
    let plugin = TextImportPlugin(audioStagingReady: false)
    plugin.handle(
      FlutterMethodCall(methodName: "audioTextEnabled", arguments: nil)
    ) { result in
      XCTAssertEqual(result as? Bool, false)
    }
    plugin.handle(
      FlutterMethodCall(methodName: "openAudioText", arguments: nil)
    ) { result in
      XCTAssertEqual((result as? FlutterError)?.code, "audio_recognition_failed")
    }
    XCTAssertNil(plugin.picker)
  }

  @MainActor
  func testAudioTextRouteFailsClosedWhenDeploymentGateIsOff() {
    let plugin = TextImportPlugin()
    plugin.reader.audioTextEnabled = { false }
    plugin.handle(
      FlutterMethodCall(
        methodName: "openAudioText",
        arguments: [
          "maxBytes": 1024,
          "sourceLanguage": "en-US",
          "requestId": "audio-disabled",
          "includeTiming": false,
        ]
      )
    ) { result in
      XCTAssertEqual((result as? FlutterError)?.code, "audio_feature_disabled")
    }
    XCTAssertNil(plugin.picker)
  }

  @MainActor
  func testAudioTextOpenRejectsInvalidArgumentsAndEmptyLanguage() {
    let plugin = TextImportPlugin()
    let invalid: [Any?] = [
      nil,
      "not a map",
      [:],
      ["maxBytes": 0, "sourceLanguage": "en-US", "requestId": "audio-1"],
      ["maxBytes": 8, "sourceLanguage": 8, "requestId": "audio-1"],
      ["maxBytes": 8, "sourceLanguage": "en-US", "requestId": ""],
      ["maxBytes": 8, "sourceLanguage": "en-US", "requestId": String(repeating: "x", count: 65)],
      ["maxBytes": true, "sourceLanguage": "en-US", "requestId": "audio-1"],
    ]
    for arguments in invalid {
      var completions = 0
      plugin.handle(
        FlutterMethodCall(methodName: "openAudioText", arguments: arguments)
      ) { result in
        completions += 1
        XCTAssertEqual((result as? FlutterError)?.code, "invalid_limit")
      }
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
    }

    var completions = 0
    plugin.handle(
      FlutterMethodCall(
        methodName: "openAudioText",
        arguments: [
          "maxBytes": 8,
          "sourceLanguage": "  ",
          "requestId": "audio-1",
          "includeTiming": false,
        ]
      )
    ) { result in
      completions += 1
      XCTAssertEqual(
        (result as? FlutterError)?.code,
        TextImportFailure.audioLanguageUnavailable.channelCode
      )
    }
    XCTAssertEqual(completions, 1)
    XCTAssertNil(plugin.picker)
  }

  @MainActor
  private func writeSpeechSample(to url: URL, phrase: String) throws {
    guard let voice = AVSpeechSynthesisVoice(language: "en-US") else {
      throw XCTSkip("The simulator has no en-US synthesis voice")
    }
    let utterance = AVSpeechUtterance(string: phrase)
    utterance.voice = voice
    let synthesizer = AVSpeechSynthesizer()
    let completed = expectation(description: "synthetic speech file")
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
    let audioWriteError = writeError
    output = nil
    lock.unlock()
    if let audioWriteError = audioWriteError { throw audioWriteError }
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    let generatedAudio = try AVAudioFile(forReading: url)
    XCTAssertGreaterThan(
      generatedAudio.length,
      0,
      "Synthetic speech must contain audio frames"
    )
  }

  @MainActor
  func testSelectedAudioTranscriptionRunsOnDeviceWhenSimulatorSupportsIt() throws {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      print("KotohaAudioTranscriptionSkip reason=speech-authorization-not-granted")
      throw XCTSkip("Speech authorization is not granted on this simulator")
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
      recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      print("KotohaAudioTranscriptionSkip reason=on-device-speech-unavailable")
      throw XCTSkip("The simulator does not report en-US on-device Speech support")
    }
    let locale = AVSpeechSynthesisVoice.speechVoices().first {
      $0.language.caseInsensitiveCompare("en-US") == .orderedSame
    }
    guard locale != nil else {
      print("KotohaAudioTranscriptionSkip reason=speech-voice-unavailable")
      throw XCTSkip("The simulator has no en-US speech voice")
    }
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeSpeechSample(to: url, phrase: "Hello, this is a short speech test")

    let active = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      TextImportPlugin.activePresenter() != nil
    }, object: nil)
    waitForPredicate(active, timeout: 10, context: "active presenter for audio import")
    let presenter = try XCTUnwrap(TextImportPlugin.activePresenter())
    let plugin = TextImportPlugin()
    plugin.reader.audioTextEnabled = { true }
    var presented: UIDocumentPickerViewController?
    var presentationController: UIPresentationController?
    plugin.presentPicker = { selectedPresenter, picker, completion in
      XCTAssertTrue(selectedPresenter === presenter)
      presented = picker
      let controller = UIPresentationController(
        presentedViewController: picker,
        presenting: selectedPresenter
      )
      presentationController = controller
      completion(controller)
    }
    plugin.pickerIsPresented = { $0 === presented }
    plugin.dismissPicker = { _ in }
    let completed = expectation(description: "on-device audio transcription")
    var response: Any?
    plugin.handle(
      FlutterMethodCall(
        methodName: "openAudioText",
        arguments: [
          "maxBytes": 16 * 1024 * 1024,
          "sourceLanguage": "en-US",
          "requestId": "speech-e2e",
          "includeTiming": true,
        ]
      )
    ) { value in
      response = value
      completed.fulfill()
    }
    let picker = try XCTUnwrap(plugin.picker)
    plugin.documentPicker(picker, didPickDocumentsAt: [url])
    wait(for: [completed], timeout: 120)
    XCTAssertNil(presentationController?.delegate)
    XCTAssertNil(plugin.picker)
    let payload = try XCTUnwrap(
      response as? [String: Any],
      "Timed on-device Speech should return its final transcript and segments"
    )
    let transcript = try XCTUnwrap(payload["text"] as? String)
    XCTAssertFalse(
      transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      "On-device Speech should return nonempty final text"
    )
    let segments = try XCTUnwrap(payload["segments"] as? [[String: Any]])
    XCTAssertFalse(segments.isEmpty, "Timed import needs final speech segments")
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
  }

  @MainActor
  func testTextImportImplicitRegistrationScenePickerAndDelegates() throws {
    let configured = ProcessInfo.processInfo.environment["KOTOHA_AX_TIMEOUT_SECONDS"] ?? "10"
    let timeout = try XCTUnwrap(Double(configured))
    let active = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      TextImportPlugin.activePresenter() != nil
    }, object: nil)
    waitForPredicate(active, timeout: timeout, context: "active presenter")
    let presenter = try XCTUnwrap(TextImportPlugin.activePresenter())
    let flutter = try XCTUnwrap(presenter as? FlutterViewController)
    let engine = try XCTUnwrap(flutter.engine)
    let plugin = try XCTUnwrap(engine.valuePublished(byPlugin: "TextImportPlugin") as? TextImportPlugin,
                              "Must be registered by the implicit engine callback")
    let originalReader = plugin.reader
    let originalPresentPicker = plugin.presentPicker
    let originalPickerIsPresented = plugin.pickerIsPresented
    let originalDismissPicker = plugin.dismissPicker
    defer {
      plugin.reader = originalReader
      plugin.presentPicker = originalPresentPicker
      plugin.pickerIsPresented = originalPickerIsPresented
      plugin.dismissPicker = originalDismissPicker
    }
    var reader = TextDocumentReader()
    reader.startScope = { _ in false }
    reader.coordinate = { url, accessor in accessor(url) }
    reader.fileSize = { _ in 3 }
    reader.load = { _, _ in Data([65, 10, 66]) }
    reader.audioTextEnabled = { true }
    plugin.reader = reader
    var simulatedPresentation: UIDocumentPickerViewController?
    var simulatedPresentationController: UIPresentationController?
    plugin.presentPicker = { selectedPresenter, picker, completion in
      XCTAssertTrue(selectedPresenter === presenter)
      simulatedPresentation = picker
      // This is a real UIKit controller object, but not a presented Files scene.
      // The test exercises the production delegate assignment and cleanup without
      // starting DocumentManager; XCUI retains the actual picker/cancel coverage.
      let presentationController = UIPresentationController(presentedViewController: picker,
                                                            presenting: selectedPresenter)
      simulatedPresentationController = presentationController
      completion(presentationController)
    }
    plugin.pickerIsPresented = { $0 === simulatedPresentation }

    // Handler/delegate integration on the implicit engine. Presentation is a
    // narrow seam: picker configuration and active presenter remain real, while
    // no external Files/DocumentManager scene is launched by this unit test.
    // The XCUI regression
    // exercises the real Dart channel and system-picker cancellation as well.
    for outcome in ["cancel", "dismiss", "selection", "oversized", "read-error", "invalid"] {
      if outcome == "read-error" {
        plugin.reader.load = { _, _ in throw CocoaError(.fileReadNoPermission) }
      }
      let arguments = ["maxBytes": outcome == "oversized" ? 2 : 3]
      let completed = expectation(description: outcome)
      var completions = 0
      plugin.handle(FlutterMethodCall(methodName: "open", arguments: arguments)) { value in
        completions += 1
        if outcome == "cancel" || outcome == "dismiss" { XCTAssertNil(value) }
        else if outcome == "selection" {
          let document = value as? [String: Any]
          XCTAssertEqual(document?["name"] as? String, "sample.md")
          XCTAssertEqual((document?["bytes"] as? FlutterStandardTypedData)?.data, Data([65, 10, 66]))
        } else { XCTAssertNotNil(value as? FlutterError) }
        completed.fulfill()
      }
      let picker = try XCTUnwrap(plugin.picker)
      XCTAssertTrue(simulatedPresentation === picker)
      XCTAssertEqual(picker.documentPickerMode, .open) // asCopy:false, not import/copy mode.
      XCTAssertFalse(picker.allowsMultipleSelection)
      XCTAssertEqual(picker.modalPresentationStyle, .formSheet) // iPad-safe sheet; no unanchored popover.
      XCTAssertTrue(picker.delegate === plugin)
      let presentationController = try XCTUnwrap(simulatedPresentationController)
      XCTAssertTrue(presentationController.delegate === plugin,
                    "The plugin must be installed as the actual presentation-controller delegate")
      plugin.handle(FlutterMethodCall(methodName: "open", arguments: arguments)) { value in
        XCTAssertEqual((value as? FlutterError)?.code, "busy")
      }
      if outcome == "cancel" { plugin.documentPickerWasCancelled(picker) }
      else if outcome == "dismiss" {
        plugin.presentationControllerDidDismiss(presentationController)
      } else {
        plugin.documentPicker(picker, didPickDocumentsAt: outcome == "invalid" ? [] : [
          URL(fileURLWithPath: "/synthetic/sample.md")
        ])
      }
      wait(for: [completed], timeout: timeout)
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
      XCTAssertNil(picker.delegate)
      XCTAssertNil(presentationController.delegate,
                   "Completion must clear the same presentation-controller delegate")
      plugin.documentPickerWasCancelled(picker) // Late delegate callback is ignored.
      XCTAssertEqual(completions, 1)
    }

    // Matching audio cancellation settles only the active channel request;
    // a late/stale cancel cannot affect its replacement.
    plugin.dismissPicker = { _ in }
    let audioCompleted = expectation(description: "audio picker cancellation")
    var audioCompletions = 0
    plugin.handle(
      FlutterMethodCall(
        methodName: "openAudioText",
        arguments: [
          "maxBytes": 1024,
          "sourceLanguage": "en-US",
          "requestId": "audio-test-1",
          "includeTiming": false,
        ]
      )
    ) { value in
      audioCompletions += 1
      XCTAssertNil(value)
      audioCompleted.fulfill()
    }
    let audioPicker = try XCTUnwrap(plugin.picker)
    plugin.handle(
      FlutterMethodCall(methodName: "cancelAudioText", arguments: ["requestId": "audio-test-0"])
    ) { XCTAssertNil($0) }
    XCTAssertTrue(plugin.picker === audioPicker, "A stale cancel must not stop a newer request")
    plugin.handle(
      FlutterMethodCall(methodName: "cancelAudioText", arguments: ["requestId": "audio-test-1"])
    ) { XCTAssertNil($0) }
    wait(for: [audioCompleted], timeout: timeout)
    XCTAssertEqual(audioCompletions, 1)
    XCTAssertNil(plugin.picker)

    // A separate plugin/registrar tests engine detach without breaking the hosted
    // engine's live import handler for later tests.
    let registrar = try XCTUnwrap(engine.registrar(forPlugin: "TextImportDetachTest"))
    let detachedPlugin = TextImportPlugin()
    var detachedPresentation: UIDocumentPickerViewController?
    var detachedPresentationController: UIPresentationController?
    var detachedDismissals = 0
    detachedPlugin.presentPicker = { selectedPresenter, picker, completion in
      detachedPresentation = picker
      let presentationController = UIPresentationController(presentedViewController: picker,
                                                            presenting: selectedPresenter)
      detachedPresentationController = presentationController
      completion(presentationController)
    }
    detachedPlugin.pickerIsPresented = { $0 === detachedPresentation }
    detachedPlugin.dismissPicker = { _ in detachedDismissals += 1 }
    var detachCompletions = 0
    detachedPlugin.handle(FlutterMethodCall(methodName: "open", arguments: ["maxBytes": 3])) { value in
      detachCompletions += 1
      XCTAssertEqual((value as? FlutterError)?.code, "detached")
    }
    let detachedPicker = try XCTUnwrap(detachedPlugin.picker)
    XCTAssertTrue(detachedPresentation === detachedPicker)
    let detachedController = try XCTUnwrap(detachedPresentationController)
    XCTAssertTrue(detachedController.delegate === detachedPlugin)
    detachedPlugin.detachFromEngine(for: registrar)
    XCTAssertEqual(detachedDismissals, 1)
    XCTAssertNil(detachedPicker.delegate)
    XCTAssertNil(detachedController.delegate)
    XCTAssertNil(detachedPlugin.picker)
    detachedPlugin.documentPickerWasCancelled(detachedPicker)
    XCTAssertEqual(detachCompletions, 1)
  }

  @MainActor
  func testTextImportPresentationFailureClearsPendingAndDelegates() throws {
    // Injected adapter-state evidence only: no hosted Files scene is presented,
    // no device or document-provider behaviour is claimed, and this does not
    // prove the XCUI gate. The UIKit objects below are real, but presentation is
    // reported as failed by the injected seam, not observed from Files.
    let configured = ProcessInfo.processInfo.environment["KOTOHA_AX_TIMEOUT_SECONDS"] ?? "10"
    let timeout = try XCTUnwrap(Double(configured))
    let active = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      TextImportPlugin.activePresenter() != nil
    }, object: nil)
    waitForPredicate(active, timeout: timeout, context: "active presenter")
    let presenter = try XCTUnwrap(TextImportPlugin.activePresenter())
    let flutter = try XCTUnwrap(presenter as? FlutterViewController)
    let engine = try XCTUnwrap(flutter.engine)
    let plugin = try XCTUnwrap(engine.valuePublished(byPlugin: "TextImportPlugin") as? TextImportPlugin,
                              "Must be registered by the implicit engine callback")
    let originalReader = plugin.reader
    let originalPresentPicker = plugin.presentPicker
    let originalPickerIsPresented = plugin.pickerIsPresented
    let originalDismissPicker = plugin.dismissPicker
    defer {
      plugin.reader = originalReader
      plugin.presentPicker = originalPresentPicker
      plugin.pickerIsPresented = originalPickerIsPresented
      plugin.dismissPicker = originalDismissPicker
    }

    var presentedPickers: [UIDocumentPickerViewController] = []
    var presentedControllers: [UIPresentationController] = []
    plugin.presentPicker = { selectedPresenter, picker, completion in
      XCTAssertTrue(selectedPresenter === presenter)
      presentedPickers.append(picker)
      let presentationController = UIPresentationController(presentedViewController: picker,
                                                            presenting: selectedPresenter)
      presentedControllers.append(presentationController)
      completion(presentationController)
    }
    plugin.pickerIsPresented = { _ in false }

    let first = expectation(description: "first presentation_failed")
    var firstCompletions = 0
    var firstError: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "open", arguments: ["maxBytes": 3])) { value in
      firstCompletions += 1
      firstError = value as? FlutterError
      first.fulfill()
    }
    wait(for: [first], timeout: timeout)
    XCTAssertEqual(firstCompletions, 1)
    XCTAssertEqual(firstError?.code, "presentation_failed")
    XCTAssertEqual(presentedPickers.count, 1)
    XCTAssertEqual(presentedControllers.count, 1)
    let firstPicker = try XCTUnwrap(presentedPickers.first)
    let firstController = try XCTUnwrap(presentedControllers.first)
    XCTAssertNil(firstPicker.delegate, "The picker delegate must not survive the failure")
    XCTAssertNil(firstController.delegate,
                 "The failed branch stops before installing a presentation-controller delegate")
    XCTAssertNil(plugin.picker, "A failed presentation must not leave an active picker")

    // The same injected adapter state drives a second valid open: if the first
    // request stayed pending, this would be rejected as busy instead.
    let second = expectation(description: "second presentation_failed")
    var secondCompletions = 0
    var secondError: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "open", arguments: ["maxBytes": 3])) { value in
      secondCompletions += 1
      secondError = value as? FlutterError
      second.fulfill()
    }
    wait(for: [second], timeout: timeout)
    XCTAssertEqual(secondCompletions, 1)
    XCTAssertEqual(secondError?.code, "presentation_failed")
    XCTAssertEqual(presentedPickers.count, 2)
    XCTAssertEqual(presentedControllers.count, 2)
    let secondPicker = try XCTUnwrap(presentedPickers.last)
    let secondController = try XCTUnwrap(presentedControllers.last)
    XCTAssertFalse(secondPicker === firstPicker)
    XCTAssertNil(secondPicker.delegate)
    XCTAssertNil(secondController.delegate)
    XCTAssertNil(plugin.picker)
  }

  func testBackupReaderAcceptsAnyNameAndEnforcesMaxBytes() throws {
    // Synthetic local reads only; no provider grant or Files UI is involved.
    let bytes = Data("KOTOHA-BACKUP fixture bytes".utf8)
    let suffixed = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".kotoha-backup")
    let extensionless = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    defer {
      try? FileManager.default.removeItem(at: suffixed)
      try? FileManager.default.removeItem(at: extensionless)
    }
    try bytes.write(to: suffixed)
    try bytes.write(to: extensionless)
    for url in [suffixed, extensionless] {
      let result = try TextDocumentReader().readBackup(url)
      XCTAssertEqual(result["name"] as? String, url.lastPathComponent)
      XCTAssertEqual((result["bytes"] as? FlutterStandardTypedData)?.data, bytes)
      // The text entry point keeps its suffix gate for the same files.
      XCTAssertThrowsError(try TextDocumentReader().read(url))
    }
    XCTAssertThrowsError(try TextDocumentReader().readBackup(suffixed, maxBytes: bytes.count - 1))
    XCTAssertThrowsError(try TextDocumentReader().readBackup(suffixed, maxBytes: 0))
    let exact = try TextDocumentReader().readBackup(suffixed, maxBytes: bytes.count)
    XCTAssertEqual((exact["bytes"] as? FlutterStandardTypedData)?.data, bytes)
  }

  func testBackupOpenRejectsMissingOrInvalidLimit() {
    let plugin = TextImportPlugin()
    let arguments: [Any?] = [nil, "not a map", [:], ["maxBytes": "8"], ["maxBytes": 8.5],
                             ["maxBytes": true], ["maxBytes": 0], ["maxBytes": 16 * 1024 * 1024 + 1]]
    for value in arguments {
      var completions = 0
      plugin.handle(FlutterMethodCall(methodName: "openBackup", arguments: value)) { result in
        completions += 1
        XCTAssertEqual((result as? FlutterError)?.code, "invalid_limit")
      }
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
    }
  }

  @MainActor
  func testBackupOpenPickedFixtureAndCancel() throws {
    // Injected presenter/picker boundaries only: no Files scene is presented.
    // The picked fixture is a synthetic local file, not a provider document.
    let configured = ProcessInfo.processInfo.environment["KOTOHA_AX_TIMEOUT_SECONDS"] ?? "10"
    let timeout = try XCTUnwrap(Double(configured))
    let active = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      TextImportPlugin.activePresenter() != nil
    }, object: nil)
    waitForPredicate(active, timeout: timeout, context: "active presenter")
    let presenter = try XCTUnwrap(TextImportPlugin.activePresenter())
    let flutter = try XCTUnwrap(presenter as? FlutterViewController)
    let engine = try XCTUnwrap(flutter.engine)
    let plugin = try XCTUnwrap(engine.valuePublished(byPlugin: "TextImportPlugin") as? TextImportPlugin,
                              "Must be registered by the implicit engine callback")
    let originalPresentPicker = plugin.presentPicker
    let originalPickerIsPresented = plugin.pickerIsPresented
    defer {
      plugin.presentPicker = originalPresentPicker
      plugin.pickerIsPresented = originalPickerIsPresented
    }
    let fixture = Data("KOTOHA-BACKUP picked fixture".utf8)
    let local = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString + ".kotoha-backup")
    defer { try? FileManager.default.removeItem(at: local) }
    try fixture.write(to: local)
    var simulatedPresentation: UIDocumentPickerViewController?
    plugin.presentPicker = { selectedPresenter, picker, completion in
      XCTAssertTrue(selectedPresenter === presenter)
      simulatedPresentation = picker
      let presentationController = UIPresentationController(presentedViewController: picker,
                                                            presenting: selectedPresenter)
      completion(presentationController)
    }
    plugin.pickerIsPresented = { $0 === simulatedPresentation }

    // Picked fixture resolves to a name/bytes map through the delegate path.
    let picked = expectation(description: "openBackup picked")
    var pickedCompletions = 0
    plugin.handle(FlutterMethodCall(methodName: "openBackup",
                                    arguments: ["maxBytes": 16 * 1024 * 1024])) { value in
      pickedCompletions += 1
      let document = value as? [String: Any]
      XCTAssertEqual(document?["name"] as? String, local.lastPathComponent)
      XCTAssertEqual((document?["bytes"] as? FlutterStandardTypedData)?.data, fixture)
      picked.fulfill()
    }
    let picker = try XCTUnwrap(plugin.picker)
    XCTAssertEqual(picker.documentPickerMode, .open)
    plugin.documentPicker(picker, didPickDocumentsAt: [local])
    wait(for: [picked], timeout: timeout)
    XCTAssertEqual(pickedCompletions, 1)
    XCTAssertNil(plugin.picker)

    // Cancel resolves to nil, like the text-open cancel path.
    simulatedPresentation = nil
    let cancelled = expectation(description: "openBackup cancelled")
    var cancelledCompletions = 0
    plugin.handle(FlutterMethodCall(methodName: "openBackup",
                                    arguments: ["maxBytes": 16 * 1024 * 1024])) { value in
      cancelledCompletions += 1
      XCTAssertNil(value)
      cancelled.fulfill()
    }
    let cancelPicker = try XCTUnwrap(plugin.picker)
    plugin.documentPickerWasCancelled(cancelPicker)
    wait(for: [cancelled], timeout: timeout)
    XCTAssertEqual(cancelledCompletions, 1)
    XCTAssertNil(plugin.picker)
  }

  @MainActor
  func testBackupCreatePickedAndCancelRemoveTempFile() throws {
    // Injected presenter/picker boundaries only: no Files scene is presented.
    // The export source is a synthetic temp file written by the plugin.
    let configured = ProcessInfo.processInfo.environment["KOTOHA_AX_TIMEOUT_SECONDS"] ?? "10"
    let timeout = try XCTUnwrap(Double(configured))
    let active = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      TextImportPlugin.activePresenter() != nil
    }, object: nil)
    waitForPredicate(active, timeout: timeout, context: "active presenter")
    let presenter = try XCTUnwrap(TextImportPlugin.activePresenter())
    let flutter = try XCTUnwrap(presenter as? FlutterViewController)
    let engine = try XCTUnwrap(flutter.engine)
    let plugin = try XCTUnwrap(engine.valuePublished(byPlugin: "TextImportPlugin") as? TextImportPlugin,
                              "Must be registered by the implicit engine callback")
    let originalPresentPicker = plugin.presentPicker
    let originalPickerIsPresented = plugin.pickerIsPresented
    defer {
      plugin.presentPicker = originalPresentPicker
      plugin.pickerIsPresented = originalPickerIsPresented
    }
    var simulatedPresentation: UIDocumentPickerViewController?
    plugin.presentPicker = { selectedPresenter, picker, completion in
      XCTAssertTrue(selectedPresenter === presenter)
      simulatedPresentation = picker
      let presentationController = UIPresentationController(presentedViewController: picker,
                                                            presenting: selectedPresenter)
      completion(presentationController)
    }
    plugin.pickerIsPresented = { $0 === simulatedPresentation }

    func createArguments(name: String, bytes: Data) -> [String: Any] {
      ["name": name, "bytes": FlutterStandardTypedData(bytes: bytes)]
    }

    // Picked export resolves to the suggested name and removes the staging
    // temp file. This simulates the system picker asCopy step at the injected
    // boundary (no Files scene is presented): the staging file is copied to a
    // distinct destination before the pick is delivered.
    let sealed = Data([75, 79, 84, 79])
    let exportName = UUID().uuidString + ".kotoha-backup"
    let exportTemp = FileManager.default.temporaryDirectory.appendingPathComponent(exportName)
    defer { try? FileManager.default.removeItem(at: exportTemp) }
    let destinationDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: destinationDir) }
    let picked = expectation(description: "createBackup picked")
    var pickedCompletions = 0
    plugin.handle(FlutterMethodCall(methodName: "createBackup",
                                    arguments: createArguments(name: exportName,
                                                               bytes: sealed))) { value in
      pickedCompletions += 1
      XCTAssertEqual((value as? [String: Any])?["name"] as? String, exportName)
      picked.fulfill()
    }
    let picker = try XCTUnwrap(plugin.picker)
    XCTAssertTrue(FileManager.default.fileExists(atPath: exportTemp.path))
    try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
    let destinationURL = destinationDir.appendingPathComponent(exportName)
    try FileManager.default.copyItem(at: exportTemp, to: destinationURL)
    plugin.documentPicker(picker, didPickDocumentsAt: [destinationURL])
    wait(for: [picked], timeout: timeout)
    XCTAssertEqual(pickedCompletions, 1)
    XCTAssertNil(plugin.picker)
    XCTAssertFalse(FileManager.default.fileExists(atPath: exportTemp.path),
                   "The export temp file must not survive completion")
    XCTAssertTrue(FileManager.default.fileExists(atPath: destinationURL.path),
                  "Cleanup must not touch the destination copy")
    XCTAssertEqual(try Data(contentsOf: destinationURL), sealed)

    // Composed readback: the destination copy restores through openBackup at
    // the same injected boundary (simulated picker; no Files scene).
    simulatedPresentation = nil
    let restored = expectation(description: "openBackup restored")
    var restoredCompletions = 0
    plugin.handle(FlutterMethodCall(methodName: "openBackup",
                                    arguments: ["maxBytes": 16 * 1024 * 1024])) { value in
      restoredCompletions += 1
      let document = value as? [String: Any]
      XCTAssertEqual(document?["name"] as? String, exportName)
      XCTAssertEqual((document?["bytes"] as? FlutterStandardTypedData)?.data, sealed)
      restored.fulfill()
    }
    let restorePicker = try XCTUnwrap(plugin.picker)
    XCTAssertEqual(restorePicker.documentPickerMode, .open)
    plugin.documentPicker(restorePicker, didPickDocumentsAt: [destinationURL])
    wait(for: [restored], timeout: timeout)
    XCTAssertEqual(restoredCompletions, 1)
    XCTAssertNil(plugin.picker)

    // Cancel resolves to nil and still removes the temp file.
    simulatedPresentation = nil
    let cancelName = UUID().uuidString + ".kotoha-backup"
    let cancelTemp = FileManager.default.temporaryDirectory.appendingPathComponent(cancelName)
    defer { try? FileManager.default.removeItem(at: cancelTemp) }
    let cancelled = expectation(description: "createBackup cancelled")
    var cancelledCompletions = 0
    plugin.handle(FlutterMethodCall(methodName: "createBackup",
                                    arguments: createArguments(name: cancelName,
                                                               bytes: Data([1, 2, 3])))) { value in
      cancelledCompletions += 1
      XCTAssertNil(value)
      cancelled.fulfill()
    }
    let cancelPicker = try XCTUnwrap(plugin.picker)
    XCTAssertTrue(FileManager.default.fileExists(atPath: cancelTemp.path))
    plugin.documentPickerWasCancelled(cancelPicker)
    wait(for: [cancelled], timeout: timeout)
    XCTAssertEqual(cancelledCompletions, 1)
    XCTAssertNil(plugin.picker)
    XCTAssertFalse(FileManager.default.fileExists(atPath: cancelTemp.path),
                   "The export temp file must not survive cancellation")
  }

  @MainActor
  func testBackupCreateRejectsInvalidArguments() throws {
    let plugin = TextImportPlugin()
    let invalid: [[String: Any]] = [
      ["name": "", "bytes": FlutterStandardTypedData(bytes: Data([1]))],
      ["name": "workspace.kotoha-backup"],
      ["name": "workspace.kotoha-backup",
       "bytes": FlutterStandardTypedData(bytes: Data())],
      ["name": "sub/dir.kotoha-backup",
       "bytes": FlutterStandardTypedData(bytes: Data([1]))],
      ["name": "sub\\dir.kotoha-backup",
       "bytes": FlutterStandardTypedData(bytes: Data([1]))],
      ["name": "workspace.kotoha-backup", "bytes": "not-bytes"],
    ]
    for arguments in invalid {
      var completions = 0
      plugin.handle(FlutterMethodCall(methodName: "createBackup", arguments: arguments)) { result in
        completions += 1
        XCTAssertEqual((result as? FlutterError)?.code, "invalid_limit")
      }
      XCTAssertEqual(completions, 1)
      XCTAssertNil(plugin.picker)
    }
  }
}

final class AppleVisionProbeTests: XCTestCase {
  func testSyntheticTextRecognition() {
    guard #available(iOS 15.0, *) else {
      print("KotohaAppleVisionProbe {\"status\":\"api-unavailable\"}")
      return
    }
    let result = AppleVisionProbe.run()
    let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    print("KotohaAppleVisionProbe " +
      (data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"status\":\"report-encoding-failed\"}"))
  }
}
