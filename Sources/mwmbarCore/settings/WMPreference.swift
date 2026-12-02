import Combine
import Foundation

public enum WMKind: String, CaseIterable, Identifiable {
  case aerospace
  case none
  public var id: String { rawValue }
}

@MainActor
public final class WMPreference: ObservableObject {
  private static let key = "wm.kind"

  @Published public var kind: WMKind {
    didSet { UserDefaults.standard.set(kind.rawValue, forKey: Self.key) }
  }

  public init() {
    UserDefaults.standard.register(defaults: [Self.key: WMKind.none.rawValue])
    let raw = UserDefaults.standard.string(forKey: Self.key) ?? WMKind.none.rawValue
    self.kind = WMKind(rawValue: raw) ?? .none
  }
}
