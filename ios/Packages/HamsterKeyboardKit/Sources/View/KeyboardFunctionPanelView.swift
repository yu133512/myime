import HamsterKit
import UIKit

struct KeyboardFunctionPanelItem: Equatable {
  enum Action: Equatable {
    case settings
    case clipboard
    case voice
    case ai(AIAction)
    case switchLayout(KeyboardType)
    case toggleTraditional
  }

  let action: Action
  let title: String
  let symbol: String
  var detail: String? = nil

  static func items(for chineseLayout: KeyboardType, isTraditional: Bool) -> [Self] {
    let isNineGrid = chineseLayout.isChineseNineGrid
    return [
      .init(action: .settings, title: "设置", symbol: "gearshape"),
      .init(action: .switchLayout(isNineGrid ? .chinese(.lowercased) : .chineseNineGrid),
            title: isNineGrid ? "切换到 26 键" : "切换到九键", symbol: "keyboard"),
      .init(action: .toggleTraditional, title: "简繁切换", symbol: "character",
            detail: isTraditional ? "繁" : "简"),
      .init(action: .clipboard, title: "剪贴板", symbol: "doc.on.clipboard"),
      .init(action: .voice, title: "语音", symbol: "mic.fill"),
      .init(action: .ai(.polish), title: "AI 润色", symbol: "wand.and.stars"),
      .init(action: .ai(.reply), title: "AI 回复", symbol: "bubble.left.and.bubble.right"),
    ]
  }
}

final class KeyboardFunctionPanelView: UIView {
  private var itemButtons: [UIButton] = []
  private let returnButton = UIButton(type: .system)

  init(items: [KeyboardFunctionPanelItem],
       onSelect: @escaping (KeyboardFunctionPanelItem.Action) -> Void,
       onReturn: @escaping () -> Void) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    var back = UIButton.Configuration.plain()
    back.image = UIImage(systemName: "chevron.left")
    back.title = "返回"
    back.imagePadding = 4
    returnButton.configuration = back
    returnButton.accessibilityLabel = "返回键盘"
    returnButton.addAction(UIAction { _ in onReturn() }, for: .touchUpInside)
    returnButton.translatesAutoresizingMaskIntoConstraints = false
    addSubview(returnButton)

    let grid = UIStackView()
    grid.axis = .vertical
    grid.spacing = 6
    grid.translatesAutoresizingMaskIntoConstraints = false
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(grid)
    addSubview(scroll)

    let columns = 4
    for start in stride(from: 0, to: items.count, by: columns) {
      let row = UIStackView()
      row.spacing = 6
      row.distribution = .fillEqually
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
      for item in items[start..<min(start + columns, items.count)] {
        let button = UIButton(type: .system)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 6
        configuration.title = item.title
        configuration.subtitle = item.detail
        configuration.image = UIImage(systemName: item.symbol)
        configuration.preferredSymbolConfigurationForImage = .init(font: .systemFont(ofSize: 21))
        configuration.imagePlacement = .top
        configuration.imagePadding = 4
        configuration.titleAlignment = .center
        configuration.contentInsets = .init(top: 8, leading: 2, bottom: 8, trailing: 2)
        button.configuration = configuration
        button.accessibilityLabel = item.title
        if let detail = item.detail {
          button.accessibilityValue = "当前：" + detail
        }
        button.addAction(UIAction { _ in onSelect(item.action) }, for: .touchUpInside)
        row.addArrangedSubview(button)
        itemButtons.append(button)
      }
      while row.arrangedSubviews.count < columns {
        row.addArrangedSubview(UIView())
      }
      grid.addArrangedSubview(row)
    }

    NSLayoutConstraint.activate([
      returnButton.topAnchor.constraint(equalTo: topAnchor, constant: 3),
      returnButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
      scroll.topAnchor.constraint(equalTo: returnButton.bottomAnchor, constant: 6),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 3),
      grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -3),
      grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -3),
      grid.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -6),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setStyle(_ style: CandidateBarStyle) {
    returnButton.tintColor = style.toolbarButtonFrontColor
    for button in itemButtons {
      button.configuration?.baseForegroundColor = style.toolbarButtonFrontColor
      button.configuration?.baseBackgroundColor = style.toolbarButtonBackgroundColor
    }
  }
}
