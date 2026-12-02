import Foundation

public struct Monitor: Identifiable, Hashable, Sendable {
  public let nsScreenName: String
  public var workspaces: [Workspace]
  public var focusedWorkspaceId: String?

  public var id: String { nsScreenName }

  public init(nsScreenName: String, workspaces: [Workspace], focusedWorkspaceId: String? = nil) {
    self.nsScreenName = nsScreenName
    self.workspaces = workspaces
    self.focusedWorkspaceId = focusedWorkspaceId
  }
}
