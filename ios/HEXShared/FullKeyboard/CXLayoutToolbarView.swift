import UIKit

/// The full keyboard's toolbar: a horizontally scrolling row of tool buttons that takes the
/// strip's place while it has nothing to show (no suggestions, Undo, notice or offer), as
/// Settings › Layout › Toolbar orders and hides them. Typing brings the suggestions back.
@MainActor
final class CXLayoutToolbarView: UIView {
    var onAction: ((CXToolbarAction) -> Void)?

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private(set) var actions: [CXToolbarAction] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityIdentifier = "cx-toolbar"
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.delaysContentTouches = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Rebuilds the buttons only when the list changed.
    func setActions(_ new: [CXToolbarAction]) {
        guard new != actions else { return }
        actions = new
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for action in new {
            stack.addArrangedSubview(button(for: action))
        }
    }

    private func button(for action: CXToolbarAction) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: action.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
        config.baseForegroundColor = .label
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.onAction?(action)
        })
        button.accessibilityLabel = action.title
        button.accessibilityIdentifier = "cx-toolbar-\(action.rawValue)"
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return button
    }
}
