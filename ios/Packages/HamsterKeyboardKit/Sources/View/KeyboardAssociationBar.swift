import UIKit

/// A scrolling row of words that usually follow what was just typed.
final class KeyboardAssociationBar: UIView {
  var onSelect: ((String) -> Void)?
  var onClose: (() -> Void)?
  var palette = KeyboardSurfaceStyle() { didSet { applyStyle() } }
  var font = UIFont.preferredFont(forTextStyle: .body) { didSet { applyStyle() } }

  private let scroller = UIScrollView()
  private let words = UIStackView()
  private let close = KeyboardSurfaceButton(symbol: "xmark", label: "关闭联想", accentIcon: false)

  init() {
    super.init(frame: .zero)
    scroller.showsHorizontalScrollIndicator = false
    // Lets a drag that starts on a word scroll the row.
    scroller.delaysContentTouches = true
    close.accessibilityIdentifier = "closeAssociation"
    close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
    for view in [scroller, close] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    words.translatesAutoresizingMaskIntoConstraints = false
    scroller.addSubview(words)
    NSLayoutConstraint.activate([
      scroller.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroller.trailingAnchor.constraint(equalTo: close.leadingAnchor),
      scroller.topAnchor.constraint(equalTo: topAnchor),
      scroller.bottomAnchor.constraint(equalTo: bottomAnchor),
      close.trailingAnchor.constraint(equalTo: trailingAnchor),
      close.centerYAnchor.constraint(equalTo: centerYAnchor),
      close.widthAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.minimumWidth),
      words.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
      words.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
      words.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
      words.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
      words.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ suggestions: [String]) {
    words.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for suggestion in suggestions {
      let button = UIButton(type: .system)
      button.accessibilityIdentifier = suggestion
      button.addAction(UIAction { [weak self] _ in self?.onSelect?(suggestion) }, for: .touchUpInside)
      var configuration = UIButton.Configuration.plain()
      configuration.contentInsets = .init(top: 0, leading: 10, bottom: 0, trailing: 10)
      button.configuration = configuration
      button.widthAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.minimumWidth).isActive = true
      words.addArrangedSubview(button)
    }
    applyStyle()
    scroller.contentOffset = .zero
  }

  private func applyStyle() {
    close.palette = palette
    for case let button as UIButton in words.arrangedSubviews {
      var attributes = AttributeContainer()
      attributes.font = font
      attributes.foregroundColor = palette.text
      button.configuration?.attributedTitle = AttributedString(button.accessibilityIdentifier ?? "", attributes: attributes)
      button.configuration?.titleLineBreakMode = .byClipping
    }
  }
}
