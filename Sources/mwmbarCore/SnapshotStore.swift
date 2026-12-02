import Atomics
import Foundation
import Observation

private final class AtomicBox<T: Sendable>: AtomicReference, @unchecked Sendable {
  let value: T
  init(_ value: T) { self.value = value }
}

/// lock free swap/load of a value via an atomic pointer to an immutable box.
public struct AtomicSnapshot<Snapshot: Sendable>: Sendable {
  private let ref: ManagedAtomic<AtomicBox<Snapshot>>

  public init(_ initial: Snapshot) {
    self.ref = ManagedAtomic(AtomicBox(initial))
  }

  public func load() -> Snapshot {
    ref.load(ordering: .acquiring).value
  }

  public func store(_ value: Snapshot) {
    ref.store(AtomicBox(value), ordering: .releasing)
  }
}

/// counter bumped on every commit; reading `tick` inside a SwiftUI body
/// subscribes that view to the @Observable change tracker.
@MainActor
@Observable
public final class Generation<Tag> {
  public var tick: UInt64 = 0
  public init() {}
}

/// pairs an AtomicSnapshot with a Generation counter. `Tag` is a phantom
/// type parameter: each domain uses its own uninhabited tag enum so its
/// Generation<Tag> is a distinct concrete type, which SwiftUI's
/// @Environment requires to inject several of these side by side.
public final class SnapshotStore<Tag, Snapshot: Sendable>: @unchecked Sendable {
  public let generation: Generation<Tag>
  private let atomic: AtomicSnapshot<Snapshot>

  @MainActor public init(initial: Snapshot) {
    self.generation = Generation<Tag>()
    self.atomic = AtomicSnapshot(initial)
  }

  @MainActor public func snapshot() -> Snapshot {
    atomic.load()
  }

  public func commit(_ snap: Snapshot) {
    atomic.store(snap)
    let gen = generation
    Task { @MainActor in gen.tick &+= 1 }
  }

  /// callers must serialize calls to this store; concurrent patch calls can
  /// lose a write (read-modify-write is not itself atomic).
  public func patch(_ apply: (inout Snapshot) -> Void) {
    var snap = atomic.load()
    apply(&snap)
    commit(snap)
  }
}
