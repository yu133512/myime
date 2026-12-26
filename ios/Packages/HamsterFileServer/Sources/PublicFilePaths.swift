import Darwin
import Foundation

struct PublicFilePaths {
  struct Item {
    fileprivate let components: [String]
    let url: URL
  }

  let root: URL
  private let directoryNames: (String) throws -> [String]

  init(root: URL, directoryNames: @escaping (String) throws -> [String] = {
    try FileManager.default.contentsOfDirectory(atPath: $0)
  }) {
    self.root = root.resolvingSymlinksInPath()
    self.directoryNames = directoryNames
  }

  // HTTP route suffixes start with one slash; selected names are relative.
  func routeSuffix(_ path: String, prefix: String) -> String? {
    guard path == prefix || path.hasPrefix(prefix + "/") else { return nil }
    return String(path.dropFirst(prefix.count))
  }

  func resolve(routePath: String, appending name: String? = nil, allowRoot: Bool = true) -> URL? {
    item(routePath: routePath, appending: name, allowRoot: allowRoot)?.url
  }

  func item(routePath: String, appending name: String? = nil, allowRoot: Bool = true) -> Item? {
    guard routePath.isEmpty || routePath.hasPrefix("/") else { return nil }
    guard var parts = components(String(routePath.dropFirst(routePath.isEmpty ? 0 : 1))) else { return nil }
    if let name {
      guard let relative = components(name), !relative.isEmpty else { return nil }
      parts.append(contentsOf: relative)
    }
    guard allowRoot || !parts.isEmpty else { return nil }
    return resolve(parts)
  }

  func downloadItems(routePath: String, names: String?) -> [Item]? {
    guard let directory = item(routePath: routePath) else { return nil }
    guard let names else { return [directory] }
    let selected = names.components(separatedBy: ",")
    let items = selected.compactMap { item(routePath: routePath, appending: $0) }
    return items.count == selected.count ? items : nil
  }

  func children(of directory: Item) throws -> [Item] {
    guard let parent = resolve(directory.components) else { return [] }
    // The directory listing only supplies names. Build URLs under the checked
    // parent so filesystem aliases never need to be compared as absolute paths.
    return try directoryNames(parent.url.path).compactMap { name in
      guard let url = checkedChild(name, of: parent.url) else { return nil }
      return Item(components: parent.components + [name], url: url)
    }
  }

  func revalidate(_ item: Item) -> URL? {
    resolve(item.components)?.url
  }

  private func components(_ relative: String) -> [String]? {
    // GCDWebServer already decodes the wire values. Also reject encoded boundary
    // syntax in those values without changing the actual names we open.
    var spelling = relative
    while true {
      guard !spelling.hasPrefix("/"), !spelling.contains("\\"),
            !spelling.utf8.contains(0), !spelling.contains("://"),
            !spelling.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
      else { return nil }
      guard let decoded = spelling.removingPercentEncoding, decoded != spelling else { break }
      spelling = decoded
    }
    return relative.split(separator: "/").map(String.init)
  }

  private func resolve(_ parts: [String]) -> Item? {
    var cursor = root
    for part in parts {
      guard let child = checkedChild(part, of: cursor) else { return nil }
      cursor = child
    }
    return Item(components: parts, url: cursor)
  }

  private func checkedChild(_ name: String, of parent: URL) -> URL? {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0)
    else { return nil }
    let child = parent.appendingPathComponent(name)
    var info = stat()
    if lstat(child.path, &info) == 0 {
      // Do not follow links, including a dangling link or a link in a parent
      // of a destination that does not exist yet.
      guard (Int32(info.st_mode) & Int32(S_IFMT)) != Int32(S_IFLNK) else { return nil }
    } else if errno != ENOENT {
      return nil
    }
    return child
  }
}
