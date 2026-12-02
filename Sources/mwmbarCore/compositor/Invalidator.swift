import CoreGraphics
import Foundation
import Observation
import os.lock

public struct BarSnapshot: Sendable, Equatable {
  public let monitors: [Monitor]
  public let focusedWindowId: String?

  static let empty = BarSnapshot(monitors: [], focusedWindowId: nil)

  var summary: String {
    monitors.map { m in
      let ids = m.workspaces.map {
        "\($0.id)(\($0.windows.map { $0.isHidden ? "\($0.id)*" : $0.id }.joined(separator: ",")))"
      }.joined(separator: ",")
      return "monitor \(m.id) ws=\(m.focusedWorkspaceId ?? "nil") "
        + "win=\(focusedWindowId ?? "nil") \(ids)"
    }.joined(separator: " | ")
  }
}

public enum BarTag: Sendable {}
public typealias BarGeneration = Generation<BarTag>

/// merges wm monitor/s with compositor state off main and holds the
/// atomic snapshot. bumps a main actor generation after every change.
public final class Invalidator: @unchecked Sendable {
  public let generation: BarGeneration
  @MainActor public var onLifecycleChange: (() -> Void)?

  let compositor: Compositor
  private let atomic = AtomicSnapshot<BarSnapshot>(.empty)
  private let state = OSAllocatedUnfairLock(initialState: State())
  private let queue = DispatchQueue(label: "mwmbar.invalidator", qos: .userInteractive)

  private struct State {
    var lastMonitors: [Monitor] = []
    var haveWmSubmission = false
    var workspacePlacement: [String: (monitorId: String, workspaceId: String)] = [:]
    var compositorWindows: [CGWindowID: CompositorWindow] = [:]
    var compositorFocused: CGWindowID?
  }

  @MainActor public init() {
    self.generation = BarGeneration()
    self.compositor = Compositor()
    compositor.onChange = { [weak self] in
      MainActor.assumeIsolated {
        self?.onLifecycleChange?()
        self?.pullCompositorState()
      }
    }
  }

  @MainActor public func start() {
    compositor.start()
    // fetch right away since start is async
    pullCompositorState()
  }

  @MainActor public func stop() {
    Log.bar.info("invalidator stop")
    compositor.stop()
    onLifecycleChange = nil
    state.withLock { s in
      s = State()
    }
    atomic.store(.empty)
    Task { @MainActor in self.generation.tick &+= 1 }
  }

  @MainActor public func snapshot() -> BarSnapshot {
    atomic.load()
  }

  public func wmSubmit(monitors: [Monitor]) {
    queue.async { [weak self] in
      guard let self else { return }
      self.state.withLock { s in
        s.lastMonitors = monitors
        s.haveWmSubmission = true
        for m in monitors {
          for ws in m.workspaces {
            for w in ws.windows {
              s.workspacePlacement[w.id] = (m.id, ws.id)
            }
          }
        }
      }
      self.rebuildSnapshot()
    }
  }

  @MainActor public func unhideWindow(id: String) {
    guard let wid = CGWindowID(id) else { return }
    compositor.unhide(wid: wid)
  }

  @MainActor public func closeWindow(id: String) {
    guard let wid = CGWindowID(id) else { return }
    compositor.close(wid: wid)
  }

  @MainActor private func pullCompositorState() {
    let windows = compositor.windows
    let focus = compositor.focusedWid
    queue.async { [weak self] in
      guard let self else { return }
      self.state.withLock { s in
        s.compositorWindows = windows
        s.compositorFocused = focus
      }
      self.rebuildSnapshot()
    }
  }

  private func rebuildSnapshot() {
    let s = state.withLock { $0 }
    guard s.haveWmSubmission else { return }

    // distrust the wm, compositor didn't saw the window die, yet wm dropped it
    // simply collect the "orphans" so they later be added back regardless of what the wm said
    let wmReportedWids = Set(
      s.lastMonitors.flatMap {
        $0.workspaces.flatMap { $0.windows.compactMap { CGWindowID($0.id) } }
      })
    var orphansByWs: [String: [Window]] = [:]
    for (wid, info) in s.compositorWindows where !wmReportedWids.contains(wid) {
      let sid = String(wid)
      guard let place = s.workspacePlacement[sid] else { continue }
      let bid = info.bundleId ?? ""
      let win = Window(id: sid, bundleId: bid, name: "", isHidden: info.hidden)
      orphansByWs["\(place.monitorId)/\(place.workspaceId)", default: []].append(win)
    }

    // walk the wm tree; drop windows the compositor says do not exist;
    // enrich bundle id and hidden flag from compositor truth.
    let filtered = s.lastMonitors.map { monitor in
      var out = monitor
      out.workspaces = monitor.workspaces.map { ws in
        var w = ws
        w.windows = ws.windows.compactMap { window in
          guard let wid = CGWindowID(window.id), let info = s.compositorWindows[wid] else {
            Log.bar.debug(
              "drop window \(window.id) (\(window.bundleId)): unknown to compositor")
            return nil
          }

          var out = window
          if let bid = info.bundleId { out.bundleId = bid }
          out.isHidden = info.hidden
          return out
        }
        if let extras = orphansByWs["\(monitor.id)/\(ws.id)"] {
          w.windows.append(contentsOf: extras)
        }
        return w
      }
      return out
    }

    let focus: String? = {
      guard let wid = s.compositorFocused, s.compositorWindows[wid] != nil
      else { return nil }
      return String(wid)
    }()
    commit(BarSnapshot(monitors: filtered, focusedWindowId: focus))
  }

  private func commit(_ snap: BarSnapshot) {
    // if same leave, not then swap
    if atomic.load() == snap { return }
    atomic.store(snap)

    Log.bar.debug("commit \(snap.summary)")

    let gen = generation
    Task { @MainActor in gen.tick &+= 1 }
  }
}
