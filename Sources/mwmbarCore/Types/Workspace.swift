import Foundation

public struct Workspace: Identifiable, Hashable, Sendable {
  public let id: String
  public var windows: [Window]

  public init(id: String, windows: [Window]) {
    self.id = id
    self.windows = windows
  }
}
