import Foundation

public struct Window: Identifiable, Hashable, Sendable {
  public let id: String
  public var bundleId: String
  public var name: String
  public var isHidden: Bool

  public init(id: String, bundleId: String, name: String, isHidden: Bool = false) {
    self.id = id
    self.bundleId = bundleId
    self.name = name
    self.isHidden = isHidden
  }
}
