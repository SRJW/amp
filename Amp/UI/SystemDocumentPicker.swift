import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Presents `UIDocumentPickerViewController` with `asCopy: true` from the topmost active
/// view controller so file importing works reliably across modal sheets and sideloaded builds.
@MainActor
final class SystemDocumentPicker: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    static let shared = SystemDocumentPicker()

    private var onPick: (([URL]) -> Void)?
    private var onCancel: (() -> Void)?
    private var isPresenting = false

    private override init() {}

    /// All supported audio content types, including third-party UTI registrations for formats like FLAC, Ogg, and Opus.
    static var audioContentTypes: [UTType] {
        var types: Set<UTType> = [
            .audio,
            .mp3,
            .mpeg4Audio,
            .wav,
            .aiff,
            UTType(importedAs: "org.xiph.ogg"),
            UTType(importedAs: "org.xiph.flac")
        ]
        for ext in LibraryScanner.audioExtensions {
            let conforming: UTType? = (ext == "mp4") ? .audio : nil
            for resolved in UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: conforming) {
                types.insert(resolved)
            }
        }
        return Array(types)
    }

    func present(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        colorScheme: ColorScheme?,
        onPick: @escaping ([URL]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        present(
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: allowsMultipleSelection,
            colorScheme: colorScheme,
            attemptsRemaining: 6,
            onPick: onPick,
            onCancel: onCancel
        )
    }

    private func present(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        colorScheme: ColorScheme?,
        attemptsRemaining: Int,
        onPick: @escaping ([URL]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        guard !isPresenting else { return }
        guard let resolution = Self.topViewController() else {
            onCancel()
            return
        }
        if resolution.isTransitioning, attemptsRemaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.present(
                    allowedContentTypes: allowedContentTypes,
                    allowsMultipleSelection: allowsMultipleSelection,
                    colorScheme: colorScheme,
                    attemptsRemaining: attemptsRemaining - 1,
                    onPick: onPick,
                    onCancel: onCancel
                )
            }
            return
        }

        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: Self.expandedTypes(from: allowedContentTypes),
            asCopy: true
        )
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = self
        picker.presentationController?.delegate = self
        if let colorScheme {
            picker.overrideUserInterfaceStyle = (colorScheme == .dark ? .dark : .light)
        }

        self.onPick = onPick
        self.onCancel = onCancel
        self.isPresenting = true

        resolution.controller.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let pickHandler = onPick
        reset()
        pickHandler?(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let cancelHandler = onCancel
        reset()
        cancelHandler?()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        let cancelHandler = onCancel
        reset()
        cancelHandler?()
    }

    private func reset() {
        onPick = nil
        onCancel = nil
        isPresenting = false
    }

    /// Cleans up temporary inbox copies created by `asCopy: true` after the caller finishes reading them.
    nonisolated static func removeTemporaryCopyIfNeeded(_ url: URL) {
        let tempRoot = FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard candidate.hasPrefix(tempRoot) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func expandedTypes(from base: [UTType]) -> [UTType] {
        var result = Set(base)
        for type in base {
            if let extensions = type.tags[.filenameExtension] {
                for ext in extensions {
                    for match in UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: nil) {
                        result.insert(match)
                    }
                }
            }
        }
        return Array(result)
    }

    private static func topViewController() -> (controller: UIViewController, isTransitioning: Bool)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first(where: { !$0.isHidden })
            ?? activeScene?.windows.first
        guard let controller = deepestViewController(from: window?.rootViewController) else { return nil }
        let isTransitioning = controller.isBeingPresented
            || controller.isBeingDismissed
            || (controller.presentedViewController?.isBeingDismissed == true)
            || (controller.presentedViewController?.isBeingPresented == true)
        return (controller, isTransitioning)
    }

    private static func deepestViewController(from root: UIViewController?) -> UIViewController? {
        if let presented = root?.presentedViewController {
            if presented.isBeingDismissed { return root }
            return deepestViewController(from: presented)
        }
        if let tab = root as? UITabBarController, let selected = tab.selectedViewController {
            return deepestViewController(from: selected)
        }
        if let nav = root as? UINavigationController, let visible = nav.visibleViewController {
            return deepestViewController(from: visible)
        }
        return root
    }
}

private struct NativeMultiFileImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let allowedContentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onCompletion: (Result<[URL], Error>) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, presented in
            guard presented else { return }
            // Yield one runloop turn so a triggering SwiftUI Menu finishes dismissing first.
            DispatchQueue.main.async {
                guard isPresented else { return }
                SystemDocumentPicker.shared.present(
                    allowedContentTypes: allowedContentTypes,
                    allowsMultipleSelection: allowsMultipleSelection,
                    colorScheme: colorScheme,
                    onPick: { urls in
                        isPresented = false
                        onCompletion(.success(urls))
                    },
                    onCancel: {
                        isPresented = false
                    }
                )
            }
        }
    }
}

private struct NativeSingleFileImporterModifier: ViewModifier {
    @Binding var isPresented: Bool
    let allowedContentTypes: [UTType]
    let onCompletion: (Result<URL, Error>) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, presented in
            guard presented else { return }
            DispatchQueue.main.async {
                guard isPresented else { return }
                SystemDocumentPicker.shared.present(
                    allowedContentTypes: allowedContentTypes,
                    allowsMultipleSelection: false,
                    colorScheme: colorScheme,
                    onPick: { urls in
                        isPresented = false
                        if let first = urls.first {
                            onCompletion(.success(first))
                        }
                    },
                    onCancel: {
                        isPresented = false
                    }
                )
            }
        }
    }
}

extension View {
    func nativeFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onCompletion: @escaping (Result<[URL], Error>) -> Void
    ) -> some View {
        modifier(
            NativeMultiFileImporterModifier(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection,
                onCompletion: onCompletion
            )
        )
    }

    func nativeFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        onCompletion: @escaping (Result<URL, Error>) -> Void
    ) -> some View {
        modifier(
            NativeSingleFileImporterModifier(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                onCompletion: onCompletion
            )
        )
    }
}
