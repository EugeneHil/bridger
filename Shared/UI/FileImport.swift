import Foundation
import UniformTypeIdentifiers
#if os(macOS)
    import AppKit
#endif

/// Opens the platform file picker for a configuration file and returns its
/// bytes with the file name as the proposed display name. Returns nil when
/// the user cancels. The content stays in memory only: nothing is written
/// or logged.
enum TunnelFileImporter {
    static let configurationTypes: [UTType] = [.text, .data]

    @MainActor
    static func beginImport<Presenter>(
        on presenter: Presenter?,
        present: (Presenter) -> Void,
        cancel: () -> Void
    ) {
        guard let presenter else {
            cancel()
            return
        }
        present(presenter)
    }

    /// Presents the picker modally and reads the selected file.
    @MainActor
    static func importConfiguration() async -> ProfileFile? {
        #if os(macOS)
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = configurationTypes
            panel.message = "Choose the WireGuard configuration file"
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            return read(url)
        #else
            await withCheckedContinuation { (continuation: CheckedContinuation<ProfileFile?, Never>) in
                beginImport(on: UIApplication.shared.firstPresenter()) { presenter in
                    let picker = UIDocumentPickerViewController(
                        forOpeningContentTypes: configurationTypes,
                        asCopy: true
                    )
                    picker.allowsMultipleSelection = false
                    let delegate = SingleImportDelegate { file in
                        continuation.resume(returning: file)
                    }
                    picker.delegate = delegate
                    delegate.retainUntilFinished()
                    presenter.present(picker, animated: true)
                } cancel: {
                    continuation.resume(returning: nil)
                }
            }
        #endif
    }
}

/// Reads the file; its name without the extension proposes the display name.
private func read(_ url: URL) -> ProfileFile? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return ProfileFile(suggestedName: url.deletingPathExtension().lastPathComponent, data: data)
}

#if os(iOS)
    import UIKit

    /// Keeps the picker delegate alive until the user picked or cancelled.
    private final class SingleImportDelegate: NSObject, UIDocumentPickerDelegate {
        private let completion: (ProfileFile?) -> Void
        private var retained: SingleImportDelegate?

        init(completion: @escaping (ProfileFile?) -> Void) {
            self.completion = completion
        }

        /// Retains self until the picker finishes; UIKit keeps delegates weakly.
        func retainUntilFinished() {
            retained = self
        }

        func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(with: urls.first.flatMap(read))
        }

        func documentPickerWasCancelled(_: UIDocumentPickerViewController) {
            finish(with: nil)
        }

        private func finish(with file: ProfileFile?) {
            retained = nil
            completion(file)
        }
    }

    private extension UIApplication {
        /// The active scene's topmost view controller to present the picker from.
        func firstPresenter() -> UIViewController? {
            let scene = connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
            guard var presenter = scene?.keyWindow?.rootViewController else { return nil }
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            return presenter
        }
    }
#endif
