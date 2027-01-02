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
