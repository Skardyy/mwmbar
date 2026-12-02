import Atomics
import Foundation
import Observation

enum LanDeviceSource: Sendable {
  case mdns
  case arp
}

struct LanDevice: Identifiable, Hashable, Sendable {
  let ip: String
  let hostname: String?
  let mac: String?
  let services: [String]
  let interfaceName: String?
  let source: LanDeviceSource
  var id: String { ip }
}

enum LinkKind: Sendable {
  case wifi
  case wired
  case vpn
  case unknown

  var icon: String {
    switch self {
    case .wifi: return "wifi"
    case .wired: return "cable.connector"
    case .vpn: return "lock.shield.fill"
    case .unknown: return "network.slash"
    }
  }
}

struct NetworkSnapshot: Sendable {
  var linkKind: LinkKind = .unknown
  var linkName: String?
  var signalBars: Int?
  var localIP: String?
  var publicIP: String?
  var vpnActive: Bool = false
  var lan: [LanDevice] = []
  var lastScanned: Date?
  var scanning: Bool = false
  var interfaces: [InterfaceInfo] = []
  var ports: [PortInfo] = []
}

@MainActor
@Observable
final class NetworkGeneration {
  var tick: UInt64 = 0
}

private final class NetworkSnapshotBox: AtomicReference, @unchecked Sendable {
  let value: NetworkSnapshot
  init(_ value: NetworkSnapshot) { self.value = value }
}

final class NetworkStore: @unchecked Sendable {
  let generation: NetworkGeneration
  private let snapshotRef: ManagedAtomic<NetworkSnapshotBox>

  @MainActor init() {
    self.generation = NetworkGeneration()
    self.snapshotRef = ManagedAtomic<NetworkSnapshotBox>(NetworkSnapshotBox(NetworkSnapshot()))
  }

  @MainActor func snapshot() -> NetworkSnapshot {
    snapshotRef.load(ordering: .acquiring).value
  }

  func commit(_ snap: NetworkSnapshot) {
    snapshotRef.store(NetworkSnapshotBox(snap), ordering: .releasing)
    let gen = generation
    Task { @MainActor in gen.tick &+= 1 }
  }

  /// read, apply, commit. callers must serialize to avoid lost writes.
  func patch(_ apply: (inout NetworkSnapshot) -> Void) {
    var snap = snapshotRef.load(ordering: .acquiring).value
    apply(&snap)
    commit(snap)
  }
}

final class NetworkRefresher: @unchecked Sendable {
  private let store: NetworkStore
  private let sampler: NetworkSampler
  private let queue = DispatchQueue(label: "mwmbar.network", qos: .utility)
  private let summaryInterval: TimeInterval
  private let fastInterval: TimeInterval

  // interfaces/ports are plain local syscalls + one lsof fork, cheap enough
  // to poll fast while the tab showing them is actually open. the public ip
  // lookup is a real network round trip, so it stays on the slower timer.
  init(
    store: NetworkStore, sampler: NetworkSampler, summaryInterval: TimeInterval = 15.0,
    fastInterval: TimeInterval = 2.0
  ) {
    self.store = store
    self.sampler = sampler
    self.summaryInterval = summaryInterval
    self.fastInterval = fastInterval
    self.coordinator = ScanCoordinator(store: store)
  }

  private var summaryTimer: DispatchSourceTimer?
  private var fastTimer: DispatchSourceTimer?

  func start() {
    stop()
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now(), repeating: summaryInterval)
    t.setEventHandler { [weak self] in self?.refreshSummary() }
    t.resume()
    summaryTimer = t

    let f = DispatchSource.makeTimerSource(queue: queue)
    f.schedule(deadline: .now(), repeating: fastInterval)
    f.setEventHandler { [weak self] in self?.refreshFast() }
    f.resume()
    fastTimer = f
  }

  func stop() {
    summaryTimer?.cancel()
    summaryTimer = nil
    fastTimer?.cancel()
    fastTimer = nil
  }

  private var mdnsListener: MdnsListener?
  private var arpTimer: DispatchSourceTimer?
  // lives for the whole app run, not per scan session, so devices already
  // found stay visible the instant the network tab is reopened instead of
  // the list being wiped and rebuilt from nothing every time.
  private let coordinator: ScanCoordinator

  func startScan() {
    stopScan()
    store.patch { snap in snap.scanning = true }
    let mdns = MdnsListener()
    mdns.start(
      onRecord: { [coordinator] rec in coordinator.onMdns(rec) },
      onRemoval: { [coordinator] removal in coordinator.onMdnsRemoved(removal) })
    mdnsListener = mdns

    // the arp cache is a passive, already-resolved table the os maintains
    // on its own; this never sends a single packet, it just polls whatever
    // is already there.
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now(), repeating: 5.0)
    t.setEventHandler { [coordinator] in
      coordinator.onArpSnapshot(ArpCacheReader.read())
    }
    t.resume()
    arpTimer = t
  }

  func stopScan() {
    mdnsListener?.stop()
    mdnsListener = nil
    arpTimer?.cancel()
    arpTimer = nil
    store.patch { snap in
      snap.scanning = false
      snap.lastScanned = Date()
    }
  }

  func sweepSsh(cidr: String) async -> [SshBannerResult] {
    await SshSweep.sweep(cidr: cidr)
  }

  private func refreshSummary() {
    let s = sampler.summary()
    store.patch { snap in
      snap.linkKind = s.linkKind
      snap.linkName = s.linkName
      snap.signalBars = s.signalBars
      snap.localIP = s.localIP
      snap.vpnActive = s.vpnActive
    }
    // public ip is a network round trip; launch it async so the timer
    // tick returns immediately and the summary commit above is not
    // blocked on a remote http call.
    let sampler = self.sampler
    let store = self.store
    Task.detached {
      let ip = await sampler.publicIP()
      store.patch { snap in snap.publicIP = ip }
    }
  }

  private func refreshFast() {
    let ifaces = sampler.allInterfaces()
    let ports = PortSampler.sample()
    store.patch { snap in
      snap.interfaces = ifaces
      snap.ports = ports
    }
  }
}

/// serial queue so concurrent mdns callbacks never race on byIp.
private final class ScanCoordinator: @unchecked Sendable {
  private let store: NetworkStore
  private let serial = DispatchQueue(label: "mwmbar.network.coord")
  private var byIp: [String: LanDevice] = [:]

  init(store: NetworkStore) {
    self.store = store
  }

  func onMdns(_ rec: MdnsRecord) {
    serial.async { [self] in
      let existing = byIp[rec.ip]
      let host = existing?.hostname ?? rec.hostname
      var services = Set(existing?.services ?? [])
      services.insert(rec.serviceType)
      byIp[rec.ip] = LanDevice(
        ip: rec.ip,
        hostname: host,
        mac: existing?.mac,
        services: services.sorted(),
        interfaceName: existing?.interfaceName ?? rec.interfaceName,
        source: .mdns)
      publish()
    }
  }

  // dns_sd reports a removal the same live way it reports an add; the
  // service that announced that ip is retracted, and if nothing else is
  // still announcing it and arp never resolved a mac for it either, the
  // row itself goes away rather than lingering with an empty service list.
  func onMdnsRemoved(_ removal: MdnsRemoval) {
    serial.async { [self] in
      guard let existing = byIp[removal.ip] else { return }
      let services = existing.services.filter { $0 != removal.serviceType }
      if services.isEmpty, existing.mac == nil {
        byIp.removeValue(forKey: removal.ip)
      } else {
        byIp[removal.ip] = LanDevice(
          ip: existing.ip, hostname: existing.hostname, mac: existing.mac,
          services: services, interfaceName: existing.interfaceName, source: existing.source)
      }
      publish()
    }
  }

  // the os's own arp cache is the live source of truth for this data: an
  // entry present here backfills the mac on an mdns device or appears as
  // its own arp sourced row, and an entry no longer present is removed
  // (or has its backfilled mac cleared) rather than staying forever.
  func onArpSnapshot(_ entries: [ArpEntry]) {
    serial.async { [self] in
      var byIpAddr: [String: ArpEntry] = [:]
      for entry in entries { byIpAddr[entry.ip] = entry }

      var changed = false
      for (ip, device) in byIp {
        guard let current = byIpAddr[ip] else {
          switch device.source {
          case .arp:
            byIp.removeValue(forKey: ip)
            changed = true
          case .mdns:
            if device.mac != nil {
              byIp[ip] = LanDevice(
                ip: device.ip, hostname: device.hostname, mac: nil,
                services: device.services, interfaceName: device.interfaceName,
                source: device.source)
              changed = true
            }
          }
          continue
        }
        if device.mac == nil {
          byIp[ip] = LanDevice(
            ip: device.ip, hostname: device.hostname, mac: current.mac,
            services: device.services, interfaceName: device.interfaceName,
            source: device.source)
          changed = true
        }
      }

      for entry in entries where byIp[entry.ip] == nil {
        // an unresolved mac (vendor not in the ieee registry, e.g. a
        // randomized phone/laptop address) has nothing worth showing - an
        // ip with no name and no interface is just noise.
        guard let vendor = OuiLookup.vendor(for: entry.mac) else { continue }
        byIp[entry.ip] = LanDevice(
          ip: entry.ip, hostname: vendor, mac: entry.mac, services: [],
          interfaceName: entry.interfaceName, source: .arp)
        changed = true
      }

      if changed { publish() }
    }
  }

  private func publish() {
    let snapshot = byIp.values.sorted { ipOrder($0.ip) < ipOrder($1.ip) }
    store.patch { snap in snap.lan = snapshot }
  }

  private func ipOrder(_ ip: String) -> UInt32 {
    let parts = ip.split(separator: ".").compactMap { UInt32($0) }
    guard parts.count == 4 else { return 0 }
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
  }
}
