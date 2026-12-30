import Foundation

@main
struct AppleVisionProbeExecutable {
  static func main() {
    if #available(macOS 12.0, *) {
      let result = AppleVisionProbe.run()
      let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
      print(data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"status\":\"report-encoding-failed\"}")
    } else {
      print("{\"status\":\"api-unavailable\"}")
    }
  }
}
