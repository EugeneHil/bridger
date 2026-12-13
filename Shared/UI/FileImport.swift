import Foundation
import UniformTypeIdentifiers
#if os(macOS)
    import AppKit
#endif

/// Opens the platform file picker and returns the raw bytes of the chosen
/// configuration file. Returns nil when the user cancels. The content stays
/// in memory only: nothing is written or logged.
enum TunnelFileImporter {
    static let configurationTypes: [UTType] = [.text, .data]

    /// Presents the picker modally and reads the selected file.
    @MainActor
    static func importConfiguration() async -> Data? {
        #if os(macOS)
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = configurationTypes
            panel.message = "Choose the WireGuard configuration file"
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            return try? Data(contentsOf: url)
        #else
            await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: configurationTypes, asCopy: true)
                picker.allowsMultipleSelection = false
                let delegate = SingleImportDelegate { data in
                    continuation.resume(returning: data)
                }
                picker.delegate = delegate
                delegate.retainUntilFinished()
                UIApplication.shared.firstPresenter()?.present(picker, animated: true)
            }
        #endif
    }
}

#if os(iOS)
    import UIKit

    /// Keeps the picker delegate alive until the user picked or cancelled.
    private final class SingleImportDelegate: NSObject, UIDocumentPickerDelegate {
        private let completion: (Data?) -> Void
        private var retained: SingleImportDelegate?

        init(completion: @escaping (Data?) -> Void) {
            self.completion = completion
        }

        /// Retains self until the picker finishes; UIKit keeps delegates weakly.
        func retainUntilFinished() {
            retained = self
        }

        func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let data: Data? = urls.first.flatMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return data
            }
            finish(with: data)
        }

        func documentPickerWasCancelled(_: UIDocumentPickerViewController) {
            finish(with: nil)
        }

        private func finish(with data: Data?) {
            retained = nil
            completion(data)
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
