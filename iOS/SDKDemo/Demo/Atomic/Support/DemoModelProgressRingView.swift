import UIKit

/// Compact reusable model progress indicator. Unknown totals remain explicitly indeterminate.
final class DemoModelProgressRingView: UIView {
  private let track = CAShapeLayer()
  private let fill = CAShapeLayer()
  private let percentage = UILabel()
  private(set) var progress: Double?
  private(set) var isIndeterminate = false
  private var active = false
  override var intrinsicContentSize: CGSize { CGSize(width: 40, height: 40) }
  override init(frame: CGRect) {
    super.init(frame: frame)
    isAccessibilityElement = true
    accessibilityTraits = .updatesFrequently
    for shape in [track, fill] {
      shape.fillColor = UIColor.clear.cgColor
      shape.lineWidth = 3
      shape.lineCap = .round
      layer.addSublayer(shape)
    }
    percentage.font = .preferredFont(forTextStyle: .caption2)
    percentage.adjustsFontForContentSizeCategory = true
    percentage.adjustsFontSizeToFitWidth = true
    percentage.minimumScaleFactor = 0.7
    percentage.textAlignment = .center
    percentage.isAccessibilityElement = false
    addSubview(percentage)
    setProgress(nil, active: false, label: "待下载")
  }
  required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
  func setProgress(_ fraction: Double?, active: Bool, label: String) {
    progress = fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
    self.active = active
    isIndeterminate = progress == nil && active
    let value = progress.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? "—%"
    percentage.text = value
    accessibilityLabel = label
    accessibilityValue = value
    setNeedsLayout()
    updateAnimation()
  }
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) { setNeedsLayout() }
  }
  override func didMoveToWindow() { super.didMoveToWindow(); updateAnimation() }
  private func updateAnimation() {
    guard isIndeterminate, window != nil, !UIAccessibility.isReduceMotionEnabled else {
      fill.removeAnimation(forKey: "indeterminate")
      return
    }
    guard fill.animation(forKey: "indeterminate") == nil else { return }
    let animation = CABasicAnimation(keyPath: "transform.rotation.z")
    animation.fromValue = 0
    animation.toValue = Double.pi * 2
    animation.duration = 1.2
    animation.repeatCount = .infinity
    fill.add(animation, forKey: "indeterminate")
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    let side = min(bounds.width, bounds.height)
    let frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    let path = UIBezierPath(arcCenter: CGPoint(x: side / 2, y: side / 2), radius: max(0, side / 2 - 3),
      startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for shape in [track, fill] { shape.frame = frame; shape.path = path }
    track.strokeColor = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection).cgColor
    fill.strokeColor = UIColor.systemBlue.resolvedColor(with: traitCollection).cgColor
    fill.strokeEnd = CGFloat(progress ?? (isIndeterminate ? 0.22 : 0))
    CATransaction.commit()
    percentage.frame = bounds.insetBy(dx: 5, dy: 5)
    percentage.textColor = active ? .label : .secondaryLabel
  }
}
