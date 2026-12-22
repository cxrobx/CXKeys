import SwiftUI
import UIKit

/// The tools occupy the keyboard's existing bounds. Avoid presenting another input
/// view or making a text field first responder in the extension.
@MainActor
enum CXTools {
    private final class Panel: UIHostingController<AnyView> {}

    static func dismiss(from controller: UIInputViewController) {
        for child in controller.children where child is Panel {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        (controller.view as? KeyboardInputView)?.setHexSurfacesHidden(false)
    }

    @discardableResult
    static func expandIfNeeded(from controller: UIInputViewController) -> Bool {
        guard !sensitive(controller.textDocumentProxy) else { return false }
        return CXLibraryExpansion.expandIfNeeded(from: controller)
    }

    private static func sensitive(_ proxy: UITextDocumentProxy) -> Bool {
        ClipboardPrivacy.isSensitiveField(isSecureTextEntry: proxy.isSecureTextEntry,
                                          textContentType: proxy.textContentType,
                                          keyboardType: proxy.keyboardType,
                                          autocorrectionType: proxy.autocorrectionType)
    }

    static func present(_ action: String, from controller: UIInputViewController) {
        dismiss(from: controller)
        let proxy = controller.textDocumentProxy
        guard !sensitive(proxy), let parent = controller.view else { return }
        let document = proxy.documentIdentifier
        let selection = proxy.selectedText
        let before = proxy.documentContextBeforeInput
        let after = proxy.documentContextAfterInput
        let content = CXToolPanel(action: action, fullAccess: controller.hasFullAccess,
                                  selection: selection ?? "", open: { [weak controller] url in
            guard let controller else { return }
            ContainingAppOpener.open(url, from: controller)
        }, insert: { [weak controller] text in
            guard let controller, !text.isEmpty else { return false }
            let current = controller.textDocumentProxy
            guard !sensitive(current), current.documentIdentifier == document,
                  current.selectedText == selection, current.documentContextBeforeInput == before,
                  current.documentContextAfterInput == after else { return false }
            current.insertText(text)
            dismiss(from: controller)
            return true
        }, close: { [weak controller] in
            if let controller { dismiss(from: controller) }
        })
        // Hex's keys are hidden under the panel rather than painted over: on the Duo iOS sets
        // the keyboard in an inset platter, and an opaque cover showed as a grey slab inside
        // it with the keys' tops below it.
        let hidesKeys = parent is KeyboardInputView
        let host = Panel(rootView: AnyView(content.environment(\.cxToolBackdrop, !hidesKeys)))
        controller.addChild(host)
        let overlay = host.view!
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = .clear
        overlay.accessibilityViewIsModal = true
        parent.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: parent.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
        host.didMove(toParent: controller)
        if hidesKeys { (parent as? KeyboardInputView)?.setHexSurfacesHidden(true) }
    }
}
