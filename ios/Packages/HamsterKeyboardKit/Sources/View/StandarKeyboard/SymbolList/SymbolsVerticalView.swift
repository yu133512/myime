//
//  SymbolsVerticalView.swift
//
//
//  Created by morse on 2023/9/6.
//

import HamsterUIKit
import UIKit

/// 垂直划动符号列表
class SymbolsVerticalView: NibLessView {
  typealias InitDataBuilder = (UICollectionViewDiffableDataSource<Int, String>) -> Void

  // MARK: - Properties

  override class var layerClass: AnyClass {
    CAShapeLayer.self
  }

  private var shapeLayer: CAShapeLayer!
  private var style: NonStandardKeyboardStyle
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let dataBuilder: InitDataBuilder
  private let rowsPerPage: Int?

  public var diffalbeDataSource: UICollectionViewDiffableDataSource<Int, String> {
    symbolsVerticalListView.diffalbeDataSource
  }

  private var collectionDelegateBuilder: () -> UICollectionViewDelegate

  /// 符号列表视图
  private lazy var symbolsVerticalListView: SymbolsVerticalListView = {
    let view = SymbolsVerticalListView(style: style, keyboardContext: keyboardContext, actionHandler: actionHandler, dataBuilder: dataBuilder, rowsPerPage: rowsPerPage)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.delegate = collectionDelegateBuilder()
    return view
  }()

  // MARK: - Initialization

  init(
    style: NonStandardKeyboardStyle,
    keyboardContext: KeyboardContext,
    actionHandler: KeyboardActionHandler,
    dataBuilder: @escaping InitDataBuilder,
    rowsPerPage: Int? = nil,
    collectionDelegateBuilder: @escaping () -> UICollectionViewDelegate
  ) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.dataBuilder = dataBuilder
    self.collectionDelegateBuilder = collectionDelegateBuilder
    self.rowsPerPage = rowsPerPage

    super.init(frame: .zero)

    self.shapeLayer = layer as? CAShapeLayer

    setupView()
    setupAppearance()
  }

  override func constructViewHierarchy() {
    addSubview(symbolsVerticalListView)
  }

  override func activateViewConstraints() {
    symbolsVerticalListView.fillSuperview()
  }

  func setupView() {
    constructViewHierarchy()
    activateViewConstraints()
  }

  override func setupAppearance() {
    shapeLayer.fillColor = style.shadowColor.resolvedColor(with: traitCollection).cgColor
    shapeLayer.path = bounds.isEmpty ? nil : underPath.cgPath
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    setupAppearance()
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    self.symbolsVerticalListView.setStyle(style)

    setupAppearance()
  }

  func scrollToStart() {
    symbolsVerticalListView.setContentOffset(.zero, animated: false)
  }

  /// 底部深色样式路径
  var underPath: UIBezierPath {
    CAShapeLayer.underPath(size: CGSize(width: frame.size.width, height: frame.size.height + KeyboardSurfaceStyle.keyEdge), cornerRadius: style.cornerRadius)
  }
}

private class SymbolsVerticalListView: UICollectionView {
  typealias InitDataBuilder = (UICollectionViewDiffableDataSource<Int, String>) -> Void

  // MARK: - Properties

  private var style: NonStandardKeyboardStyle
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let dataBuilder: InitDataBuilder

  private let rowsPerPage: Int?

  public var diffalbeDataSource: UICollectionViewDiffableDataSource<Int, String>!

  // MARK: - Initialization

  init(style: NonStandardKeyboardStyle, keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler, dataBuilder: @escaping InitDataBuilder, rowsPerPage: Int?) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    let listLayout = UICollectionViewCompositionalLayout(sectionProvider: { _, layoutEnvironment in
      var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
      configuration.backgroundColor = .clear
      configuration.separatorConfiguration.color = .secondarySystemFill
      let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: layoutEnvironment)
      section.contentInsets = .zero
      section.interGroupSpacing = .zero
      return section
    })
    self.dataBuilder = dataBuilder
    self.rowsPerPage = rowsPerPage
    let layout: UICollectionViewLayout = rowsPerPage.map { SymbolPageLayout(rowsPerPage: $0) as UICollectionViewLayout } ?? listLayout

    super.init(frame: .zero, collectionViewLayout: layout)
    if rowsPerPage != nil { contentInsetAdjustmentBehavior = .never }

    self.diffalbeDataSource = makeDataSource()
    self.showsVerticalScrollIndicator = false

    setupAppearance()
    dataBuilder(diffalbeDataSource)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setupAppearance() {
    self.backgroundColor = style.backgroundColor
    if let color = style.borderColor {
      self.layer.borderColor = color.cgColor
      self.layer.borderWidth = 1
    }

    layer.cornerRadius = style.cornerRadius
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    setupAppearance()
    var snapshot = diffalbeDataSource.snapshot()
    snapshot.reconfigureItems(snapshot.itemIdentifiers)
    diffalbeDataSource.apply(snapshot, animatingDifferences: false)
  }

  // MARK: - Functional

  func symbolCellRegistration() -> UICollectionView.CellRegistration<SymbolCell, String> {
    UICollectionView.CellRegistration { [unowned self] cell, _, item in
      cell.updateWithSymbol(item, style: style)
      cell.usesFixedHeight = rowsPerPage != nil
    }
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
    let cellRegistration = symbolCellRegistration()
    return UICollectionViewDiffableDataSource(collectionView: self) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: item)
    }
  }
}

/// Divides the visible rail into equally sized rows, leaving additional rows scrollable.
private final class SymbolPageLayout: UICollectionViewFlowLayout {
  private let rowsPerPage: Int

  init(rowsPerPage: Int) {
    self.rowsPerPage = rowsPerPage
    super.init()
    minimumLineSpacing = 0
    minimumInteritemSpacing = 0
    estimatedItemSize = .zero
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func prepare() {
    if let size = collectionView?.bounds.size, size.width > 0, size.height > 0 {
      let size = CGSize(width: size.width, height: size.height / CGFloat(rowsPerPage))
      if itemSize != size { itemSize = size }
    }
    super.prepare()
  }

  override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
    collectionView?.bounds.size != newBounds.size
  }
}
