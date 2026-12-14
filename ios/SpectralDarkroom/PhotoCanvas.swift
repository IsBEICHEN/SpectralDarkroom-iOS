import SwiftUI
import UIKit

// Keep a single zoom surface alive as edits arrive. Swapping pixels must not
// reset the user's pan position or interrupt an original/print comparison.
struct PhotoCanvas: UIViewRepresentable {
    let edited: CGImage
    let original: CGImage
    let framing: Framing

    func makeUIView(context: Context) -> PhotoViewport { PhotoViewport() }

    func updateUIView(_ view: PhotoViewport, context: Context) {
        view.display(edited: edited, original: original, framing: framing)
    }
}

final class PhotoViewport: UIView, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let picture = UIImageView()
    private let badge = UILabel()
    private var edited: UIImage?
    private var original: UIImage?
    private var originalSource: CGImage?
    private var editedSource: CGImage?
    private var framing = Framing()
    private var comparing = false
    private var fittedSize: CGSize = .zero

    init() {
        super.init(frame: .zero)
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.bouncesZoom = true
        addSubview(scroll)
        scroll.addSubview(picture)
        picture.contentMode = .scaleToFill

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(compare(_:)))
        hold.minimumPressDuration = 0.25
        hold.allowableMovement = 12
        scroll.addGestureRecognizer(hold)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)

        badge.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.layer.cornerRadius = 13
        badge.clipsToBounds = true
        badge.isUserInteractionEnabled = false
        addSubview(badge)

        isAccessibilityElement = true
        accessibilityIdentifier = "editor.canvas"
        accessibilityLabel = "照片预览"
        accessibilityHint = "长按对比原图，双指缩放，双击放大或还原"
        accessibilityTraits = [.image, .adjustable]
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "切换原图与冲印效果") { [weak self] _ in
                guard let self else { return false }
                self.showOriginal(!self.comparing)
                return true
            }
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func display(edited: CGImage, original: CGImage, framing: Framing) {
        if originalSource !== original || self.framing != framing {
            originalSource = original
            self.original = framing.display(original)
            comparing = false
            fittedSize = .zero
            setNeedsLayout()
        }
        if editedSource !== edited || self.framing != framing {
            editedSource = edited
            self.edited = framing.display(edited)
        }
        self.framing = framing
        showOriginal(comparing)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = original, bounds.width > 0, bounds.height > 0,
              fittedSize != bounds.size else { return }
        fittedSize = bounds.size
        scroll.frame = bounds
        scroll.setZoomScale(1, animated: false)
        let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
        picture.frame = CGRect(x: 0, y: 0, width: image.size.width * fit, height: image.size.height * fit)
        scroll.contentSize = picture.frame.size
        centerPicture()
        scroll.contentOffset = CGPoint(x: -scroll.contentInset.left, y: -scroll.contentInset.top)
        updateBadge()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPicture()
        updateBadge()
    }

    private func centerPicture() {
        let x = max(0, (scroll.bounds.width - picture.frame.width) / 2)
        let y = max(0, (scroll.bounds.height - picture.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func updateBadge() {
        let zoom = String(format: "%.1f×", scroll.zoomScale)
        accessibilityValue = (comparing ? "原图 " : "冲印 ") + zoom
        badge.isHidden = !comparing && scroll.zoomScale <= 1.01
        badge.text = comparing ? "原图" : zoom
        badge.frame = CGRect(x: 10, y: 10, width: 54, height: 26)
    }

    private func showOriginal(_ value: Bool) {
        comparing = value
        let current = comparing ? original : edited
        if picture.image !== current { picture.image = current }
        updateBadge()
    }

    @objc private func compare(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began: showOriginal(true)
        case .ended, .cancelled, .failed: showOriginal(false)
        default: break
        }
    }

    @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
        if scroll.zoomScale > 1.01 {
            scroll.setZoomScale(1, animated: true)
        } else {
            let point = gesture.location(in: picture)
            let width = scroll.bounds.width / 2.5, height = scroll.bounds.height / 2.5
            scroll.zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2,
                                   width: width, height: height), animated: true)
        }
    }

    override func accessibilityIncrement() {
        scroll.setZoomScale(min(5, scroll.zoomScale + 1), animated: true)
    }

    override func accessibilityDecrement() {
        scroll.setZoomScale(max(1, scroll.zoomScale - 1), animated: true)
    }
}
