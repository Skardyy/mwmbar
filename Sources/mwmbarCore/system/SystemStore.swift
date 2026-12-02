import Foundation
import Observation

public struct SystemLoad: Equatable, Sendable {
  public var cpuBusy: Double = 0
  public var memUsedBytes: UInt64 = 0
  public var memTotalBytes: UInt64 = 1
  public var diskUsedBytes: UInt64 = 0
  public var diskTotalBytes: UInt64 = 1
  public var coreCount: Int = 1
  public var memUsedFraction: Double { Double(memUsedBytes) / Double(memTotalBytes) }
  public var diskUsedFraction: Double { Double(diskUsedBytes) / Double(diskTotalBytes) }

  public init(
    cpuBusy: Double = 0, memUsedBytes: UInt64 = 0, memTotalBytes: UInt64 = 1,
    diskUsedBytes: UInt64 = 0, diskTotalBytes: UInt64 = 1, coreCount: Int = 1
  ) {
    self.cpuBusy = cpuBusy
    self.memUsedBytes = memUsedBytes
    self.memTotalBytes = memTotalBytes
    self.diskUsedBytes = diskUsedBytes
    self.diskTotalBytes = diskTotalBytes
    self.coreCount = coreCount
  }
}

/// immutable sample snapshot; written off main, read on main.
public struct SystemSnapshot: Sendable {
  public var load: SystemLoad = SystemLoad()
  public var procs: [ProcInfo] = []

  public init(load: SystemLoad = SystemLoad(), procs: [ProcInfo] = []) {
    self.load = load
    self.procs = procs
  }
}

public enum SystemTag: Sendable {}
public typealias SystemGeneration = Generation<SystemTag>
public typealias SystemStore = SnapshotStore<SystemTag, SystemSnapshot>

extension SnapshotStore where Tag == SystemTag, Snapshot == SystemSnapshot {
  @MainActor public convenience init() { self.init(initial: SystemSnapshot()) }
}
