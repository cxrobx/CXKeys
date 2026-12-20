import SwiftUI
import UIKit

/// The tools occupy the keyboard's existing bounds. Avoid presenting another input
/// view or making a text field first responder in the extension.
@MainActor
enum CXTools {
    private final class Panel: UIHostingController<CXToolPanel> {}

    static func dismiss(from controller: UIInputViewController) {
        for child in controller.children where child is Panel {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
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
                                  selection: selection ?? "", insert: { [weak controller] text in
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
        let host = Panel(rootView: content)
        controller.addChild(host)
        let overlay = host.view!
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = .systemBackground
        overlay.accessibilityViewIsModal = true
        parent.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: parent.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
        host.didMove(toParent: controller)
    }
}

private struct CXToolPanel: View {
    let action: String
    let fullAccess: Bool
    let selection: String
    let insert: (String) -> Bool
    let close: () -> Void
    @State private var stale = false

    private func apply(_ text: String) {
        if !insert(text) { stale = true }
    }

    var body: some View {
        if action == "gif" && !stale {
            CXGIFPane(selection: selection, fullAccess: fullAccess, insert: apply, close: close)
        } else {
            standardPanel
        }
    }

    private var standardPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text(["ai": "Rewrite", "translate": "Translate", "gif": "GIFs",
                      "links": "Quicklinks", "clipboard": "Saved clips", "snippets": "Snippets"][action] ?? "Tools")
                    .font(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .frame(width: 48, height: 44)
                }.accessibilityLabel("Back to keyboard")
            }.padding(.leading, 16)
            Divider()
            if stale {
                Text("The text changed. Go back and select it again.").padding()
            } else if action == "ai" || action == "translate" {
                if selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Select the text in your app first, then open this tool again.")
                        .foregroundStyle(.secondary).padding()
                } else {
                    CXWritingPane(text: selection, translate: action == "translate", fullAccess: fullAccess, apply: apply)
                }
            } else {
                CXLibraryPane(action: action, fullAccess: fullAccess, insert: apply)
            }
            Spacer(minLength: 0)
        }
    }
}
