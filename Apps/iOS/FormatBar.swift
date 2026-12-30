import EditorKit
import UIKit

/// The bar above the keyboard while writing a note: links, styles and lists in a glass capsule,
/// scrolling sideways, in the order they're reached for, and at its right, in a glass circle of
/// its own, hiding the keyboard, under the thumb. While a `[[link` or `#tag` is being typed, what
/// it could be takes the tools' place.
final class FormatBar: UIView {
    private weak var textView: PhoneTextView?
    private let scroller = UIScrollView()
    private let choices = UIScrollView()
    private let choiceStack = UIStackView()
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    /// Hiding the keyboard, at the right, shown in the title too, where the tools aren't.
    private let keyboardGlass = UIVisualEffectView(effect: UIGlassEffect())
    /// Holds both, so they're one glass: apart, each took its tint from what was behind it, and
    /// in dark mode the keyboard's circle and the tools' capsule came out different colours.
    private let glassContainer = UIVisualEffectView(effect: UIGlassContainerEffect())
    /// What hiding the keyboard does: by default, the text view lets go of it.
    var onHideKeyboard: (() -> Void)?
    private static let height: CGFloat = 44
    /// Off in the title, which has no styles.
    /// What goes in a link for a note title picked (its name, and its title as the label).
    var linkText: ((String) -> String)?
    /// The same for a person picked after an `@`.
    var personLinkText: ((String) -> String)?

    var showsTools = true {
        didSet { glass.isHidden = !showsTools }
    }

    init(textView: PhoneTextView) {
        self.textView = textView
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.height + 8))
        autoresizingMask = .flexibleWidth
        // Its height is fixed, as the keyboard's own rows are.
        maximumContentSizeCategory = .extraExtraExtraLarge

        let tools = UIStackView(arrangedSubviews: [
            button("Link to a note", symbol: "link") { $0.format { $0.wikiLink() } },
            button("Bold", symbol: "bold") { $0.format { $0.toggleBold() } },
            button("Italic", symbol: "italic") { $0.format { $0.toggleItalic() } },
            button("Highlight", symbol: "highlighter") { $0.format { $0.toggleHighlight() } },
            headingButton(),
            button("Quote", symbol: "text.quote") { $0.format { $0.toggleBlockQuote() } },
            button("Checklist", symbol: "checklist") { $0.format { $0.toggleChecklist() } },
            button("Bulleted list", symbol: "list.bullet") { $0.format { $0.toggleBulletList() } },
            button("Numbered list", symbol: "list.number") { $0.format { $0.toggleNumberedList() } },
            button("Outdent", symbol: "decrease.indent") { $0.format { $0.outdent() } },
            button("Indent", symbol: "increase.indent") { $0.format { $0.indent() } },
            listHighlightButton(),
            button("Move line up", symbol: "arrow.up") { $0.moveLineUp() },
            button("Move line down", symbol: "arrow.down") { $0.moveLineDown() },
        ])
        tools.spacing = 2
        tools.isLayoutMarginsRelativeArrangement = true
        tools.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        tools.translatesAutoresizingMaskIntoConstraints = false

        // At the screen's bottom, with a hardware keyboard, the home bar's inset would lift the tools.
        tools.insetsLayoutMarginsFromSafeArea = false
        scroller.showsHorizontalScrollIndicator = false
        scroller.translatesAutoresizingMaskIntoConstraints = false
        scroller.addSubview(tools)

        choiceStack.spacing = 4
        choiceStack.alignment = .center
        choiceStack.isLayoutMarginsRelativeArrangement = true
        choiceStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        choiceStack.translatesAutoresizingMaskIntoConstraints = false
        choiceStack.insetsLayoutMarginsFromSafeArea = false
        choices.showsHorizontalScrollIndicator = false
        choices.translatesAutoresizingMaskIntoConstraints = false
        choices.isHidden = true
        choices.addSubview(choiceStack)

        glass.cornerConfiguration = .capsule()
        glass.clipsToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(scroller)
        glass.contentView.addSubview(choices)

        glassContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassContainer)
        glassContainer.contentView.addSubview(glass)

        var hideConfiguration = UIButton.Configuration.plain()
        hideConfiguration.image = UIImage(systemName: "keyboard.chevron.compact.down")
        hideConfiguration.preferredSymbolConfigurationForImage = IconWeight.symbol
        hideConfiguration.baseForegroundColor = .label
        let hide = UIButton(configuration: hideConfiguration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            if let onHideKeyboard = self.onHideKeyboard { onHideKeyboard() } else { _ = self.textView?.resignFirstResponder() }
        })
        hide.accessibilityLabel = "Hide keyboard"
        hide.translatesAutoresizingMaskIntoConstraints = false
        keyboardGlass.cornerConfiguration = .capsule()
        keyboardGlass.clipsToBounds = true
        keyboardGlass.translatesAutoresizingMaskIntoConstraints = false
        keyboardGlass.contentView.addSubview(hide)
        glassContainer.contentView.addSubview(keyboardGlass)

        NSLayoutConstraint.activate([
            glassContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassContainer.topAnchor.constraint(equalTo: topAnchor),
            glassContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            keyboardGlass.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            keyboardGlass.centerYAnchor.constraint(equalTo: centerYAnchor),
            keyboardGlass.heightAnchor.constraint(equalToConstant: Self.height),
            keyboardGlass.widthAnchor.constraint(equalToConstant: Self.height),
            hide.leadingAnchor.constraint(equalTo: keyboardGlass.contentView.leadingAnchor),
            hide.trailingAnchor.constraint(equalTo: keyboardGlass.contentView.trailingAnchor),
            hide.topAnchor.constraint(equalTo: keyboardGlass.contentView.topAnchor),
            hide.bottomAnchor.constraint(equalTo: keyboardGlass.contentView.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            glass.centerYAnchor.constraint(equalTo: centerYAnchor),
            glass.heightAnchor.constraint(equalToConstant: Self.height),
            glass.trailingAnchor.constraint(equalTo: keyboardGlass.leadingAnchor, constant: -8),
            scroller.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            scroller.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            scroller.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            scroller.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            tools.leadingAnchor.constraint(equalTo: scroller.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: scroller.trailingAnchor),
            tools.topAnchor.constraint(equalTo: scroller.topAnchor),
            tools.bottomAnchor.constraint(equalTo: scroller.bottomAnchor),
            tools.heightAnchor.constraint(equalTo: scroller.heightAnchor),
            choices.leadingAnchor.constraint(equalTo: scroller.leadingAnchor),
            choices.trailingAnchor.constraint(equalTo: scroller.trailingAnchor),
            choices.topAnchor.constraint(equalTo: scroller.topAnchor),
            choices.bottomAnchor.constraint(equalTo: scroller.bottomAnchor),
            choiceStack.leadingAnchor.constraint(equalTo: choices.leadingAnchor),
            choiceStack.trailingAnchor.constraint(equalTo: choices.trailingAnchor),
            choiceStack.topAnchor.constraint(equalTo: choices.topAnchor),
            choiceStack.bottomAnchor.constraint(equalTo: choices.bottomAnchor),
            choiceStack.heightAnchor.constraint(equalTo: choices.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    /// Between and around its pieces, taps reach the note behind.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self || view === glassContainer || view === glassContainer.contentView ? nil : view
    }

    /// Offers `choices` for a completion, or goes back to the tools if there are none.
    func show(_ completion: MarkdownEditing.Completion?, choices titles: [String]) {
        choiceStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        choices.isHidden = titles.isEmpty
        scroller.isHidden = !titles.isEmpty
        choices.contentOffset = .zero
        guard let completion else { return }
        for title in titles {
            var configuration = UIButton.Configuration.gray()
            configuration.title = title
            configuration.cornerStyle = .capsule
            configuration.baseForegroundColor = .label
            configuration.titleLineBreakMode = .byTruncatingTail
            let choice = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                let choice = switch completion.kind {
                case .note: self.linkText?(title) ?? title
                case .person: self.personLinkText?(title) ?? title
                case .tag: title
                }
                self.textView?.format { $0.complete(completion, with: choice) }
            })
            choice.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            choiceStack.addArrangedSubview(choice)
        }
    }

    /// Offers the slash menu's commands, the one highlighted (which Return puts in) tinted and
    /// scrolled to, or goes back to the tools if there are none.
    func showSlash(_ commands: [SlashCommand], highlighted: Int) {
        choiceStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        choices.isHidden = commands.isEmpty
        scroller.isHidden = !commands.isEmpty
        choices.contentOffset = .zero
        for (index, command) in commands.enumerated() {
            var configuration = index == highlighted ? UIButton.Configuration.tinted() : UIButton.Configuration.gray()
            configuration.title = command.name
            configuration.image = UIImage(systemName: command.symbol)
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
            configuration.imagePadding = 6
            configuration.cornerStyle = .capsule
            if index != highlighted { configuration.baseForegroundColor = .label }
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
                self?.textView?.runSlashCommand(command)
            })
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            choiceStack.addArrangedSubview(button)
        }
        guard highlighted > 0, choiceStack.arrangedSubviews.indices.contains(highlighted) else { return }
        layoutIfNeeded()
        let frame = choiceStack.arrangedSubviews[highlighted].frame
        choices.scrollRectToVisible(frame.insetBy(dx: -8, dy: 0), animated: false)
    }

    private func button(_ name: String, symbol: String? = nil, title: String? = nil, action: @escaping (PhoneTextView) -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = symbol.flatMap { UIImage(systemName: $0) }
        configuration.preferredSymbolConfigurationForImage = IconWeight.symbol
        configuration.title = title
        configuration.baseForegroundColor = .label
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            if let textView = self?.textView { action(textView) }
        })
        button.accessibilityLabel = name
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    /// The vault's list highlight colours, from a menu: colours the list items the selection
    /// touches, as `- ! ` and so on. Remove highlight takes it off.
    private func listHighlightButton() -> UIButton {
        let button = button("List highlight", symbol: "swatchpalette") { _ in }
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let textView = self?.textView else { return completion([]) }
            var actions = textView.listHighlights.map { highlight in
                let swatch = UIImage(systemName: "circle.fill")?.withTintColor(highlight.color, renderingMode: .alwaysOriginal)
                return UIAction(title: ColourName.of(highlight.color), image: swatch) { [weak textView] _ in
                    textView?.highlightListItems(with: highlight.character)
                }
            }
            actions.append(UIAction(title: "Remove highlight", image: UIImage(systemName: "circle.slash")) { [weak textView] _ in
                textView?.highlightListItems(with: nil)
            })
            completion(actions)
        }])
        button.showsMenuAsPrimaryAction = true
        return button
    }

    /// The heading levels, from a menu: three is as many as a phone needs.
    private func headingButton() -> UIButton {
        let button = button("Heading", symbol: "textformat.size") { _ in }
        let levels = [("Heading 1", 1), ("Heading 2", 2), ("Heading 3", 3), ("Body text", 0)].map { name, level in
            UIAction(title: name) { [weak self] _ in self?.textView?.format { $0.setHeading(level) } }
        }
        button.menu = UIMenu(children: levels)
        button.showsMenuAsPrimaryAction = true
        return button
    }
}
