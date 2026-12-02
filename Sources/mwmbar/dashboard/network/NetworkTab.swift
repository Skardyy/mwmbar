import AppKit
import Combine
import SwiftUI
import mwmbarCore

// kept as classic ObservableObject (not @Observable) so @StateObject works
// under the CommandLineTools SDK, which ships without the SwiftUIMacros
// plugin that @Observable / @State would need.
@MainActor
final class HoverFlag: ObservableObject {
  @Published var value = false
}

@MainActor
private final class SweepTargetHolder: ObservableObject {
  @Published var value: InterfaceInfo?
}

@MainActor
final class CopiedFlag: ObservableObject {
  @Published var value = false
  private var task: Task<Void, Never>?

  func flash() {
    task?.cancel()
    value = true
    task = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1.5))
      if Task.isCancelled { return }
      self?.value = false
    }
  }
}

enum NetworkSortColumn: Sendable {
  case ip
  case name
  case interfaceName
}

enum NetworkSubTab: String, CaseIterable, Identifiable {
  case interfaces = "Interfaces"
  case mdns = "mDNS"
  case ports = "Ports"
  var id: String { rawValue }
}

struct NetworkTab: View {
  @Bindable var model: DashboardModel
  let store: NetworkStore
  let onKill: (pid_t, Bool) -> Void
  let onSweepSsh: (String) async -> [SshBannerResult]
  @Environment(NetworkGeneration.self) private var generation
  @StateObject private var sweepTarget = SweepTargetHolder()

  var body: some View {
    let _ = generation.tick
    let snap = store.snapshot()
    VStack(spacing: 10) {
      summary(snap: snap)
      Divider()
      subTabPicker
      switch model.networkSubTab {
      case .mdns:
        search
        columnHeader
        lanList(devices: filtered(snap.lan), interfaces: snap.interfaces)
      case .interfaces:
        interfacesList(
          sortedInterfaces(snap.interfaces), defaultName: snap.linkName,
          onSweep: { sweepTarget.value = $0 })
      case .ports:
        portsList(sortedPorts(snap.ports))
      }
    }
    .sheet(item: $sweepTarget.value) { iface in
      SshSweepSheet(interface: iface, onSweep: onSweepSsh)
    }
  }

  // tcp before udp, then by port ascending so clustered dev server ranges
  // (3000, 5173, 8080...) read top to bottom in the order you'd guess them.
  private func sortedPorts(_ ports: [PortInfo]) -> [PortInfo] {
    ports.sorted { a, b in
      if a.proto != b.proto { return a.proto == .tcp }
      return a.port < b.port
    }
  }

  private func portsList(_ ports: [PortInfo]) -> some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(ports) { port in
          PortRow(port: port, onKill: onKill)
        }
      }
    }
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  private var subTabPicker: some View {
    HStack(spacing: 2) {
      ForEach(NetworkSubTab.allCases) { tab in
        FilterChip(
          label: tab.rawValue,
          selected: model.networkSubTab == tab,
          action: { model.networkSubTab = tab })
      }
      Spacer()
    }
    .padding(2)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.primary.opacity(0.04)))
  }

  // active with an ip first (the interfaces actually carrying traffic),
  // then active without one (bridge/virtual interfaces up but idle), then
  // up but not running, then down, loopback always last regardless of
  // state since it is never the thing a user is checking for.
  private static let kindOrder: [InterfaceKind] = [.wifi, .ethernet, .bridge, .vpn, .other]

  private func sortedInterfaces(_ interfaces: [InterfaceInfo]) -> [InterfaceInfo] {
    func tier(_ i: InterfaceInfo) -> Int {
      if i.isLoopback { return 4 }
      if i.isUp && i.isRunning && i.ipv4 != nil { return 0 }
      if i.isUp && i.isRunning { return 1 }
      if i.isUp { return 2 }
      return 3
    }
    func kindRank(_ i: InterfaceInfo) -> Int {
      Self.kindOrder.firstIndex(of: i.kind) ?? Self.kindOrder.count
    }
    return interfaces.sorted { a, b in
      let ta = tier(a)
      let tb = tier(b)
      if ta != tb { return ta < tb }
      let ka = kindRank(a)
      let kb = kindRank(b)
      if ka != kb { return ka < kb }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
  }

  private func interfacesList(
    _ interfaces: [InterfaceInfo], defaultName: String?, onSweep: @escaping (InterfaceInfo) -> Void
  ) -> some View {
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(interfaces) { iface in
          InterfaceRow(
            iface: iface, isDefault: defaultName != nil && iface.name == defaultName,
            onSweep: iface.ipv4 != nil && iface.prefixLength != nil ? { onSweep(iface) } : nil)
        }
      }
    }
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  private func summary(snap: NetworkSnapshot) -> some View {
    HStack(spacing: 8) {
      InfoTile(
        icon: "globe",
        label: "Public IP",
        value: snap.publicIP ?? "-",
        copyable: snap.publicIP)
      InfoTile(
        icon: "lock.shield.fill",
        label: "VPN",
        value: snap.vpnActive ? "Active" : "Off",
        valueTint: snap.vpnActive ? .green : .secondary)
    }
  }

  private var search: some View {
    TextField("Filter by ip / name / service", text: $model.networkSearch)
      .textFieldStyle(.roundedBorder)
  }

  private var columnHeader: some View {
    HStack(spacing: 4) {
      NetworkSortHeader(
        label: "NIC", column: .interfaceName, model: model, width: 70, alignment: .leading)
      NetworkSortHeader(
        label: "IP", column: .ip, model: model, width: 120, alignment: .leading)
      NetworkSortHeader(
        label: "Name / services", column: .name, model: model, alignment: .leading
      )
      .frame(maxWidth: .infinity)
    }
    .padding(.horizontal, 4)
  }

  private func lanList(devices: [LanDevice], interfaces: [InterfaceInfo]) -> some View {
    let kindByName = Dictionary(
      uniqueKeysWithValues: interfaces.map { ($0.name, $0.kind) })
    return ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(devices) { d in
          LanRow(device: d, kind: d.interfaceName.flatMap { kindByName[$0] })
        }
      }
    }
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  private func filtered(_ devices: [LanDevice]) -> [LanDevice] {
    let query = model.networkSearch
    let base =
      query.isEmpty
      ? devices
      : devices.filter { d in
        if FuzzyMatch.matches(d.ip, query: query) { return true }
        if let host = d.hostname, FuzzyMatch.matches(host, query: query) { return true }
        return d.services.contains { FuzzyMatch.matches($0, query: query) }
      }
    let sorted: [LanDevice]
    switch model.networkSortColumn {
    case .ip:
      sorted = base.sorted { ipOrder($0.ip) < ipOrder($1.ip) }
    case .name:
      sorted = base.sorted {
        ($0.hostname ?? "").localizedCompare($1.hostname ?? "") == .orderedAscending
      }
    case .interfaceName:
      sorted = base.sorted {
        ($0.interfaceName ?? "").localizedStandardCompare($1.interfaceName ?? "")
          == .orderedAscending
      }
    }
    return model.networkSortAsc ? sorted : sorted.reversed()
  }

  private func ipOrder(_ ip: String) -> UInt32 {
    let parts = ip.split(separator: ".").compactMap { UInt32($0) }
    guard parts.count == 4 else { return 0 }
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
  }
}

private struct NetworkSortHeader: View {
  let label: String
  let column: NetworkSortColumn
  @Bindable var model: DashboardModel
  var width: CGFloat?
  var alignment: HorizontalAlignment = .leading
  @StateObject private var hover = HoverFlag()

  var body: some View {
    Button {
      model.toggleNetworkSort(column)
    } label: {
      HStack(spacing: 3) {
        if alignment == .trailing { Spacer(minLength: 0) }
        Text(label)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(active ? Color.primary : .secondary)
        Image(systemName: model.networkSortAsc ? "chevron.up" : "chevron.down")
          .font(.system(size: 8, weight: .bold))
          .foregroundStyle(.secondary)
          .opacity(active ? 1 : 0)
        if alignment == .leading { Spacer(minLength: 0) }
      }
      .padding(.vertical, 4)
      .padding(.horizontal, 6)
      .contentShape(Rectangle())
      .background(
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.08) : .clear))
    }
    .buttonStyle(.plain)
    .onHover { hover.value = $0 }
    .modifier(OptionalWidth(width: width))
  }

  private var active: Bool { model.networkSortColumn == column }
}

private struct OptionalWidth: ViewModifier {
  let width: CGFloat?
  func body(content: Content) -> some View {
    if let width { content.frame(width: width) } else { content }
  }
}

private struct InfoTile: View {
  let icon: String
  let label: String
  let value: String
  var valueTint: Color = .primary
  var copyable: String?
  @StateObject private var hover = HoverFlag()
  @StateObject private var copied = CopiedFlag()

  var body: some View {
    let content = VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: icon)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
        Text(label.uppercased())
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
          .tracking(0.4)
        Spacer(minLength: 0)
      }
      HStack(spacing: 4) {
        Text(copied.value ? "copied" : value)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(copied.value ? .green : valueTint)
          .lineLimit(1).truncationMode(.middle)
      }
    }
    .padding(.vertical, 8)
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(fill)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
    )
    .animation(.easeOut(duration: 0.15), value: copied.value)
    .animation(.easeOut(duration: 0.1), value: hover.value)
    .onHover { hover.value = $0 }

    if let copyable = copyable {
      Button {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(copyable, forType: .string)
        copied.flash()
      } label: {
        content
      }
      .buttonStyle(.plain)
      .help("Click to copy")
    } else {
      content
    }
  }

  private var fill: Color {
    if copyable != nil, hover.value {
      return Color.primary.opacity(0.1)
    }
    return Color.primary.opacity(0.05)
  }
}

private struct SignalBars: View {
  let level: Int

  var body: some View {
    HStack(spacing: 1.5) {
      ForEach(1...4, id: \.self) { i in
        RoundedRectangle(cornerRadius: 1, style: .continuous)
          .fill(i <= level ? Color.primary : Color.secondary.opacity(0.25))
          .frame(width: 3, height: CGFloat(3 + i * 2))
      }
    }
    .frame(height: 12)
  }
}
