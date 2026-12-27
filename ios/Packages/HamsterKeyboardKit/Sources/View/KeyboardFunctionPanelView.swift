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
      .init(action: .ai(.polish), title: "AI 润色", symbol: "wand.and.stars"),
      .init(action: .ai(.reply), title: "AI 回复", symbol: "bubble.left.and.bubble.right"),
      .init(action: .ai(.translate), title: "翻译", symbol: "globe"),
      .init(action: .clipboard, title: "剪贴板", symbol: "doc.on.clipboard"),
      .init(action: .switchLayout(isNineGrid ? .chinese(.lowercased) : .chineseNineGrid),
            title: isNineGrid ? "切到 26 键" : "切到九键", symbol: "keyboard"),
      .init(action: .toggleTraditional, title: "简/繁", symbol: "character",
            detail: isTraditional ? "繁" : "简"),
      .init(action: .voice, title: "语音", symbol: "mic.fill"),
      .init(action: .settings, title: "设置", symbol: "gearshape"),
    ]
  }
}

final class KeyboardFunctionPanelView: UIView {
  private let returnButton = KeyboardSurfaceButton("功能", symbol: "arrow.left", label: "返回键盘，功能",
                                                   textStyle: .headline)
  private var itemButtons: [KeyboardSurfaceButton] = []

  init(items: [KeyboardFunctionPanelItem],
       onSelect: @escaping (KeyboardFunctionPanelItem.Action) -> Void,
       onReturn: @escaping () -> Void) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    returnButton.addAction(UIAction { _ in onReturn() }, for: .touchUpInside)
    let header = KeyboardSurfaceStyle.stack([returnButton, UIView()])
    let grid = KeyboardSurfaceStyle.stack([header], axis: .vertical)
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scroll)
    KeyboardSurfaceStyle.scroll(scroll, content: grid)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: topAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])

    let columns = 4
    var firstRow: UIStackView?
    for start in stride(from: 0, to: items.count, by: columns) {
      let buttons = items[start..<min(start + columns, items.count)].map { item in
        let caption = item.detail.map { item.title + " · " + $0 } ?? item.title
        let button = KeyboardSurfaceButton(caption, symbol: item.symbol, label: item.title,
                                           shape: .card, iconAbove: true, textStyle: .footnote)
        button.accessibilityValue = item.detail
        button.addAction(UIAction { _ in onSelect(item.action) }, for: .touchUpInside)
        return button
      }
      itemButtons.append(contentsOf: buttons)
      let row = KeyboardSurfaceStyle.stack(buttons)
      row.distribution = .fillEqually
      grid.addArrangedSubview(row)
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.cardHeight).isActive = true
      if let firstRow {
        row.heightAnchor.constraint(equalTo: firstRow.heightAnchor).isActive = true
      } else {
        firstRow = row
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setStyle(_ style: KeyboardSurfaceStyle) {
    backgroundColor = style.background
    returnButton.palette = style
    itemButtons.forEach { $0.palette = style }
  }
}
