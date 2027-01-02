import Foundation

enum AppleRecognitionLanguage {
  static func match(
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
}
