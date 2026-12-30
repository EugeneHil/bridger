import Foundation

/// Everything the window shows, as plain values so the SwiftUI layer only
/// renders them. The import text holds key material and stays inside the
/// model.
struct AppState: Equatable {
    /// The profile awaiting confirmation in the import preview.
    struct ImportPreview: Equatable {
        var displayName: String
        let details: TunnelDashboardModel.Details
    }

    var dashboard = TunnelDashboardModel.empty
    var hasProfile = false
    var connection: TunnelConnection = .disconnected
    var importPreview: ImportPreview?
    /// An actionable message; nil when there is nothing to tell.
    var notice: String?
    /// A save, or the system prompt it raises, is in flight.
    var isBusy = false
    /// The removal confirmation is showing.
    var isRemovalPending = false

    /// Replacement and removal are offered only while disconnected.
    var canEditProfile: Bool {
        hasProfile && connection == .disconnected && importPreview == nil
    }

    static let initial = AppState()
}

/// A configuration file the user picked.
struct ProfileFile: Equatable, Sendable {
    /// The file name without its extension.
    let suggestedName: String
    let data: Data
}

/// Notices the model raises.
enum AppNotice {
    static let notATextFile = "The file is not a text configuration."
    static let replaceWhileConnected = "Disconnect the tunnel before replacing its profile."
    static let permissionDenied = "The system denied the VPN permission. Nothing was saved. Try again."
    static let saveFailed = "Saving the tunnel failed. Nothing was changed. Try again."
    static let removalFailed = "Bridger could not remove the tunnel. Try again."
    static let loadFailed = "Bridger could not read the tunnel configuration. Try again."
}

/// Drives the window on top of the tunnel controller and the profile store:
/// the dashboard's action, the import preview and the profile actions.
@MainActor
final class AppModel {
    typealias Sleeper = @Sendable (_ seconds: TimeInterval) async throws -> Void

    static let handshakeRefreshInterval: TimeInterval = 30
    static let defaultName = "Tunnel"

    private let controller: TunnelController
    private let store: ProfileStore
    private let pickFile: @Sendable () async -> ProfileFile?
    private let sleep: Sleeper
    /// The staged import text; it holds key material and never leaves.
    private var stagedText: String?
    private var tasks: [Task<Void, Never>] = []

    /// State changes, for the view to follow.
    let changes: AsyncStream<AppState>
    private let changesContinuation: AsyncStream<AppState>.Continuation

    private(set) var state = AppState.initial {
        didSet { changesContinuation.yield(state) }
    }

    init(
        controller: TunnelController,
        store: ProfileStore,
        pickFile: @escaping @Sendable () async -> ProfileFile?,
        sleep: @escaping Sleeper
    ) {
        self.controller = controller
        self.store = store
        self.pickFile = pickFile
        self.sleep = sleep
        let (stream, continuation) = AsyncStream.makeStream(of: AppState.self)
        changes = stream
        changesContinuation = continuation
    }

    /// Restores the saved profile and the system state, then follows the
    /// tunnel and refreshes the handshake while it stays open.
    func start() {
        guard tasks.isEmpty else { return }
        tasks.append(Task { [self] in
            do {
                try await controller.refresh()
            } catch {
                state.notice = AppNotice.loadFailed
            }
            for await snapshot in controller.snapshots {
                apply(snapshot)
            }
        })
        tasks.append(Task { [self] in
            while !Task.isCancelled {
                do {
                    try await sleep(Self.handshakeRefreshInterval)
                } catch {
                    return
                }
                await refreshHandshake()
            }
        })
    }

    /// Restores the saved profile and the system state when the window
    /// becomes active again: the tunnel may have changed while no signal
    /// was delivered. A failed read surfaces as an actionable notice; a
    /// successful one retires the notice it may have raised earlier.
    func refresh() async {
        do {
            try await controller.refresh()
        } catch {
            state.notice = AppNotice.loadFailed
            return
        }
        state.notice = nil
        let snapshot = await controller.snapshot
        apply(snapshot)
    }

    /// The dashboard's one action: import, connect or disconnect.
    func primaryAction() async {
        switch state.connection {
        case .disconnected where !state.hasProfile:
            await importProfile()
        case .disconnected:
            await controller.connect()
        case .connected:
            await controller.disconnect()
        case .connecting, .disconnecting:
            break
        }
    }

    /// Opens the file picker. A valid file becomes the import preview and an
    /// invalid one an actionable message; nothing is saved either way.
    func importProfile() async {
        guard let file = await pickFile() else { return }
        guard let text = String(data: file.data, encoding: .utf8) else {
            state.notice = AppNotice.notATextFile
            return
        }
        do {
            let preview = try ProfileImport.preview(name: nil, text: text)
            stagedText = text
            state.importPreview = AppState.ImportPreview(
                displayName: Self.displayName(for: file.suggestedName),
                details: TunnelDashboardModel.details(of: preview)
            )
            state.notice = nil
        } catch {
            stagedText = nil
            state.importPreview = nil
            state.notice = error.message
        }
    }

    /// Saves the previewed profile. A refused permission keeps the preview so
    /// the user can retry; nothing is stored unless the system accepted it.
    func confirmImport() async {
        guard let preview = state.importPreview, let text = stagedText, !state.isBusy else { return }
        guard state.connection == .disconnected else {
            state.notice = AppNotice.replaceWhileConnected
            return
        }
        let profile = PreparedProfile(displayName: Self.displayName(for: preview.displayName), configurationText: text)
        state.isBusy = true
        defer { state.isBusy = false }
        do {
            try await store.save(profile)
        } catch ProfileStoreError.permissionDenied {
            state.notice = AppNotice.permissionDenied
            return
        } catch {
            state.notice = AppNotice.saveFailed
            return
        }
        stagedText = nil
        state.importPreview = nil
        state.notice = nil
        do {
            try await controller.refresh()
        } catch {
            // The import itself landed; the read failure is the notice.
            state.notice = AppNotice.loadFailed
        }
    }

    /// Discards the preview; nothing was saved.
    func cancelImport() {
        stagedText = nil
        state.importPreview = nil
        state.notice = nil
    }

    func renameImport(_ name: String) {
        state.importPreview?.displayName = name
    }

    /// Asks for the removal confirmation, offered only while disconnected.
    /// A repeated request while the confirmation shows is ignored, so a
    /// double-delivered tap cannot restart the flow.
    func requestRemoval() {
        guard state.canEditProfile, !state.isRemovalPending else { return }
        state.isRemovalPending = true
    }

    func confirmRemoval() async {
        guard state.isRemovalPending else { return }
        state.isRemovalPending = false
        guard state.canEditProfile, !state.isBusy else { return }
        state.isBusy = true
        defer { state.isBusy = false }
        do {
            try await store.remove()
        } catch {
            state.notice = AppNotice.removalFailed
            return
        }
        state.notice = nil
        do {
            try await controller.refresh()
        } catch {
            state.notice = AppNotice.loadFailed
        }
    }

    func cancelRemoval() {
        state.isRemovalPending = false
    }

    func dismissNotice() {
        state.notice = nil
    }

    private func refreshHandshake() async {
        guard state.connection == .connected else { return }
        await controller.refreshHandshake()
        let snapshot = await controller.snapshot
        apply(snapshot)
    }

    private func apply(_ snapshot: TunnelSnapshot) {
        var next = state
        next.connection = snapshot.connection
        next.hasProfile = snapshot.profile != nil
        next.dashboard = TunnelDashboardModel(for: snapshot, profile: snapshot.profile)
        state = next
    }

    /// The file name, or a neutral name when it is blank.
    private static func displayName(for suggested: String) -> String {
        let trimmed = suggested.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultName : trimmed
    }
}
