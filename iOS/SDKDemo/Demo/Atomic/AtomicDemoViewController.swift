import Combine
import TmkTranslationSDK
import UIKit

/// Renders Atomic state and forwards user intentions; the ViewModel owns all resources.
final class AtomicDemoViewController: UIViewController, UITextViewDelegate,
  UIGestureRecognizerDelegate, UIAdaptivePresentationControllerDelegate
{
  private let viewModel: AtomicDemoViewModel
  private var subscriptions = Set<AnyCancellable>()
  private var sourceRevision: UInt64?
  private var translatedRevision: UInt64?
  private let workspaceScroll = UIScrollView()
  private let sourceText = UITextView()
  private let mtInputCount = UILabel()
  private let mtInputHint = UILabel()
  private let translatedText = UITextView()
  private var placeholders: [(UILabel, UITextView)] = []
  private let sourceLanguage = UILabel()
  private let targetLanguage = UILabel()
  private let setupSummary = UILabel()
  private let runtimeStatus = UILabel()
  private let capabilityButtons = [UIButton(type: .system), UIButton(type: .system), UIButton(type: .system)]
  private let sourceStopSpeaker = UIButton(type: .system)
  private let targetStopSpeaker = UIButton(type: .system)
  private let sourceActions = UIStackView()
  private let status = UILabel()
  private let objectStack = UIStackView()
  private var objectSnapshot = ""
  private var modelProgressViews = [String: (DemoModelProgressRingView, UILabel)]()
  private let streamButton = UIButton(type: .system)
  private let synthesisProgress = UIProgressView(progressViewStyle: .default)
  private let synthesisProgressLabel = UILabel()
  private let synthesisPlaybackHint = UILabel()
  private let cancelRecognitionButton = UIButton(type: .system)
  private let mic = UIButton(type: .system)
  private let translateButton = UIButton(type: .system)
  private let sourceSpeaker = UIButton(type: .system)
  private let targetSpeaker = UIButton(type: .system)
  private let downloadButton = UIButton(type: .system)
  private let swapButton = UIButton(type: .system)
  private let quickSetupButton = UIButton(type: .system)
  private let objectsButton = UIButton(type: .system)
  private let sourceObjectStatus = UILabel()
  private let targetObjectStatus = UILabel()
  private let managementStatus = UILabel()
  private let managementStack = UIStackView()
  private weak var sourceCard: UIStackView?
  private weak var targetCard: UIStackView?


  init(
    mode: TmkAtomicMode = .all, source: String, target: String, useRoom: Bool = false,
    environment: AtomicDemoEnvironment = .live(), modelServices: AtomicDemoModelServices = .live
  ) {
    viewModel = AtomicDemoViewModel(
      mode: mode, source: source, target: target, useRoom: useRoom, environment: environment,
      modelServices: modelServices)
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError("Use init(mode:source:target:)") }
  override func viewDidLoad() {
    super.viewDidLoad()
    setupUI()
    bind()
  }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let stackedActions = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
    sourceActions.axis = stackedActions ? .vertical : .horizontal
    sourceActions.alignment = stackedActions ? .fill : .center
    // 导航栏可能继承宿主的深色外观，颜色按本页面实际 trait 解析。
    (navigationItem.titleView as? UILabel)?.textColor = UIColor.label.resolvedColor(with: view.traitCollection)
    navigationItem.rightBarButtonItem?.tintColor = UIColor.systemBlue.resolvedColor(with: view.traitCollection)
    // 导航栏独立推断外观时，也让标题遵循当前页面的系统明暗色。
    navigationItem.titleView?.overrideUserInterfaceStyle = traitCollection.userInterfaceStyle
    navigationItem.rightBarButtonItem?.image = UIImage(systemName: "info.circle")?.withTintColor(
      UIColor.systemBlue.resolvedColor(with: view.traitCollection), renderingMode: .alwaysOriginal)
  }
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory
      || (isViewLoaded && traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection)) {
      objectSnapshot = ""
      render(viewModel.state)
    }
  }
  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if isBeingDismissed || navigationController?.isBeingDismissed == true || isMovingFromParent {
      viewModel.close()
    }
  }
  private func bind() {
    // SDK and permission callbacks already arrive on main. Keep their immediate rendering order.
    viewModel.$state.sink { [weak self] state in self?.render(state) }.store(in: &subscriptions)
    viewModel.event.sink { [weak self] event in
      guard let self else { return }
      switch event {
      case .prompt(let message): self.showError(message)
      case .endSourceEditing: self.sourceText.resignFirstResponder()
      }
    }.store(in: &subscriptions)
  }
  func textViewDidChange(_ textView: UITextView) {
    updatePlaceholders()
    if textView === sourceText { viewModel.setSourceText(textView.text ?? "") }
  }
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
    -> Bool
  {
    guard let touchedView = touch.view else { return false }
    return touchedView !== sourceText && !touchedView.isDescendant(of: sourceText)
  }
  @objc private func dismissKeyboard() { view.endEditing(true) }
  private func setupUI() {
    title = "原子能力 · \(viewModel.state.mode)"
    view.backgroundColor = .systemGroupedBackground
    view.tintColor = .systemBlue
    let appearance = UINavigationBarAppearance()
    appearance.configureWithOpaqueBackground()
    appearance.backgroundColor = .systemGroupedBackground
    appearance.shadowColor = .clear
    navigationItem.standardAppearance = appearance
    navigationItem.scrollEdgeAppearance = appearance
    navigationItem.compactAppearance = appearance
    let navigationTitle = UILabel()
    navigationTitle.text = "原子能力 · \(viewModel.state.mode)"
    navigationTitle.font = .preferredFont(forTextStyle: .headline)
    navigationTitle.adjustsFontForContentSizeCategory = true
    navigationTitle.textColor = .label
    navigationItem.titleView = navigationTitle
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      image: UIImage(systemName: "info.circle"), style: .plain, target: self, action: #selector(statusTapped))
    navigationItem.rightBarButtonItem?.accessibilityLabel = "状态详情"
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      title: "关闭", style: .plain, target: self, action: #selector(closeTapped))
    let outsideTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
    outsideTap.cancelsTouchesInView = false
    outsideTap.delegate = self
    view.addGestureRecognizer(outsideTap)
    let scroll = workspaceScroll
    scroll.translatesAutoresizingMaskIntoConstraints = false
    let controls = UIStackView()
    controls.accessibilityIdentifier = "atomic-workspace"
    controls.axis = .vertical
    controls.spacing = 6
    controls.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scroll)
    scroll.addSubview(controls)
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
      controls.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 12),
      controls.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -12),
      controls.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
      controls.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
      controls.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -24),
    ])
    // 优先为首屏操作保留高度；键盘和大字号场景仍可整体滚动。
    let viewportFit = controls.heightAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor, constant: -20)
    viewportFit.priority = UILayoutPriority(999)
    viewportFit.isActive = true
    for label in [sourceLanguage, targetLanguage] {
      label.font = .preferredFont(forTextStyle: .subheadline)
      label.adjustsFontForContentSizeCategory = true
      label.textColor = .label
      label.lineBreakMode = .byTruncatingTail
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    targetLanguage.textAlignment = .right
    swapButton.setImage(UIImage(systemName: "arrow.left.arrow.right"), for: .normal)
    swapButton.accessibilityLabel = "交换语向"
    swapButton.accessibilityHint = "复用当前通道"
    swapButton.addTarget(self, action: #selector(swapTapped), for: .touchUpInside)
    NSLayoutConstraint.activate([
      swapButton.widthAnchor.constraint(equalToConstant: 44),
      swapButton.heightAnchor.constraint(equalToConstant: 44),
    ])
    let languageRow = UIStackView(arrangedSubviews: [sourceLanguage, swapButton, targetLanguage])
    languageRow.accessibilityIdentifier = "atomic-languages"
    languageRow.alignment = .center
    languageRow.backgroundColor = .secondarySystemGroupedBackground
    languageRow.layer.cornerRadius = 22
    languageRow.isLayoutMarginsRelativeArrangement = true
    languageRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
    sourceLanguage.widthAnchor.constraint(equalTo: targetLanguage.widthAnchor).isActive = true
    controls.addArrangedSubview(languageRow)
    status.numberOfLines = 0
    status.textAlignment = .center
    status.font = .preferredFont(forTextStyle: .footnote)
    status.adjustsFontForContentSizeCategory = true
    setupSummary.numberOfLines = 0
    setupSummary.textAlignment = .center
    setupSummary.font = .preferredFont(forTextStyle: .caption2)
    setupSummary.adjustsFontForContentSizeCategory = true
    setupSummary.textColor = .secondaryLabel
    let setupLabels = UIStackView(arrangedSubviews: [status, setupSummary])
    setupLabels.axis = .vertical
    setupLabels.spacing = 2
    setupLabels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    configure(quickSetupButton, title: "一键就绪", symbol: "checkmark.circle", action: #selector(quickSetupTapped))
    quickSetupButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    quickSetupButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
    objectsButton.addTarget(self, action: #selector(objectsTapped), for: .touchUpInside)
    objectsButton.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
    objectsButton.titleLabel?.adjustsFontForContentSizeCategory = true
    objectsButton.titleLabel?.numberOfLines = 2
    objectsButton.titleLabel?.textAlignment = .center
    objectsButton.titleLabel?.lineBreakMode = .byWordWrapping
    objectsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    objectsButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    objectsButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let preparationRow = UIStackView(arrangedSubviews: [setupLabels, objectsButton, quickSetupButton])
    preparationRow.distribution = .fillEqually
    preparationRow.accessibilityIdentifier = "atomic-preparation"
    preparationRow.alignment = .center
    preparationRow.spacing = 8
    controls.addArrangedSubview(preparationRow)
    let chips = UIStackView(arrangedSubviews: capabilityButtons)
    chips.accessibilityIdentifier = "atomic-capabilities"
    chips.distribution = .fillEqually
    chips.spacing = 6
    for chip in capabilityButtons {
      chip.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      chip.addTarget(self, action: #selector(objectsTapped), for: .touchUpInside)
    }
    controls.addArrangedSubview(chips)
    for text in [sourceText, translatedText] {
      text.font = .preferredFont(forTextStyle: .title3)
      text.adjustsFontForContentSizeCategory = true
      text.backgroundColor = .clear
      text.textColor = .label
      text.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
      let preferredHeight = text.heightAnchor.constraint(equalToConstant: 126)
      preferredHeight.priority = .defaultHigh
      preferredHeight.isActive = true
      text.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
      text.isScrollEnabled = true
    }
    sourceText.accessibilityLabel = "原文输入"
    translatedText.accessibilityLabel = "译文"
    addPlaceholder("输入文字，或开始语音识别", to: sourceText)
    addPlaceholder("译文将显示在这里", to: translatedText)
    sourceText.delegate = self
    translatedText.isEditable = false
    configure(mic, title: "ASR 识别", symbol: "mic.fill", action: #selector(micTapped))
    configure(sourceSpeaker, title: "TTS 原文", symbol: "speaker.wave.2", action: #selector(sourceSpeechTapped))
    sourceSpeaker.accessibilityLabel = "播放原文"
    configure(cancelRecognitionButton, title: "取消", symbol: "xmark", action: #selector(cancelRecognitionTapped))
    cancelRecognitionButton.accessibilityLabel = "取消本轮识别"
    for (stop, label) in [(sourceStopSpeaker, "停止原文合成和播放"), (targetStopSpeaker, "停止译文合成和播放")] {
      stop.setImage(UIImage(systemName: "speaker.slash"), for: .normal)
      stop.tintColor = .systemBlue
      stop.accessibilityLabel = label
      stop.addTarget(self, action: #selector(stopSpeechTapped), for: .touchUpInside)
      stop.widthAnchor.constraint(equalToConstant: 44).isActive = true
      stop.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }
    let sourceSpeech = UIStackView(arrangedSubviews: [sourceSpeaker, sourceStopSpeaker])
    sourceSpeech.accessibilityIdentifier = "atomic-source-tts"
    sourceSpeech.spacing = 8
    sourceSpeech.alignment = .center
    sourceSpeech.setContentCompressionResistancePriority(.required, for: .horizontal)
    let recognitionActions = UIStackView(arrangedSubviews: [mic, cancelRecognitionButton])
    recognitionActions.spacing = 4
    recognitionActions.alignment = .center
    recognitionActions.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    mic.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    mic.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    cancelRecognitionButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    for group in [recognitionActions, UIView(), sourceSpeech] { sourceActions.addArrangedSubview(group) }
    sourceActions.alignment = .center
    sourceActions.spacing = 4
    let sourceCard = textCard(title: "原文", text: sourceText, actions: sourceActions, detail: sourceObjectStatus)
    sourceCard.accessibilityIdentifier = "atomic-source-card"
    mtInputCount.font = .preferredFont(forTextStyle: .caption1)
    mtInputCount.accessibilityIdentifier = "atomic-mt-input-count"
    mtInputHint.font = .preferredFont(forTextStyle: .footnote)
    mtInputHint.adjustsFontForContentSizeCategory = true
    mtInputHint.textColor = .systemRed
    mtInputHint.numberOfLines = 0
    // 先保留提示的完整高度，空间不足时由工作区整体滚动。
    mtInputHint.setContentCompressionResistancePriority(.required, for: .vertical)
    mtInputHint.accessibilityIdentifier = "atomic-mt-input-hint"
    sourceCard.insertArrangedSubview(mtInputCount, at: 1)
    sourceCard.insertArrangedSubview(mtInputHint, at: 3)
    self.sourceCard = sourceCard
    controls.addArrangedSubview(sourceCard)
    configure(translateButton, title: "MT 翻译", symbol: "character.bubble", action: #selector(translateTapped))
    translateButton.accessibilityIdentifier = "atomic-translate"
    controls.addArrangedSubview(translateButton)
    configure(targetSpeaker, title: "TTS 播放", symbol: "speaker.wave.2", action: #selector(targetSpeechTapped))
    targetSpeaker.accessibilityLabel = "播放译文"
    synthesisProgressLabel.font = .preferredFont(forTextStyle: .caption2)
    synthesisProgressLabel.adjustsFontForContentSizeCategory = true
    synthesisProgressLabel.textColor = .secondaryLabel
    synthesisProgressLabel.numberOfLines = 0
    synthesisPlaybackHint.text = "合成进度不代表播放完成"
    synthesisPlaybackHint.font = .preferredFont(forTextStyle: .caption2)
    synthesisPlaybackHint.adjustsFontForContentSizeCategory = true
    synthesisPlaybackHint.textColor = .secondaryLabel
    synthesisPlaybackHint.numberOfLines = 0
    synthesisProgress.accessibilityLabel = "TTS 合成进度"
    let targetSpeech = UIStackView(arrangedSubviews: [targetSpeaker, targetStopSpeaker])
    targetSpeech.accessibilityIdentifier = "atomic-target-tts"
    targetSpeech.spacing = 8
    targetSpeech.alignment = .center
    let targetActions = UIStackView(arrangedSubviews: [UIView(), targetSpeech])
    targetActions.alignment = .center
    streamButton.accessibilityIdentifier = "atomic-stream-control"
    streamButton.accessibilityLabel = "流式TTS"
    streamButton.addTarget(self, action: #selector(streamChanged), for: .touchUpInside)
    streamButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    streamButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    streamButton.setContentHuggingPriority(.required, for: .horizontal)
    streamButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    let targetCard = textCard(title: "译文", text: translatedText, actions: targetActions,
      detail: targetObjectStatus, headerAccessory: streamButton)
    targetCard.accessibilityIdentifier = "atomic-target-card"
    self.targetCard = targetCard
    targetCard.addArrangedSubview(synthesisProgressLabel)
    targetCard.addArrangedSubview(synthesisProgress)
    targetCard.addArrangedSubview(synthesisPlaybackHint)
    controls.addArrangedSubview(targetCard)
    sourceText.heightAnchor.constraint(equalTo: translatedText.heightAnchor).isActive = true
    runtimeStatus.font = .preferredFont(forTextStyle: .caption2)
    runtimeStatus.textColor = .secondaryLabel
    runtimeStatus.numberOfLines = 2
    runtimeStatus.textAlignment = .center
    runtimeStatus.adjustsFontForContentSizeCategory = true
    controls.addArrangedSubview(runtimeStatus)
    managementStack.axis = .vertical
    managementStack.spacing = 12
    let hint = UILabel()
    hint.text = "直接创建对象会自动准备所需环境；也可选择范围后一键就绪。模型下载和对象创建独立，原文播放需创建原文 TTS。"
    hint.numberOfLines = 0
    hint.font = .preferredFont(forTextStyle: .caption1)
    hint.textColor = .secondaryLabel
    managementStack.addArrangedSubview(hint)
    configure(downloadButton, title: "下载所选模型", symbol: "arrow.down", action: #selector(downloadTapped))
    managementStack.addArrangedSubview(downloadButton)
    managementStatus.numberOfLines = 0
    managementStatus.font = .preferredFont(forTextStyle: .caption1)
    managementStack.addArrangedSubview(managementStatus)
    objectStack.axis = .vertical
    objectStack.spacing = 8
    managementStack.addArrangedSubview(objectStack)
    render(viewModel.state)
  }
  private func textCard(title: String, text: UITextView, actions: UIStackView, detail: UILabel,
    headerAccessory: UIView? = nil) -> UIStackView {
    let heading = UILabel()
    heading.text = title
    heading.font = .preferredFont(forTextStyle: .subheadline)
    heading.adjustsFontForContentSizeCategory = true
    detail.font = .preferredFont(forTextStyle: .caption2)
    detail.adjustsFontForContentSizeCategory = true
    detail.textColor = .secondaryLabel
    detail.textAlignment = .right
    detail.numberOfLines = 0
    detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let header = UIStackView(arrangedSubviews: [heading, UIView(), detail] + (headerAccessory.map { [$0] } ?? []))
    header.spacing = 6
    header.alignment = .center
    header.setContentCompressionResistancePriority(.required, for: .vertical)
    heading.setContentCompressionResistancePriority(.required, for: .vertical)
    detail.setContentCompressionResistancePriority(.required, for: .vertical)
    let card = UIStackView(arrangedSubviews: [header, text, actions])
    card.axis = .vertical
    card.spacing = 2
    card.backgroundColor = .secondarySystemGroupedBackground
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.isLayoutMarginsRelativeArrangement = true
    card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 12)
    return card
  }
  private func languageName(_ code: String) -> String {
    let language = code.split(separator: "-").first.map(String.init) ?? code
    return Locale(identifier: code).localizedString(forLanguageCode: language) ?? code
  }
  private func button(_ title: String, _ action: Selector) -> UIButton {
    let b = UIButton(type: .system)
    b.setTitle(title, for: .normal)
    b.addTarget(self, action: action, for: .touchUpInside)
    return b
  }
  private func configure(_ b: UIButton, title: String, symbol: String, action: Selector) {
    updateLoading(b, title: title, symbol: symbol, loading: false)
    b.addTarget(self, action: action, for: .touchUpInside)
    b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
  }
  private func addPlaceholder(_ message: String, to textView: UITextView) {
    let label = UILabel()
    label.text = message
    label.font = textView.font
    label.textColor = .placeholderText
    label.numberOfLines = 0
    label.isUserInteractionEnabled = false
    label.isAccessibilityElement = false
    label.translatesAutoresizingMaskIntoConstraints = false
    textView.addSubview(label)
    let inset = textView.textContainerInset
    let padding = textView.textContainer.lineFragmentPadding
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: textView.contentLayoutGuide.topAnchor, constant: inset.top),
      label.leadingAnchor.constraint(equalTo: textView.frameLayoutGuide.leadingAnchor, constant: inset.left + padding),
      label.trailingAnchor.constraint(equalTo: textView.frameLayoutGuide.trailingAnchor, constant: -inset.right - padding),
    ])
    textView.accessibilityHint = message
    placeholders.append((label, textView))
    updatePlaceholders()
  }
  private func updatePlaceholders() {
    for (label, textView) in placeholders { label.isHidden = !textView.text.isEmpty }
  }
  // SDK/display updates follow the newest text. User edits keep UITextView's own caret behavior.
  private func setDisplayText(_ text: String, in textView: UITextView) {
    guard !viewModel.state.closed else { return }
    textView.text = text
    updatePlaceholders()
    view.layoutIfNeeded()
    textView.layoutIfNeeded()
    if text.isEmpty {
      textView.setContentOffset(
        CGPoint(x: 0, y: -textView.adjustedContentInset.top), animated: false)
    } else {
      textView.scrollRangeToVisible(NSRange(location: text.utf16.count, length: 0))
    }
  }
  func render(_ state: AtomicDemoViewState) {
    guard isViewLoaded, !state.closed else { return }
    if sourceRevision != state.sourceTextRevision {
      sourceRevision = state.sourceTextRevision
      setDisplayText(state.sourceText, in: sourceText)
    }
    if translatedRevision != state.translatedTextRevision {
      translatedRevision = state.translatedTextRevision
      setDisplayText(state.translatedText, in: translatedText)
    }
    sourceLanguage.text = languageName(state.sourceLanguage)
    targetLanguage.text = languageName(state.targetLanguage)
    renderObjects(state)
    streamButton.isEnabled = !state.synthesis.busy
    streamButton.accessibilityValue = state.stream ? "已开启" : "已关闭"
    streamButton.accessibilityTraits = state.stream ? [.button, .selected] : [.button]
    var streamConfiguration = UIButton.Configuration.plain()
    streamConfiguration.title = "流式TTS"
    let streamColor: UIColor = state.synthesis.busy ? .secondaryLabel : .systemBlue
    streamConfiguration.baseForegroundColor = streamColor
    streamConfiguration.image = UIImage(systemName: state.stream ? "checkmark.square" : "square",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular, scale: .medium))?
      .withTintColor(streamColor.resolvedColor(with: traitCollection), renderingMode: .alwaysOriginal)
    streamConfiguration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 20)
    streamConfiguration.imagePadding = 4
    streamConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
    let streamFont = UIFont.preferredFont(forTextStyle: .caption1)
    streamConfiguration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = streamFont
      return attributes
    }
    streamButton.configuration = streamConfiguration
    cancelRecognitionButton.isEnabled = state.hasRecognition || state.preparingRecognition
    cancelRecognitionButton.isHidden = !cancelRecognitionButton.isEnabled
    let allSelectedReady = state.selectedCount > 0 && state.selectedReadyCount == state.selectedCount
    status.text = state.setupBusy ? "对象准备中" : allSelectedReady ? "所选对象已就绪" : "对象状态"
    setupSummary.text = "\(state.selectedReadyCount)/\(state.selectedCount) 项就绪"
    managementStatus.text = state.status
    runtimeStatus.text = state.status
    updateLoading(quickSetupButton, title: state.setupBusy ? "就绪中…" : allSelectedReady ? "已就绪" : "一键就绪",
      symbol: "checkmark.circle", loading: state.setupBusy)
    for (index, capability) in ["ASR", "MT", "TTS"].enumerated() {
      let button = capabilityButtons[index]
      let phase = !state.supports(capability) ? "未启用" : capability == "MT"
        ? state.objectPhase(capability, target: state.targetLanguage)
        : state.objectPhase(capability, source: capability == "TTS" ? state.targetLanguage : state.sourceLanguage)
      let available = phase == "可用" || phase == "使用中"
      var config = UIButton.Configuration.tinted()
      config.title = "\(capability) \(phase)"
      config.baseBackgroundColor = available ? .systemBlue : .secondarySystemFill
      config.baseForegroundColor = available ? .systemBlue : .secondaryLabel
      config.cornerStyle = .capsule
      config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
        var attributes = attributes
        attributes.font = UIFont.preferredFont(forTextStyle: .caption1)
        return attributes
      }
      button.configuration = config
      button.accessibilityLabel = "\(capability) \(phase)，管理对象"
      button.isEnabled = !state.setupBusy
    }
    quickSetupButton.isEnabled = !state.setupBusy && state.selectedCount > 0 && state.selectedReadyCount < state.selectedCount
    objectsButton.setTitle("对象管理", for: .normal)
    let supportsMT = state.supports("MT")
    let hint = supportsMT ? state.mtInputHint : nil
    let shouldRevealMtInputHint = hint != nil && hint != mtInputHint.text
    mtInputCount.text = state.mtInputCountLabel
    mtInputCount.textColor = hint == nil ? .secondaryLabel : .systemRed
    mtInputCount.isHidden = !supportsMT
    mtInputHint.text = hint
    mtInputHint.isHidden = hint == nil
    sourceObjectStatus.text = "\(languageName(state.sourceLanguage)) · TTS \(state.objectPhase("TTS", source: state.sourceLanguage))"
    targetObjectStatus.text = "\(languageName(state.targetLanguage)) · TTS \(state.objectPhase("TTS", source: state.targetLanguage))"
    let canStopSynthesis = state.synthesis.busy || state.synthesisTerminal != nil
    sourceStopSpeaker.isEnabled = canStopSynthesis && state.synthesisIsSource
    targetStopSpeaker.isEnabled = canStopSynthesis && !state.synthesisIsSource
    synthesisProgressLabel.text = state.synthesisProgressLabel
    synthesisProgress.progress = state.synthesisProgress ?? 0
    synthesisProgress.isHidden = state.synthesisProgress == nil
    synthesisProgressLabel.isHidden = !state.synthesis.busy && state.synthesisTerminal == nil && state.synthesisProgress == nil
    synthesisPlaybackHint.isHidden = synthesisProgressLabel.isHidden
    let synthesisCard = state.synthesisIsSource ? sourceCard : targetCard
    if let synthesisCard, synthesisProgressLabel.superview !== synthesisCard {
      for progressView in [synthesisProgressLabel as UIView, synthesisProgress, synthesisPlaybackHint] {
        (progressView.superview as? UIStackView)?.removeArrangedSubview(progressView)
        progressView.removeFromSuperview()
        synthesisCard.addArrangedSubview(progressView)
      }
    }
    mic.tintColor = state.supports("ASR") ? .systemBlue : .tertiaryLabel
    translateButton.tintColor = state.supports("MT") ? .systemBlue : .tertiaryLabel
    sourceSpeaker.tintColor = state.supports("TTS") ? .systemBlue : .tertiaryLabel
    targetSpeaker.tintColor = sourceSpeaker.tintColor
    let recognitionTitle = state.preparingRecognition ? "取消准备" : state.recording ? "ASR 停止" : state.hasRecognition ? "识别结束中…" : "ASR 识别"
    updateLoading(mic, title: recognitionTitle, symbol: state.microphoneSymbol, loading: false)
    mic.accessibilityLabel = recognitionTitle

    updateLoading(
      translateButton, title: state.translation.loading ? "翻译中…" : "MT 翻译", symbol: "character.bubble",
      loading: state.translation.loading)
    updateLoading(
      sourceSpeaker, title: state.synthesis.loading && state.synthesisIsSource ? "合成中…" : "TTS 原文",
      symbol: "speaker.wave.2.fill", loading: state.synthesis.loading && state.synthesisIsSource)
    updateLoading(
      targetSpeaker, title: state.synthesis.loading && !state.synthesisIsSource ? "合成中…" : "TTS 播放",
      symbol: "speaker.wave.2.fill", loading: state.synthesis.loading && !state.synthesisIsSource)
    sourceText.isEditable = !state.requestBusy && !state.hasRecognition
    swapButton.isEnabled = state.canSwap
    mic.isEnabled = state.canUseMicrophone && state.objectReady("ASR")
      && (!state.setupBusy || state.recording || state.preparingRecognition)
    translateButton.isEnabled = state.canTranslate && !state.setupBusy
      && state.objectReady("MT", target: state.targetLanguage)
      && !state.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    sourceSpeaker.isEnabled = state.canSpeak && !state.setupBusy
      && state.objectReady("TTS", source: state.sourceLanguage)
      && !state.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    targetSpeaker.isEnabled = state.canSpeak && !state.setupBusy
      && state.objectReady("TTS", source: state.targetLanguage)
      && !state.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    for control in [mic, translateButton, sourceSpeaker, targetSpeaker] {
      control.tintColor = control.isEnabled ? .systemBlue : .tertiaryLabel
    }
    updateLoading(downloadButton, title: state.downloading ? "取消下载" : "下载所选模型",
      symbol: state.downloading ? "xmark.circle" : "arrow.down", loading: false)
    downloadButton.isEnabled = state.downloading || !state.setupBusy
    if shouldRevealMtInputHint {
      // 等滚动区更新内容尺寸，再把新提示完整滚进视口。同一提示期间保留手动滚动位置。
      view.layoutIfNeeded()
      let hintFrame = mtInputHint.convert(mtInputHint.bounds, to: workspaceScroll)
      workspaceScroll.scrollRectToVisible(hintFrame, animated: false)
    }
  }
  private func renderObjects(_ state: AtomicDemoViewState) {
    defer {
      for (key, views) in modelProgressViews {
        let progress = state.modelProgress[key] ?? AtomicDemoModelProgress()
        views.0.setProgress(progress.fraction, active: progress.active, label: progress.label)
        views.1.text = progress.label
      }
    }
    let snapshot =
      state.objects.map { "\($0.key):\($0.selected):\($0.phase)" }.joined(separator: "|")
      + "\(state.setupBusy):\(state.ready)"
    guard snapshot != objectSnapshot else { return }
    objectSnapshot = snapshot
    objectStack.arrangedSubviews.forEach {
      objectStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    modelProgressViews.removeAll()
    let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
    let detail = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection)
    let minimumCellWidth = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 48, compatibleWith: traitCollection)
    let textWidth = minimumCellWidth - 4
    let actionWidth = max(44, UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 44, compatibleWith: traitCollection))
    let ringSize = UIFontMetrics(forTextStyle: .caption2).scaledValue(for: 40, compatibleWith: traitCollection)
    for row in state.objects {
      // Keep selection in the model. A system button's selected decoration can cover
      // the checkbox with a tinted plate on iOS 18; this button only draws its icon.
      let selection = UIButton(type: .custom)
      selection.backgroundColor = .clear
      selection.accessibilityIdentifier = "atomic-object-select"
      selection.accessibilityLabel = "选择 \(row.label)"
      selection.accessibilityValue = row.selected ? "已选择" : "未选择"
      selection.accessibilityTraits = row.selected ? [.button, .selected] : .button
      let selectionColor = state.setupBusy ? UIColor.secondaryLabel : UIColor.systemBlue
      let selectionImage = UIImage(systemName: row.selected ? "checkmark.square" : "square",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular, scale: .medium))?
        .withTintColor(selectionColor.resolvedColor(with: traitCollection), renderingMode: .alwaysOriginal)
      selection.setImage(selectionImage, for: .normal)
      selection.setImage(selectionImage, for: .selected)
      selection.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 22), forImageIn: .normal)
      selection.tintColor = .systemBlue
      selection.isEnabled = !state.setupBusy
      selection.widthAnchor.constraint(equalToConstant: 44).isActive = true
      selection.heightAnchor.constraint(equalToConstant: 44).isActive = true
      selection.addAction(UIAction { [weak self] _ in
        self?.viewModel.selectObject(key: row.key, selected: !row.selected)
      }, for: .touchUpInside)
      let label = UILabel()
      label.text = row.target.isEmpty ? row.label : "\(row.capability) · \(row.source)\n→ \(row.target)"
      label.accessibilityLabel = row.label
      label.numberOfLines = 0
      label.lineBreakMode = .byWordWrapping
      label.font = caption
      label.adjustsFontForContentSizeCategory = true
      label.textAlignment = .center
      label.preferredMaxLayoutWidth = textWidth
      let phase = UILabel()
      phase.text = row.phase
      phase.font = detail
      phase.adjustsFontForContentSizeCategory = true
      phase.textColor = .secondaryLabel
      phase.textAlignment = .center
      let titleHeight = ceil(label.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
      let phaseHeight = ceil(phase.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
      label.heightAnchor.constraint(greaterThanOrEqualToConstant: titleHeight).isActive = true
      phase.heightAnchor.constraint(greaterThanOrEqualToConstant: phaseHeight).isActive = true
      let info = UIStackView(arrangedSubviews: [label, phase])
      info.accessibilityIdentifier = "atomic-object-info"
      info.axis = .vertical
      info.spacing = 2
      let create = UIButton(type: .system)
      create.accessibilityIdentifier = "atomic-object-create"
      create.accessibilityLabel = "创建对象"
      create.setTitle("创建\n对象", for: .normal)
      create.isEnabled = !state.setupBusy && !["创建中", "可用", "使用中"].contains(row.phase)
      create.addAction(UIAction { [weak self] _ in self?.viewModel.createObject(key: row.key) }, for: .touchUpInside)
      let destroy = UIButton(type: .system)
      destroy.accessibilityIdentifier = "atomic-object-destroy"
      destroy.accessibilityLabel = "销毁对象"
      destroy.setTitle("销毁\n对象", for: .normal)
      destroy.isEnabled = state.ready && !state.setupBusy && ["可用", "使用中"].contains(row.phase)
      destroy.addAction(UIAction { [weak self] _ in self?.viewModel.destroyObject(key: row.key) }, for: .touchUpInside)
      for action in [create, destroy] {
        action.titleLabel?.font = caption
        action.titleLabel?.adjustsFontForContentSizeCategory = true
        action.titleLabel?.numberOfLines = 2
        action.titleLabel?.textAlignment = .center
        action.titleLabel?.lineBreakMode = .byWordWrapping
        action.widthAnchor.constraint(equalToConstant: actionWidth).isActive = true
        action.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      }
      let modelTitle = UILabel()
      modelTitle.text = "模型下载\n状态"
      modelTitle.accessibilityLabel = "模型下载状态"
      modelTitle.numberOfLines = 2
      modelTitle.textAlignment = .center
      modelTitle.preferredMaxLayoutWidth = textWidth
      modelTitle.font = detail
      modelTitle.adjustsFontForContentSizeCategory = true
      modelTitle.textColor = .secondaryLabel
      let modelTitleHeight = ceil(modelTitle.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
      modelTitle.heightAnchor.constraint(greaterThanOrEqualToConstant: modelTitleHeight).isActive = true
      let modelPhase = UILabel()
      modelPhase.text = (state.modelProgress[row.key] ?? AtomicDemoModelProgress()).label
      modelPhase.font = detail
      modelPhase.adjustsFontForContentSizeCategory = true
      modelPhase.numberOfLines = 2
      modelPhase.lineBreakMode = .byWordWrapping
      modelPhase.preferredMaxLayoutWidth = textWidth
      modelPhase.textColor = .label
      modelPhase.textAlignment = .center
      let modelPhaseHeight = ceil(max(detail.lineHeight, modelTitleHeight / 2) * 2)
      modelPhase.heightAnchor.constraint(equalToConstant: modelPhaseHeight).isActive = true
      let modelStatus = UIStackView(arrangedSubviews: [modelTitle, modelPhase])
      modelStatus.accessibilityIdentifier = "atomic-object-model-status"
      modelStatus.axis = .vertical
      modelStatus.spacing = 2
      let ring = DemoModelProgressRingView()
      ring.accessibilityIdentifier = "atomic-object-model-progress"
      ring.widthAnchor.constraint(equalToConstant: ringSize).isActive = true
      ring.heightAnchor.constraint(equalToConstant: ringSize).isActive = true
      modelProgressViews[row.key] = (ring, modelPhase)
      func cell(_ content: UIView, identifier: String, fillsWidth: Bool = false) -> UIView {
        let wrapper = UIView()
        wrapper.accessibilityIdentifier = identifier
        content.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(content)
        NSLayoutConstraint.activate([
          content.centerXAnchor.constraint(equalTo: wrapper.centerXAnchor),
          content.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
          content.topAnchor.constraint(greaterThanOrEqualTo: wrapper.topAnchor),
          content.bottomAnchor.constraint(lessThanOrEqualTo: wrapper.bottomAnchor)
        ])
        if fillsWidth {
          content.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 2).isActive = true
          content.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -2).isActive = true
        }
        return wrapper
      }
      let line = UIStackView(arrangedSubviews: [
        cell(selection, identifier: "atomic-object-select"),
        cell(info, identifier: "atomic-object-info", fillsWidth: true),
        cell(create, identifier: "atomic-object-create"),
        cell(destroy, identifier: "atomic-object-destroy"),
        cell(modelStatus, identifier: "atomic-object-model-status", fillsWidth: true),
        cell(ring, identifier: "atomic-object-model-progress")
      ])
      line.axis = .horizontal
      line.alignment = .fill
      line.distribution = .fillEqually
      line.spacing = 0
      line.isLayoutMarginsRelativeArrangement = true
      line.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
      let item = UIScrollView()
      item.accessibilityIdentifier = "atomic-object-item-\(row.key)"
      item.contentInsetAdjustmentBehavior = .never
      item.showsVerticalScrollIndicator = false
      item.showsHorizontalScrollIndicator = true
      item.isDirectionalLockEnabled = true
      item.backgroundColor = .secondarySystemGroupedBackground
      item.layer.cornerRadius = 16
      item.layer.cornerCurve = .continuous
      line.translatesAutoresizingMaskIntoConstraints = false
      item.addSubview(line)
      let fittedWidth = line.widthAnchor.constraint(equalTo: item.frameLayoutGuide.widthAnchor)
      fittedWidth.priority = .defaultHigh
      let infoHeight = titleHeight + phaseHeight + 2
      let rowHeight = ceil(max(infoHeight, modelTitleHeight + modelPhaseHeight + 2,
        caption.lineHeight * 2 + 8, ringSize, 44) + 16)
      NSLayoutConstraint.activate([
        item.heightAnchor.constraint(equalToConstant: rowHeight),
        line.topAnchor.constraint(equalTo: item.contentLayoutGuide.topAnchor),
        line.bottomAnchor.constraint(equalTo: item.contentLayoutGuide.bottomAnchor),
        line.leadingAnchor.constraint(equalTo: item.contentLayoutGuide.leadingAnchor),
        line.trailingAnchor.constraint(equalTo: item.contentLayoutGuide.trailingAnchor),
        line.heightAnchor.constraint(equalTo: item.frameLayoutGuide.heightAnchor),
        line.widthAnchor.constraint(greaterThanOrEqualTo: item.frameLayoutGuide.widthAnchor),
        line.widthAnchor.constraint(greaterThanOrEqualToConstant: minimumCellWidth * 6 + 8), fittedWidth
      ])
      objectStack.addArrangedSubview(item)
    }
  }

  private func updateLoading(_ button: UIButton, title: String, symbol: String, loading: Bool) {
    let emphasized = button === quickSetupButton || button === translateButton
    let tonal = button === mic || button === targetSpeaker
    var configuration = emphasized ? UIButton.Configuration.filled() : tonal ? .tinted() : .plain()
    configuration.title = title
    configuration.image = UIImage(systemName: symbol)
    configuration.imagePadding = button === sourceSpeaker || button === targetSpeaker ? 8 : 4
    configuration.imagePlacement = .leading
    configuration.titleLineBreakMode = button === mic || button === quickSetupButton ? .byWordWrapping : .byClipping
    if button === quickSetupButton { configuration.titleAlignment = .center }
    configuration.cornerStyle = .capsule
    configuration.baseBackgroundColor = .systemBlue
    configuration.baseForegroundColor = emphasized ? .white : .systemBlue
    let horizontalInset: CGFloat = button === mic || button === cancelRecognitionButton ? 0 : button === quickSetupButton ? 6 : emphasized ? 12 : 6
    configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: horizontalInset, bottom: 6, trailing: horizontalInset)
    configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15)
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = UIFont.preferredFont(forTextStyle: .caption1)
      return attributes
    }
    configuration.showsActivityIndicator = loading
    button.configuration = configuration
    button.titleLabel?.numberOfLines = button === mic || button === quickSetupButton ? 2 : 1
    button.accessibilityValue = loading ? "正在处理" : nil
  }
  private func showError(_ message: String) {
    guard !viewModel.state.closed, presentedViewController == nil else { return }
    let alert = UIAlertController(title: "提示", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "知道了", style: .default))
    present(alert, animated: true)
  }
  @objc private func quickSetupTapped() { viewModel.readySelected() }
  @objc private func statusTapped() {
    showError("\(viewModel.state.status)\n\n\(viewModel.state.synthesisProgressLabel)")
  }
  @objc private func objectsTapped() {
    view.endEditing(true)
    guard presentedViewController == nil else { return }
    viewModel.refreshModelStatuses()
    let controller = UIViewController()
    controller.title = "对象管理"
    controller.view.backgroundColor = .systemGroupedBackground
    let navigation = UINavigationController(rootViewController: controller)
    controller.navigationItem.rightBarButtonItem = UIBarButtonItem(
      image: UIImage(systemName: "checkmark")?.withTintColor(
        UIColor.systemBlue.resolvedColor(with: view.traitCollection), renderingMode: .alwaysOriginal),
      style: .plain, target: self, action: #selector(dismissObjectManagement))
    controller.navigationItem.rightBarButtonItem?.accessibilityLabel = "完成"
    navigation.modalPresentationStyle = .pageSheet
    if let sheet = navigation.sheetPresentationController {
      sheet.detents = [.large()]
      sheet.prefersGrabberVisible = true
    }
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    managementStack.removeFromSuperview()
    managementStack.translatesAutoresizingMaskIntoConstraints = false
    controller.view.addSubview(scroll)
    scroll.addSubview(managementStack)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
      managementStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
      managementStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
      managementStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
      managementStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
      managementStack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
    ])
    navigation.presentationController?.delegate = self
    present(navigation, animated: true)
  }
  @objc private func dismissObjectManagement() {
    viewModel.cancelModelStatusRefresh()
    presentedViewController?.dismiss(animated: true)
  }
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    viewModel.cancelModelStatusRefresh()
  }
  @objc private func downloadTapped() {
    if viewModel.state.downloading { viewModel.cancelDownload() } else { viewModel.downloadModels() }
  }
  @objc private func swapTapped() { viewModel.swapLanguages() }
  @objc private func micTapped() { viewModel.toggleRecognition() }
  @objc private func translateTapped() { viewModel.translate() }
  @objc private func sourceSpeechTapped() { viewModel.speak(source: true) }
  @objc private func targetSpeechTapped() { viewModel.speak(source: false) }
  @objc private func stopSpeechTapped() { viewModel.stopSpeech() }
  @objc private func streamChanged() {
    guard streamButton.isEnabled else { return }
    viewModel.setStream(!viewModel.state.stream)
  }
  @objc private func cancelRecognitionTapped() { viewModel.cancelRecognition() }
  @objc private func closeTapped() {
    viewModel.close()
    dismiss(animated: true)
  }
}
