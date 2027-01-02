import Foundation

enum TemporaryMediaWorkspaceCleaner {
  private enum Failure: Error {
    case cannotVerifyEntry
  }

  // A direct prefix-plus-UUID match is the ownership boundary; never follow symlinks.
  static func removeAbandonedDirectories(
    in root: URL,
    prefix: String,
    fileManager: FileManager = .default
  ) throws {
    let directories = try fileManager.contentsOfDirectory(
      at: root,
      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
      options: [.skipsHiddenFiles]
    )
    for directory in directories where isOwnedWorkspace(directory.lastPathComponent, prefix: prefix) {
      let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard let isSymbolicLink = values.isSymbolicLink else { throw Failure.cannotVerifyEntry }
      guard !isSymbolicLink else { continue }
      guard let isDirectory = values.isDirectory else { throw Failure.cannotVerifyEntry }
      guard isDirectory else { continue }
      try fileManager.removeItem(at: directory)
    }
  }

  private static func isOwnedWorkspace(_ name: String, prefix: String) -> Bool {
    guard name.hasPrefix(prefix) else { return false }
    let suffix = String(name.dropFirst(prefix.count))
    guard let uuid = UUID(uuidString: suffix) else { return false }
    return uuid.uuidString.caseInsensitiveCompare(suffix) == .orderedSame
  }
}
