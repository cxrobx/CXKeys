import UIKit

/// Expands a snippet trigger right after the user types a space.
@MainActor
enum CXLibraryExpansion {
    /// Call after inserting a space. Returns true when a trigger was replaced.
    @discardableResult
    static func expandIfNeeded(from controller: UIInputViewController) -> Bool {
        let proxy = controller.textDocumentProxy
        let snippets = CXLibraryStore().snippets()
        guard !snippets.isEmpty else { return false }
        let fullAccess = controller.hasFullAccess
        guard let edit = CXExpansionMatcher.edit(
            before: proxy.documentContextBeforeInput,
            snippets: snippets,
            render: { body in
                CXLibraryVariables.render(body) { fullAccess ? CXLibraryPasteboard.text() : nil }
            }
        ) else { return false }
        for _ in 0..<edit.deleteCount { proxy.deleteBackward() }
        proxy.insertText(edit.insertion)
        return true
    }
}
