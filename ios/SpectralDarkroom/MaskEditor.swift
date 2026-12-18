import SwiftUI

struct MaskEditor<History: View>: View {
    let image: CGImage
    let framing: Framing
    @Binding var masks: LocalMasks
    let busy: Bool
    let editing: (Bool) -> Void
    @ViewBuilder let history: () -> History
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vertical
    @State private var tool = MaskTool.linear
    @State private var overlay = true
    @State private var erase = false
    @State private var radius = 0.07
    @State private var sliding = false
    @State private var drawing = false
    @State private var deleteAll = false

    private var compact: Bool { vertical == .compact }
    private var space: MaskSpace {
        MaskSpace(source: CGSize(width: image.width, height: image.height), frame: framing)
    }
    private var current: LocalMask? { masks[tool] }
    private var selected: Binding<LocalMask?> {
        let key = tool
        return Binding(get: { masks[key] }, set: { masks[key] = $0 })
    }

    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 10))
        NavigationStack {
            layout {
                stage.layoutPriority(1)
                    .frame(minHeight: 112)
                ScrollView {
                    controls
                        .padding(.horizontal, 16)
                        .padding(.vertical, compact ? 8 : 12)
                }
                .frame(width: compact ? 354 : nil, height: compact ? nil : 326)
                .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 20))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .transaction { $0.animation = nil }
            .background(DarkroomStyle.background)
            .navigationTitle("局部调色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { history() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .disabled(sliding || drawing)
                        .accessibilityIdentifier("mask.done")
                }
            }
            .confirmationDialog("清除当前照片的全部蒙版？", isPresented: $deleteAll, titleVisibility: .visible) {
                Button("清除全部蒙版", role: .destructive) { masks = LocalMasks() }
                Button("取消", role: .cancel) {}
            }
        }
        .tint(DarkroomStyle.accent)
        .onAppear { tool = MaskTool.allCases.first { masks[$0] != nil } ?? .linear }
        .onChange(of: tool) { _, _ in erase = false; overlay = true }
        .onChange(of: current == nil) { _, empty in if empty { erase = false } }
        .interactiveDismissDisabled(sliding || drawing)
    }

    private var stage: some View {
        MaskCanvas(image: image, space: space, tool: tool, mask: selected,
                   overlay: overlay && !sliding, erase: erase, radius: radius) { active in
            drawing = active
            editing(active)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.48))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topLeading) {
            if busy && !drawing && !sliding {
                ProgressView().controlSize(.small).padding(7)
                    .background(.black.opacity(0.6), in: Circle()).padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: compact ? 6 : 9) {
            Picker("蒙版工具", selection: $tool) {
                ForEach(MaskTool.allCases, id: \.self) { kind in
                    Text(kind.title + (masks[kind] == nil ? "" : " •")).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(drawing || sliding)
            HStack(spacing: 12) {
                Button {
                    overlay.toggle()
                } label: {
                    Label(overlay ? "隐藏选区" : "显示选区", systemImage: overlay ? "eye" : "eye.slash")
                }
                .accessibilityIdentifier("mask.overlay")
                Spacer()
                if let mask = current {
                    Button { selected.wrappedValue?.inverted.toggle() } label: {
                        Label("反选", systemImage: "circle.lefthalf.filled")
                    }
                    .foregroundStyle(mask.inverted ? DarkroomStyle.accent : .secondary)
                    .accessibilityIdentifier("mask.invert")
                    Button { selected.wrappedValue?.enabled.toggle() } label: {
                        Image(systemName: mask.enabled ? "power.circle.fill" : "power.circle")
                            .font(.title3)
                    }
                    .accessibilityLabel(mask.enabled ? "暂停当前蒙版" : "启用当前蒙版")
                    .accessibilityIdentifier("mask.enabled")
                    Menu {
                        Button("重置调色", systemImage: "arrow.counterclockwise") {
                            var next = mask
                            next.exposure = 0; next.warmth = 0; next.saturation = 0
                            selected.wrappedValue = next
                        }
                        Button("删除当前蒙版", systemImage: "trash", role: .destructive) { masks[tool] = nil }
                        if masks.count > 1 {
                            Button("清除全部蒙版", systemImage: "trash", role: .destructive) { deleteAll = true }
                        }
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .accessibilityLabel("管理蒙版").accessibilityIdentifier("mask.menu")
                } else if tool != .brush {
                    Button("添加渐变", systemImage: "plus.circle") {
                        selected.wrappedValue = space.initial(tool)
                        overlay = true
                    }
                    .accessibilityIdentifier("mask.add")
                }
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 30)
            .disabled(sliding || drawing)
            if tool == .brush {
                HStack(spacing: 12) {
                    Picker("笔触", selection: $erase) {
                        Text("绘制").tag(false)
                        Text("擦除").tag(true)
                    }
                    .frame(width: 122).pickerStyle(.segmented)
                    .disabled(current == nil || drawing)
                    Slider(value: $radius, in: 0.01...0.25, step: 0.01)
                        .accessibilityLabel("画笔半径").accessibilityIdentifier("mask.radius")
                    Text(radius, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit()).frame(width: 36)
                }
            }
            if let mask = current {
                VStack(spacing: 3) {
                    control("曝光", \.exposure, -3...3, "mask.exposure", ev: true)
                    control("色温", \.warmth, -1...1, "mask.warmth")
                    control("饱和度", \.saturation, -1...1, "mask.saturation")
                    control("羽化", \.feather, 0...1, "mask.feather")
                }
                .disabled(!mask.enabled || drawing)
                .opacity(mask.enabled ? 1 : 0.55)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: tool == .brush ? "paintbrush.pointed" :
                            tool == .linear ? "rectangle.lefthalf.inset.filled" : "circle.dotted")
                        .font(.system(size: 30, weight: .light)).foregroundStyle(DarkroomStyle.accent)
                    Text(tool == .brush ? "在照片上涂抹要调整的区域" : "在照片上拖动，创建" + tool.title)
                        .font(.subheadline.weight(.medium))
                    Text("初始曝光 +0.50 EV，可以随时调整。").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 22)
            }
            Text(hint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        if current?.enabled == false { return "该蒙版已暂停。点电源图标恢复局部调色。" }
        switch tool {
        case .linear: return "从强到弱拖出渐变，拖动中点可平移。双指缩放或移动照片。"
        case .radial: return "拖动金色圆点移动圆心，黑色圆点调整半径。双指缩放或移动照片。"
        case .brush:
            return compact ? "单指绘制或擦除，双指缩放或移动。" : "单指绘制或擦除，双指缩放或移动。画笔半径按当前画面短边计算。"
        }
    }

    private func control(_ name: String, _ key: WritableKeyPath<LocalMask, Double>,
                         _ range: ClosedRange<Double>, _ id: String, ev: Bool = false) -> some View {
        let binding = selected
        let value = Binding<Double>(get: { binding.wrappedValue?[keyPath: key] ?? 0 },
                                    set: { binding.wrappedValue?[keyPath: key] = $0 })
        return HStack(spacing: 10) {
            Text(name).lineLimit(1).minimumScaleFactor(0.8).frame(width: 53, alignment: .leading)
            Slider(value: value, in: range, step: ev ? 0.05 : 0.01) { active in
                sliding = active
                editing(active)
            }
            .accessibilityIdentifier(id)
            .accessibilityLabel(name)
            Text(ev ? String(format: "%+.2f EV", value.wrappedValue) :
                    String(format: range.lowerBound < 0 ? "%+.0f%%" : "%.0f%%", value.wrappedValue * 100))
                .font(.caption.monospacedDigit())
                .foregroundStyle(DarkroomStyle.accent)
                .frame(width: 64, alignment: .trailing)
        }
        .font(.subheadline)
    }
}
