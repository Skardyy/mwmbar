import Foundation

// fuzzy matcher that makes spaces "*"
public enum FuzzyMatch {
  public static func matches(_ haystack: String, query: String) -> Bool {
    let tokens = query.lowercased().split(separator: " ").map(String.init)
    guard !tokens.isEmpty else { return true }
    let hay = haystack.lowercased()
    var searchStart = hay.startIndex
    for token in tokens {
      guard let range = hay.range(of: token, range: searchStart..<hay.endIndex) else {
        return false
      }
      searchStart = range.upperBound
    }
    return true
  }
}
