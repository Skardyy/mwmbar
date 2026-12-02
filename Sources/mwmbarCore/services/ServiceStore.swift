import Foundation
import Observation

public struct ServiceSnapshot: Sendable {
  public var services: [ServiceInfo] = []
}

public enum ServiceAction: Sendable {
  case enable(String, String)
  case disable(String)
  case start(String)
  case stop(String)
  case restart(String)
}

public enum ServiceTag: Sendable {}
public typealias ServiceGeneration = Generation<ServiceTag>
public typealias ServiceStore = SnapshotStore<ServiceTag, ServiceSnapshot>

extension SnapshotStore where Tag == ServiceTag, Snapshot == ServiceSnapshot {
  @MainActor public convenience init() { self.init(initial: ServiceSnapshot()) }
}

/// background timer; owner controls start / stop.
public final class ServiceRefresher: @unchecked Sendable {
  private let store: ServiceStore
  private let sampler: ServiceSampler
  private let queue = DispatchQueue(label: "mwmbar.services", qos: .utility)
  private let interval: TimeInterval
  private var timer: DispatchSourceTimer?

  public init(store: ServiceStore, sampler: ServiceSampler, interval: TimeInterval = 5.0) {
    self.store = store
    self.sampler = sampler
    self.interval = interval
  }

  public func start() {
    stop()
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now(), repeating: interval)
    t.setEventHandler { [weak self] in self?.refreshOnce() }
    t.resume()
    timer = t
  }

  public func stop() {
    timer?.cancel()
    timer = nil
  }

  /// forces an immediate refresh outside the periodic cadence.
  public func kick() {
    queue.async { [weak self] in self?.refreshOnce() }
  }

  private func refreshOnce() {
    let items = sampler.list()
    store.commit(ServiceSnapshot(services: items))
  }
}
