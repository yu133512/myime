import UIKit

struct KeyboardSurfaceStyle {
  static let keyRadius: CGFloat = 9
  static let cardRadius: CGFloat = 12
  static let spacing: CGFloat = 6
  static let padding: CGFloat = 8
  static let minimumWidth: CGFloat = 44
  static let minimumHeight: CGFloat = 40
  static let keyEdge: CGFloat = 1
  static let fadeDuration: TimeInterval = 0.18
  static let holdDuration: TimeInterval = 0.35
  static let holdMovement: CGFloat = 6
  static let cardHeight: CGFloat = 58
  static let waveformHeight: CGFloat = 50
  static let waveformMinimum: CGFloat = 5
  static let waveformBar: CGFloat = 4
  static let waveformShape: [Double] = [0.24, 0.44, 0.72, 1, 0.6, 0.88, 0.52, 0.76, 0.36, 0.2]
  static let voiceKeyWidth: CGFloat = 66
  static let voiceKeyHeight: CGFloat = 48
  static let voiceDoneHeight: CGFloat = 56
  static let hintSize: CGFloat = 11
  static let toolbarTitleLimit: CGFloat = 16
  static let panelIconLimit: CGFloat = 22

  static let keyboard = HamsterUIColor.shared.standardKeyboardBackground
  static let key = UIColor { traits in
    (traits.userInterfaceStyle == .dark ? UIColor.systemGray4 : .white).resolvedColor(with: traits)
  }
  static let functionKey = UIColor { traits in
    (traits.userInterfaceStyle == .dark ? UIColor.systemGray6 : .systemGray3).resolvedColor(with: traits)
  }
  static let pressedKey = UIColor.systemGray2
  static let primaryPressed = UIColor.systemBlue.withAlphaComponent(0.78)

  var background = Self.keyboard
  var card = Self.key
  var function = Self.functionKey
  var pressed = Self.pressedKey
  var text = UIColor.label
  var secondaryText = UIColor.secondaryLabel
  var icon = UIColor.systemBlue
  var primary = UIColor.systemBlue
  var primaryText = UIColor.white
  private(set) var pressedText: UIColor?

  init(theme: HamsterKeyboardColor? = nil) {
    guard let theme else { return }
    background = theme.backColor
    card = theme.buttonBackColor
    function = theme.buttonBackColor
    pressed = theme.buttonPressedBackColor
    text = theme.buttonFrontColor
    secondaryText = theme.buttonSwipeFrontColor
    icon = theme.buttonFrontColor
    primary = theme.buttonBackColor
    primaryText = theme.buttonFrontColor
    pressedText = theme.buttonPressedFrontColor
  }

  @MainActor static func reveal(_ view: UIView) {
    guard !UIAccessibility.isReduceMotionEnabled else { return }
    view.alpha = 0
    UIView.animate(withDuration: fadeDuration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
      view.alpha = 1
    }
  }

  @MainActor static func label(_ title: String = "", style: UIFont.TextStyle = .subheadline) -> UILabel {
    let label = UILabel()
    label.text = title
    label.font = .preferredFont(forTextStyle: style)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    return label
  }

  @MainActor static func stack(_ views: [UIView], axis: NSLayoutConstraint.Axis = .horizontal) -> UIStackView {
    let stack = UIStackView(arrangedSubviews: views)
    stack.axis = axis
    stack.spacing = spacing
    return stack
  }

  @MainActor static func scroll(_ scroll: UIScrollView, content: UIView) {
    scroll.addSubview(content)
    content.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: padding),
      content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -padding),
      content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: padding),
      content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -padding),
      content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * padding),
    ])
  }
}

@MainActor
final class KeyboardSurfaceButton: UIButton {
  enum Shape { case plain, card, function, capsule, primary }

  var palette = KeyboardSurfaceStyle() { didSet { setNeedsUpdateConfiguration() } }
  var caption: String? { didSet { setNeedsUpdateConfiguration() } }
  private let symbol: String?
  private let shape: Shape
  private let iconAbove: Bool
  private let textStyle: UIFont.TextStyle
  private let accentIcon: Bool
  private let maximumFontSize: CGFloat?

  init(_ title: String? = nil, symbol: String? = nil, label: String? = nil,
       shape: Shape = .plain, iconAbove: Bool = false, textStyle: UIFont.TextStyle = .subheadline,
       accentIcon: Bool = true, maximumFontSize: CGFloat? = nil) {
    self.caption = title
    self.symbol = symbol
    self.shape = shape
    self.iconAbove = iconAbove
    self.textStyle = textStyle
    self.accentIcon = accentIcon
    self.maximumFontSize = maximumFontSize
    super.init(frame: .zero)
    configuration = .plain()
    accessibilityLabel = label ?? title
    let minimumDimensions = [
      widthAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.minimumWidth),
      heightAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.minimumHeight),
    ]
    for constraint in minimumDimensions { constraint.priority = UILayoutPriority(999) }
    NSLayoutConstraint.activate(minimumDimensions)
    titleLabel?.adjustsFontForContentSizeCategory = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setNeedsUpdateConfiguration()
  }

  private var idleBackground: UIColor {
    switch shape {
    case .plain: return .clear
    case .card, .capsule: return palette.card
    case .function: return palette.function
    case .primary: return palette.primary
    }
  }

  override func updateConfiguration() {
    var config = UIButton.Configuration.plain()
    let base = shape == .primary ? palette.primaryText : palette.text
    let foreground = isHighlighted ? palette.pressedText ?? base : base
    let preferredFont = UIFont.preferredFont(forTextStyle: textStyle, compatibleWith: traitCollection)
    let font = preferredFont.withSize(min(preferredFont.pointSize, maximumFontSize ?? preferredFont.pointSize))
    config.title = caption
    config.titleTextAttributesTransformer = .init { attributes in
      var result = attributes
      result.font = font
      result.foregroundColor = foreground
      return result
    }
    config.titleAlignment = .center
    let iconColor = isHighlighted ? palette.pressedText ?? (accentIcon ? palette.icon : palette.text)
      : (accentIcon ? palette.icon : palette.text)
    config.image = symbol.flatMap { UIImage(systemName: $0)?.withTintColor(iconColor, renderingMode: .alwaysOriginal) }
    let symbolSize = min(font.pointSize, KeyboardSurfaceStyle.panelIconLimit)
    config.preferredSymbolConfigurationForImage = .init(font: font.withSize(symbolSize))
    config.imagePlacement = iconAbove ? .top : .leading
    config.imagePadding = KeyboardSurfaceStyle.spacing
    let inset = KeyboardSurfaceStyle.spacing / 2
    config.contentInsets = .init(top: inset, leading: inset, bottom: inset, trailing: inset)
    config.baseForegroundColor = foreground
    let pressed = shape == .primary && palette.pressedText == nil ? KeyboardSurfaceStyle.primaryPressed : palette.pressed
    config.background.backgroundColor = isHighlighted || isSelected ? pressed : (
      idleBackground
    )
    config.cornerStyle = shape == .capsule || shape == .primary ? .capsule : .fixed
    config.background.cornerRadius = shape == .function ? KeyboardSurfaceStyle.keyRadius : KeyboardSurfaceStyle.cardRadius
    configuration = config
    alpha = isEnabled ? 1 : 0.55
  }
}
