import SwiftUI

/// The single window: the dashboard, the import preview and the notices,
/// all rendered from the app model's state.
struct BridgerRootView: View {
    let model: AppModel
    @State private var state = AppState.initial
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        dashboard
            .sheet(isPresented: showsPreview) { preview }
            .alert("Bridger", isPresented: showsNotice) {
                Button("OK") { model.dismissNotice() }
            } message: {
                Text(state.notice ?? "")
            }
            .task {
                model.start()
                for await change in model.changes {
                    state = change
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    Task { await model.refresh() }
                }
            }
    }

    private var dashboard: some View {
        TunnelDashboardView(
            model: state.dashboard,
            action: { Task { await model.primaryAction() } },
            canEditProfile: state.canEditProfile,
            onReplace: { Task { await model.importProfile() } },
            onRemove: { model.requestRemoval() }
        )
        .alert("Remove this tunnel?", isPresented: showsRemoval) {
            Button("Remove", role: .destructive) { Task { await model.confirmRemoval() } }
            Button("Cancel", role: .cancel) { model.cancelRemoval() }
        } message: {
            Text("The profile and its key are deleted from this device.")
        }
    }

    private var preview: some View {
        ImportPreviewView(
            displayName: Binding(
                get: { state.importPreview?.displayName ?? "" },
                set: { model.renameImport($0) }
            ),
            details: state.importPreview?.details ?? .empty,
            isReplacing: state.hasProfile,
            isSaving: state.isBusy,
            onConfirm: { Task { await model.confirmImport() } },
            onCancel: { model.cancelImport() }
        )
    }

    /// Dismissing the sheet is a cancel: nothing was saved.
    private var showsPreview: Binding<Bool> {
        Binding(
            get: { state.importPreview != nil },
            set: {
                if !$0 {
                    model.cancelImport()
                }
            }
        )
    }

    private var showsNotice: Binding<Bool> {
        Binding(
            get: { state.notice != nil },
            set: {
                if !$0 {
                    model.dismissNotice()
                }
            }
        )
    }

    private var showsRemoval: Binding<Bool> {
        Binding(
            get: { state.isRemovalPending },
            set: {
                if !$0 {
                    model.cancelRemoval()
                }
            }
        )
    }
}
