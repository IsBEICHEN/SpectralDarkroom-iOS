import SwiftUI

extension Framing {
    func display(_ image: CGImage, applyCrop: Bool = true) -> UIImage {
        let pixels = applyCrop ? (crop(image) ?? image) : image
        let orientation: UIImage.Orientation = [.up, .right, .down, .left][turns]
        return UIImage(cgImage: pixels, scale: 1, orientation: orientation)
    }
}

struct CropEditor: View {
    let image: CGImage
    @State var draft: Framing
    let apply: (Framing) -> Void
    @State private var dragOrigin: Framing?
    @State private var pinchZoom: Double?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vertical

    private var size: CGSize { draft.rotated(CGSize(width: image.width, height: image.height)) }

    var body: some View {
        let wide = vertical == .compact
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 10))
        NavigationStack {
            layout {
                cropStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
                controls.frame(width: wide ? 330 : nil)
            }
            .padding(.vertical, 12)
            .background(DarkroomStyle.background)
            .navigationTitle("裁剪与旋转")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { apply(draft); dismiss() }.accessibilityIdentifier("crop.done")
                }
            }
        }
        .tint(DarkroomStyle.accent)
        .interactiveDismissDisabled()
    }

    private var cropStage: some View {
        GeometryReader { area in
            let fit = min(area.size.width / size.width, area.size.height / size.height)
            let scaled = CGSize(width: size.width * fit, height: size.height * fit)
            let frame = draft.rect(in: scaled)
            ZStack {
                Image(uiImage: draft.display(image, applyCrop: false))
                    .resizable().frame(width: scaled.width, height: scaled.height)
                Canvas { context, bounds in
                    var shade = Path(CGRect(origin: .zero, size: bounds))
                    shade.addRect(frame)
                    context.fill(shade, with: .color(.black.opacity(0.63)), style: FillStyle(eoFill: true))
                    var grid = Path()
                    for i in 1...2 {
                        let x = frame.minX + Double(i) * frame.width / 3
                        let y = frame.minY + Double(i) * frame.height / 3
                        grid.move(to: CGPoint(x: x, y: frame.minY))
                        grid.addLine(to: CGPoint(x: x, y: frame.maxY))
                        grid.move(to: CGPoint(x: frame.minX, y: y))
                        grid.addLine(to: CGPoint(x: frame.maxX, y: y))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.54)), lineWidth: 0.75)
                    context.stroke(Path(frame), with: .color(.white), lineWidth: 1.5)
                }
                .frame(width: scaled.width, height: scaled.height)
            }
            .frame(width: scaled.width, height: scaled.height)
            .contentShape(Rectangle())
            .gesture(DragGesture().onChanged { value in
                if dragOrigin == nil { dragOrigin = draft }
                guard let origin = dragOrigin, scaled.width > 0, scaled.height > 0 else { return }
                draft.centerX = origin.centerX + value.translation.width / scaled.width
                draft.centerY = origin.centerY + value.translation.height / scaled.height
                draft.constrain(in: size)
            }.onEnded { _ in dragOrigin = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                if pinchZoom == nil { pinchZoom = draft.zoom }
                draft.zoom = (pinchZoom ?? 1) * value.magnification
                draft.constrain(in: size)
            }.onEnded { _ in pinchZoom = nil })
            .position(x: area.size.width / 2, y: area.size.height / 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("裁剪框")
            .accessibilityIdentifier("crop.stage")
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 24) {
                Button { rotate(false) } label: { Image(systemName: "rotate.left") }
                    .accessibilityLabel("向左旋转")
                Button { rotate(true) } label: { Image(systemName: "rotate.right") }
                    .accessibilityLabel("向右旋转")
                Spacer()
                Button("还原") { draft = Framing() }
            }
            .font(.body.weight(.medium))
            .padding(.horizontal, 24)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(CropRatio.allCases, id: \.self) { ratio in
                        Button(ratio.rawValue) {
                            draft.ratio = ratio
                            draft.constrain(in: size)
                        }
                        .font(.subheadline.monospacedDigit())
                        .buttonStyle(.bordered)
                        .tint(draft.ratio == ratio ? DarkroomStyle.accent : .gray)
                        .accessibilityAddTraits(draft.ratio == ratio ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
            HStack {
                Image(systemName: "crop")
                Slider(value: Binding(get: { draft.zoom }, set: {
                    draft.zoom = $0
                    draft.constrain(in: size)
                }), in: 1...5)
                .accessibilityLabel("裁剪倍率")
                Text(String(format: "%.1f×", draft.zoom)).monospacedDigit()
            }
            .padding(.horizontal, 24)
            Text("拖动取景框调整位置，双指或滑块调整范围")
                .foregroundStyle(.secondary).font(.caption)
        }
        .padding(.vertical, 14)
    }

    private func rotate(_ clockwise: Bool) {
        draft.rotate(clockwise: clockwise)
        draft.constrain(in: size)
    }
}
