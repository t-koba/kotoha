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
  static func matchingLanguage(
    _ sourceLanguage: String,
    supportedLanguages: [String]
  ) -> String? {
    let requested = sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "_", with: "-")
    guard !requested.isEmpty else { return nil }
    let supported = supportedLanguages.sorted()
    if let exact = supported.first(where: {
      $0.replacingOccurrences(of: "_", with: "-")
        .caseInsensitiveCompare(requested) == .orderedSame
    }) { return exact }
    let base = requested.split(separator: "-").first.map(String.init) ?? ""
    let matches = supported.filter {
      let candidateBase = $0.replacingOccurrences(of: "_", with: "-")
        .split(separator: "-").first.map(String.init) ?? ""
      return !base.isEmpty && candidateBase.caseInsensitiveCompare(base) == .orderedSame
    }
    return matches.count == 1 ? matches.first : nil
  }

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
    guard let language = matchingLanguage(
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
