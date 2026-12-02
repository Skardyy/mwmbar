import AppKit
import SwiftUI
import mwmbarCore

extension WMKind {
  var label: String {
    switch self {
    case .aerospace: return "Aerospace"
    case .none: return "None"
    }
  }
}

struct SettingsTab: View {
  @ObservedObject var caffeine: CaffeineController
  @ObservedObject var peekPref: PeekPreference
  @ObservedObject var wmPref: WMPreference
  @ObservedObject var updater: UpdateController
  let onResampleWallpaper: () -> Void
  let onSwitchWm: (WMKind) -> Void

  private let columns = [
    GridItem(.flexible(), spacing: 10),
    GridItem(.flexible(), spacing: 10),
  ]

  var body: some View {
    ScrollView {
      VStack(spacing: 10) {
        WMPickerCard(kind: wmPref.kind, onSelect: onSwitchWm)
        LazyVGrid(columns: columns, spacing: 10) {
          SettingCard(
            icon: "eye.fill",
            title: "Peek",
            description: "hover a workspace pill to see live window thumbnails",
            isActive: peekPref.enabled,
            activeFill: Color(red: 0.28, green: 0.72, blue: 0.80),
            onToggle: { peekPref.toggle() })
          SettingCard(
            icon: "cup.and.saucer.fill",
            title: "Caffeine",
            description: "prevent system sleep (lid closed still forces clamshell)",
            isActive: caffeine.active,
            activeFill: Color(red: 0.98, green: 0.74, blue: 0.28),
            onToggle: { caffeine.toggle() })
          ActionCard(
            icon: "paintpalette.fill",
            title: "Resample\nwallpaper",
            description: "re-pick the pill accent from the current desktop background",
            actionLabel: "Run",
            activeFill: Color(red: 0.72, green: 0.44, blue: 0.98),
            onRun: onResampleWallpaper)
          UpdateCard(updater: updater)
        }
      }
      .padding(.horizontal, 4)
    }
  }
}

private struct WMPickerCard: View {
  let kind: WMKind
  let onSelect: (WMKind) -> Void
  private let activeFill = Color(red: 0.45, green: 0.65, blue: 0.98)

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "square.grid.3x3.fill")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(activeFill)
          .frame(width: 28, height: 28)
          .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(activeFill.opacity(0.18)))
        VStack(alignment: .leading, spacing: 1) {
          Text("Window manager")
            .font(.system(size: 13, weight: .semibold))
          Text("none hides the bar; dashboard stays")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      }
      HStack(spacing: 6) {
        ForEach(WMKind.allCases) { k in
          Button(
            action: { onSelect(k) },
            label: {
              Text(k.label)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(k == kind ? activeFill.opacity(0.22) : Color.primary.opacity(0.06))
                )
                .foregroundStyle(k == kind ? activeFill : .secondary)
            }
          )
          .buttonStyle(.plain)
          .animation(.easeOut(duration: 0.12), value: kind)
        }
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .fill(.ultraThinMaterial)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
  }
}

@MainActor
private final class CardHover: ObservableObject {
  @Published var value = false
}

private struct ActionCard: View {
  let icon: String
  let title: String
  let description: String
  let actionLabel: String
  let activeFill: Color
  let onRun: () -> Void
  @StateObject private var hover = CardHover()
  @StateObject private var flashed = CardHover()

  var body: some View {
    Button {
      onRun()
      flashed.value = true
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(800))
        flashed.value = false
      }
    } label: {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(activeFill)
            .frame(width: 28, height: 28)
            .background(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(activeFill.opacity(0.18))
            )
          Text(title)
            .font(.system(size: 13, weight: .semibold))
          Spacer(minLength: 0)
          Text(flashed.value ? "Done" : actionLabel)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(flashed.value ? .green : activeFill)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
              Capsule().fill(
                (flashed.value ? Color.green : activeFill).opacity(0.18))
            )
        }
        Text(description)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
      }
      .padding(12)
      .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(.ultraThinMaterial)
      )
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.06) : .clear)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
      )
      .animation(.easeOut(duration: 0.12), value: hover.value)
      .animation(.easeOut(duration: 0.18), value: flashed.value)
    }
    .buttonStyle(.plain)
    .onHover { hover.value = $0 }
  }
}

private struct UpdateCard: View {
  @ObservedObject var updater: UpdateController
  @StateObject private var hover = CardHover()
  private let activeFill = Color(red: 0.35, green: 0.78, blue: 0.55)

  private var actionLabel: String {
    switch updater.status {
    case .idle: return "Check"
    case .checking: return "..."
    case .upToDate: return "Up to date"
    case .available(_, let latest): return "Update to \(latest)"
    case .installing: return "Installing..."
    case .installed: return "Restart to apply"
    case .failed: return "Retry"
    }
  }

  private var description: String {
    switch updater.status {
    case .failed(let reason): return reason
    case .available(let current, let latest):
      return "running \(current), \(latest) is available - click again to install"
    case .installed: return "installed - relaunch mwmbar yourself to run the new build"
    default: return "check brew for a newer mwmbar before installing anything"
    }
  }

  private var tint: Color {
    switch updater.status {
    case .failed: return .red
    case .upToDate, .installed: return .green
    case .available: return .orange
    default: return activeFill
    }
  }

  var body: some View {
    Button {
      if case .available = updater.status {
        updater.install()
      } else {
        updater.check()
      }
    } label: {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(activeFill)
            .frame(width: 28, height: 28)
            .background(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(activeFill.opacity(0.18))
            )
          Text("Update")
            .font(.system(size: 13, weight: .semibold))
          Spacer(minLength: 0)
          Text(actionLabel)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.18)))
        }
        Text(description)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
      }
      .padding(12)
      .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(.ultraThinMaterial)
      )
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.06) : .clear)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
      )
      .animation(.easeOut(duration: 0.12), value: hover.value)
    }
    .buttonStyle(.plain)
    .disabled(updater.status == .checking || updater.status == .installing)
    .onHover { hover.value = $0 }
  }
}

private struct SettingCard: View {
  let icon: String
  let title: String
  let description: String
  let isActive: Bool
  let activeFill: Color
  let onToggle: () -> Void
  @StateObject private var hover = CardHover()

  var body: some View {
    Button(action: onToggle) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isActive ? activeFill : .secondary)
            .frame(width: 28, height: 28)
            .background(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isActive ? activeFill.opacity(0.18) : Color.primary.opacity(0.08))
            )
          Text(title)
            .font(.system(size: 13, weight: .semibold))
          Spacer(minLength: 0)
          Text(isActive ? "On" : "Off")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isActive ? activeFill : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
              Capsule().fill(
                isActive ? activeFill.opacity(0.18) : Color.primary.opacity(0.08))
            )
        }
        Text(description)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
      }
      .padding(12)
      .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(.ultraThinMaterial)
      )
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.06) : .clear)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(
            isActive ? activeFill.opacity(0.4) : Color.primary.opacity(0.1),
            lineWidth: isActive ? 1.2 : 0.5)
      )
      .animation(.easeOut(duration: 0.12), value: hover.value)
      .animation(.easeOut(duration: 0.18), value: isActive)
    }
    .buttonStyle(.plain)
    .onHover { hover.value = $0 }
  }
}
