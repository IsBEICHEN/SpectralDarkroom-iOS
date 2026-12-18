import SwiftUI
import UIKit

struct MaskCanvas: UIViewRepresentable {
    let image: CGImage
    let space: MaskSpace
    let tool: MaskTool
    @Binding var mask: LocalMask?
    let overlay: Bool
    let erase: Bool
    let radius: Double
    let editing: (Bool) -> Void

    func makeUIView(context: Context) -> MaskViewport { MaskViewport() }
    func updateUIView(_ view: MaskViewport, context: Context) { view.update(self) }
}

final class MaskViewport: UIView, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let picture = UIImageView()
    private let guide = SelectionGuide()
    private let zoomLabel = UILabel()
    private var config: MaskCanvas?
    private var fitted = CGSize.zero
    private var source: CGImage?
    private var gestureMask: LocalMask?
    private var origin = CGPoint.zero
    private enum Drag { case start, end, move, new, stroke }
    private var action = Drag.new

    init() {
        super.init(frame: .zero)
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.bouncesZoom = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        scroll.delaysContentTouches = false
        addSubview(scroll)
        scroll.addSubview(picture)
        picture.isUserInteractionEnabled = true
        picture.clipsToBounds = true
        picture.addSubview(guide)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(drawMask(_:)))
        drag.maximumNumberOfTouches = 1
        picture.addGestureRecognizer(drag)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.numberOfTouchesRequired = 1
        picture.addGestureRecognizer(tap)
        let reset = UITapGestureRecognizer(target: self, action: #selector(resetZoom))
        reset.numberOfTapsRequired = 2
        reset.numberOfTouchesRequired = 2
        scroll.addGestureRecognizer(reset)
        zoomLabel.backgroundColor = .black.withAlphaComponent(0.7)
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = .white
        zoomLabel.textAlignment = .center
        zoomLabel.layer.cornerRadius = 12
        zoomLabel.clipsToBounds = true
        zoomLabel.frame = CGRect(x: 8, y: 8, width: 52, height: 24)
        zoomLabel.isHidden = true
        addSubview(zoomLabel)
        picture.isAccessibilityElement = true
        picture.accessibilityIdentifier = "mask.canvas"
        picture.accessibilityLabel = "局部蒙版画布"
        picture.accessibilityTraits = .image
        picture.accessibilityHint = "单指绘制，双指缩放或移动，双指轻点两次还原"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ config: MaskCanvas) {
        if self.config?.space != config.space { fitted = .zero; setNeedsLayout() }
        if source !== config.image || self.config?.space != config.space {
            source = config.image
            picture.image = config.space.frame.display(config.image)
        }
        self.config = config
        guide.update(space: config.space, tool: config.tool, mask: config.mask, overlay: config.overlay)
        picture.accessibilityValue = "\(config.tool.title)，\(config.mask == nil ? "未添加" : "已添加")，\(Int(scroll.zoomScale * 100))%"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let config, bounds.width > 0, bounds.height > 0, fitted != bounds.size else { return }
        fitted = bounds.size
        // UIKit may be rotating the enclosing sheet. Fit the scroll view once,
        // without starting a nested zoom animation during that transition.
        UIView.performWithoutAnimation {
            scroll.setZoomScale(1, animated: false)
            scroll.frame = bounds
        }
        let size = config.space.displayed
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        picture.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
        scroll.contentSize = picture.bounds.size
        guide.frame = picture.bounds
        center()
        scroll.contentOffset = CGPoint(x: -scroll.contentInset.left, y: -scroll.contentInset.top)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    private func center() {
        let x = max(0, (bounds.width - picture.frame.width) / 2)
        let y = max(0, (bounds.height - picture.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        guide.zoom = scroll.zoomScale
        zoomLabel.isHidden = scroll.zoomScale <= 1.01
        zoomLabel.text = String(format: "%.1f×", scroll.zoomScale)
        if let config { picture.accessibilityValue = "\(config.tool.title)，\(Int(scroll.zoomScale * 100))%" }
    }

    @objc private func resetZoom() { scroll.setZoomScale(1, animated: true) }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let config, config.tool == .brush, !config.erase || config.mask != nil else { return }
        var mask = config.mask ?? config.space.initial(.brush)
        let point = config.space.sourcePoint(tap.location(in: picture), in: picture.bounds.size)
        mask.strokes.append(MaskStroke(points: [point], radius: config.space.brushRadius(config.radius),
                                       erase: config.erase))
        config.mask = mask
    }

    @objc private func drawMask(_ pan: UIPanGestureRecognizer) {
        guard let config else { return }
        let view = picture.bounds.size, space = config.space
        let point = pan.location(in: picture)
        func mapped(_ p: CGPoint) -> MaskPoint { space.sourcePoint(p, in: view) }
        if pan.state == .began {
            guard !config.erase || config.tool != .brush || config.mask != nil else { return }
            let translation = pan.translation(in: picture)
            origin = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
            var mask = config.mask ?? space.initial(config.tool)
            config.editing(true)
            if config.tool == .brush {
                action = .stroke
                mask.strokes.append(MaskStroke(points: [mapped(origin)], radius: space.brushRadius(config.radius),
                                               erase: config.erase))
            } else {
                let a = space.displayPoint(mask.start, in: view), b = space.displayPoint(mask.end, in: view)
                func close(_ p: CGPoint) -> Bool { hypot(p.x-origin.x, p.y-origin.y) * scroll.zoomScale < 23 }
                if config.mask == nil { action = .new }
                else if close(a) { action = config.tool == .radial ? .move : .start }
                else if close(b) { action = .end }
                else if config.tool == .linear && close(CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2)) { action = .move }
                else { action = .new }
            }
            gestureMask = mask
        }
        guard var mask = gestureMask else { return }
        if pan.state == .began || pan.state == .changed || pan.state == .ended {
            switch action {
            case .stroke:
                let i = mask.strokes.count - 1
                let next = mapped(point)
                if mask.strokes[i].points.last != next { mask.strokes[i].points.append(next) }
                gestureMask = mask
            case .new: mask.start = mapped(origin); mask.end = mapped(point)
            case .start: mask.start = mapped(point)
            case .end: mask.end = mapped(point)
            case .move:
                let delta = CGPoint(x: mapped(point).x - mapped(origin).x, y: mapped(point).y - mapped(origin).y)
                let dx = min(1 - max(mask.start.x, mask.end.x), max(-min(mask.start.x, mask.end.x), delta.x))
                let dy = min(1 - max(mask.start.y, mask.end.y), max(-min(mask.start.y, mask.end.y), delta.y))
                mask.start.x += dx; mask.end.x += dx
                mask.start.y += dy; mask.end.y += dy
            }
            let a = space.displayPoint(mask.start, in: view), b = space.displayPoint(mask.end, in: view)
            if config.tool == .brush || hypot(a.x-b.x, a.y-b.y) * scroll.zoomScale >= 8 {
                config.mask = mask
                guide.update(space: space, tool: config.tool, mask: mask, overlay: config.overlay)
            }
        }
        if pan.state == .cancelled || pan.state == .ended || pan.state == .failed {
            gestureMask = nil
            config.editing(false)
        }
    }
}

// Guide geometry and brush pixels share the same source coordinates as the
// renderer. This view never enters the exported photograph.
private final class SelectionGuide: UIView {
    private var space: MaskSpace?
    private var tool = MaskTool.linear
    private var selection: LocalMask?
    private var brushCache: (key: BrushRaster, bytes: [UInt8])?
    private var overlay = true
    var zoom: CGFloat = 1 { didSet { setNeedsDisplay() } }

    init() {
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(space: MaskSpace, tool: MaskTool, mask: LocalMask?, overlay: Bool) {
        guard self.space != space || self.tool != tool || selection != mask || self.overlay != overlay else { return }
        self.space = space
        self.tool = tool
        selection = mask
        self.overlay = overlay
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let space, let mask = selection, let ctx = UIGraphicsGetCurrentContext() else { return }
        let size = bounds.size
        let a = space.displayPoint(mask.start, in: size), b = space.displayPoint(mask.end, in: size)
        let radius = hypot(a.x - b.x, a.y - b.y)
        let tint = UIColor(red: 1, green: 0.28, blue: 0.23, alpha: 0.44)
        if tool == .brush {
            if overlay { paint(space, mask, tint) }
            return
        }
        guard radius > 0 else { return }
        let start = tool == .linear ? (1 - mask.feather) / 2 : 1 - mask.feather
        let end = tool == .linear ? (1 + mask.feather) / 2 : 1
        let colors = (0...20).map { i -> CGColor in
            let t = Double(i) / 20
            let f = t * t * (3 - 2*t)
            return tint.withAlphaComponent(0.44 * (mask.inverted ? f : 1 - f)).cgColor
        }
        if overlay, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                               locations: nil) {
            let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            let low = max(0, start - 0.00001)
            func along(_ fraction: Double) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
            }
            if tool == .linear {
                ctx.drawLinearGradient(gradient, start: along(low), end: along(end), options: options)
            } else {
                ctx.drawRadialGradient(gradient, startCenter: a, startRadius: low * radius, endCenter: a,
                                       endRadius: radius, options: options)
            }
        }
        guard overlay else { return }
        ctx.setLineWidth(1.2 / zoom)
        ctx.setShadow(offset: .zero, blur: 2, color: UIColor.black.cgColor)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.9).cgColor)
        ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [5/zoom, 4/zoom])
        for t in [start, end] {
            if tool == .radial {
                let r = radius * t
                ctx.strokeEllipse(in: CGRect(x: a.x-r, y: a.y-r, width: 2*r, height: 2*r))
            } else {
                let length = hypot(size.width, size.height) / radius
                let x = a.x + (b.x-a.x)*t, y = a.y + (b.y-a.y)*t
                let dx = (b.y-a.y)*length, dy = (a.x-b.x)*length
                ctx.move(to: CGPoint(x: x-dx, y: y-dy)); ctx.addLine(to: CGPoint(x: x+dx, y: y+dy))
                ctx.strokePath()
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
        func handle(_ point: CGPoint, _ r: CGFloat, _ color: UIColor) {
            let box = CGRect(x: point.x-r/zoom, y: point.y-r/zoom, width: 2*r/zoom, height: 2*r/zoom)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: box)
            ctx.strokeEllipse(in: box)
        }
        handle(a, 7, UIColor(red: 0.94, green: 0.68, blue: 0.36, alpha: 1))
        handle(b, 6, .black)
        if tool == .linear { handle(CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2), 4, .white) }
    }

    private func paint(_ space: MaskSpace, _ mask: LocalMask, _ tint: UIColor) {
        // Draw into an isolated alpha layer so the eraser never clears the photo.
        let scale = min(1.5, 720 / max(bounds.width, bounds.height))
        let w = max(1, Int(bounds.width * scale)), h = max(1, Int(bounds.height * scale))
        let display = CGSize(width: w, height: h)
        let mapped = mask.strokes.map { stroke in
            let points = stroke.points.map { point in
                let view = space.displayPoint(point, in: display)
                return MaskPoint(x: view.x / display.width, y: view.y / display.height)
            }
            let radius = stroke.radius * min(space.source.width, space.source.height) / min(space.crop.width, space.crop.height)
            return MaskStroke(points: points, radius: radius, erase: stroke.erase)
        }
        let raster = BrushRaster(strokes: mapped, feather: mask.feather, width: w, height: h)
        guard var alpha = try? raster.make(reusing: brushCache) else { return }
        brushCache = (raster, alpha)
        if mask.inverted { for index in alpha.indices { alpha[index] = 255 - alpha[index] } }
        guard let provider = CGDataProvider(data: Data(alpha) as CFData),
              let image = CGImage(maskWidth: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                  provider: provider, decode: [1, 0], shouldInterpolate: true),
              let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: bounds, mask: image)
        context.setFillColor(tint.cgColor)
        context.fill(bounds)
        context.restoreGState()
    }
}
