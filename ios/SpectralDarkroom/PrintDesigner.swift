import SwiftUI

struct PrintSample: Sendable {
    let image: CGImage
    let framing: Framing
    let metadata: PhotoMetadata
    var caption = ""
}

// Preview composition runs off the main actor, using the same geometry as export.
private actor ProofRenderer {
    static let shared = ProofRenderer()

    func render(_ sample: PrintSample, design: PrintDesign) throws -> CGImage {
        try Task.checkCancellation()
        return try ExportOptions(longEdge: 1280, design: design)
            .compose(sample.image, framing: sample.framing, metadata: sample.metadata)
    }
}

struct PrintProof: View {
    let sample: PrintSample
    let design: PrintDesign
    private struct Request: Equatable {
        let image: ObjectIdentifier
        let framing: Framing
        let metadata: PhotoMetadata
        let design: PrintDesign
    }

    @State private var proof: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                Label("预览不可用", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let proof {
                Image(decorative: proof, scale: 1)
                    .resizable().scaledToFit()
            } else { ProgressView() }
        }
        .task(id: Request(image: ObjectIdentifier(sample.image), framing: sample.framing,
                          metadata: sample.metadata, design: design)) {
            do {
                let next = try await ProofRenderer.shared.render(sample, design: design)
                try Task.checkCancellation()
                proof = next
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("成片预览")
        .accessibilityValue(design.lines(sample.metadata).joined(separator: "，"))
        .accessibilityIdentifier("print.proof")
    }
}

struct DesignLink: View {
    @Binding var design: PrintDesign
    let sample: PrintSample?
    var batch = false
    @State private var editing = false

    var body: some View {
        Section {
            Button {
                editing = true
            } label: {
                HStack(spacing: 10) {
                    Label("边框与水印", systemImage: "photo.artframe")
                    Spacer()
                    Text(design.summary).foregroundStyle(.secondary).font(.subheadline)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                .foregroundStyle(.primary)
            }
            .accessibilityIdentifier("export.design")
            .sheet(isPresented: $editing) {
                PrintDesigner(draft: design, sample: sample, batch: batch) { design = $0 }
            }
        } footer: {
            if batch {
                Text("边框和文字用于整批。每张照片单独读取所选拍摄信息，缺失的项目会跳过。")
            } else if let sample, let missing = design.missingFields(sample.metadata) {
                Text("原图缺少\(missing)，导出时会跳过。")
            }
        }
    }
}

private extension PrintDesign {
    func missingFields(_ info: PhotoMetadata) -> String? {
        let fields = [camera && info.camera.isEmpty ? "相机型号" : nil,
                      exposure && info.settings.isEmpty ? "曝光参数" : nil,
                      date && info.date.isEmpty ? "拍摄日期" : nil].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: "、")
    }
}

private struct PrintDesigner: View {
    @State var draft: PrintDesign
    let sample: PrintSample?
    let batch: Bool
    let apply: (PrintDesign) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vertical
    @State private var marking = false
    @FocusState private var typing: Bool
    private var compact: Bool { vertical == .compact }

    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 10))
        NavigationStack {
            layout {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.45))
                    if let sample {
                        PrintProof(sample: sample, design: draft)
                            .padding(10)
                            .padding(.bottom, sample.caption.isEmpty ? 0 : 20)
                        if !sample.caption.isEmpty {
                            Text(sample.caption).font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .padding(.bottom, 7)
                        }
                    } else {
                        Label("选择照片后可预览", systemImage: "photo")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity)
                .onTapGesture { typing = false }
                .layoutPriority(1)
                ScrollView {
                    VStack(spacing: compact ? 7 : 12) {
                        Picker("调整项目", selection: $marking) {
                            Text("边框").tag(false)
                            Text("水印").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if marking { marks } else { borders }
                    }
                    .padding(compact ? 9 : 13)
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(width: compact ? 354 : nil, height: compact ? nil : (typing ? 154 : 328))
                .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 18))
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .background(DarkroomStyle.background)
            .navigationTitle("边框与水印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("print.cancel")
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button {
                        draft = PrintDesign()
                        typing = false
                    } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("清除边框与水印").accessibilityIdentifier("print.reset")
                    Button("完成") {
                        draft.text = PrintDesign.singleLine(draft.text)
                        apply(draft)
                        dismiss()
                    }
                    .accessibilityIdentifier("print.done")
                }
            }
        }
        .tint(DarkroomStyle.accent)
        .presentationDetents([.large])
    }

    private func template(_ style: PrintBorder) -> some View {
        let active = draft.style == style
        return Button {
            guard draft.style != style else { return }
            draft.style = style
            if style == .film { draft.color = .black }
            if style == .instant { draft.color = .ivory }
            if style == .paper { draft.color = .white }
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(style == .none ? Color.clear : style == .film ? Color.black : Color.white.opacity(0.90))
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(LinearGradient(colors: [Color(red: 0.40, green: 0.60, blue: 0.69),
                                                           Color(red: 0.14, green: 0.25, blue: 0.33)],
                                                   startPoint: .top, endPoint: .bottom))
                        .padding(style == .none ? 0 : 4)
                        .padding(.bottom, style == .instant ? 6 : 0)
                        .padding(.horizontal, style == .film ? 3 : 0)
                    if style == .film {
                        HStack {
                            ForEach(0..<2, id: \.self) { side in
                                if side == 1 { Spacer() }
                                VStack(spacing: 3) {
                                    ForEach(0..<5, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: 0.75).fill(.white).frame(width: 3, height: 4)
                                    }
                                }
                            }
                        }.padding(.horizontal, 2)
                    }
                }.frame(width: 52, height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                Text(style.rawValue).font(.caption.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(active ? DarkroomStyle.accent : .secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 9)
            .background(.white.opacity(active ? 0.07 : 0.025), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(active ? DarkroomStyle.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var borders: some View {
        HStack(spacing: 7) {
            ForEach(PrintBorder.allCases, id: \.self) { style in template(style) }
        }
        if draft.style != .none {
            HStack(spacing: 14) {
                Text("纸色")
                Spacer()
                ForEach(PrintColor.allCases, id: \.self) { color in
                    Button { draft.color = color } label: {
                        Circle().fill(Color(cgColor: color.color))
                            .overlay(Circle().stroke(.white.opacity(0.23)))
                            .frame(width: 25, height: 25).padding(3)
                            .overlay(Circle().stroke(color == draft.color ? DarkroomStyle.accent : .clear, lineWidth: 2))
                    }
                    .accessibilityLabel(color.rawValue)
                    .accessibilityAddTraits(color == draft.color ? .isSelected : [])
                }
            }
            Picker("画布比例", selection: $draft.ratio) {
                ForEach(PrintRatio.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.segmented)
            slider("留白", $draft.margin, 0.035...0.16, step: 0.005, id: "print.margin")
        }
        Text(draft.style == .none ? "保留当前构图。可在「水印」中单独添加文字或拍摄参数。" :
                "照片完整放入画布，留白计入导出尺寸。画布比例改变时不会额外裁切。")
            .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var marks: some View {
        HStack {
            TextField("输入水印文字（可留空）", text: $draft.text)
                .focused($typing).submitLabel(.done).onSubmit { typing = false }
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityIdentifier("print.text")
                .onChange(of: draft.text) { _, value in
                    if value.count > 64 { draft.text = String(value.prefix(64)) }
                }
            if !draft.text.isEmpty {
                Button { draft.text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("清空文字")
            }
        }
        .padding(10).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        HStack(spacing: 6) {
            field("相机型号", $draft.camera)
            field("曝光参数", $draft.exposure)
            field("拍摄日期", $draft.date)
        }
        if draft.hasMark {
            Picker("水印位置", selection: $draft.position) {
                ForEach(MarkPosition.allCases, id: \.self) { value in
                    Text(value == .footer && draft.style == .none ? "下方" : value.rawValue).tag(value)
                }
            }.pickerStyle(.segmented)
            VStack(spacing: 2) {
                slider("字号", $draft.fontScale, 0.02...0.08, step: 0.005, id: "print.size")
                slider("不透明度", $draft.opacity, 0.1...1, step: 0.05, id: "print.opacity")
                slider("安全边距", $draft.inset, 0.01...0.12, step: 0.005, id: "print.inset")
            }
        }
        let missing = sample.flatMap { draft.missingFields($0.metadata) }
        if let missing {
            Text("当前照片缺少\(missing)，将跳过这些项目。")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else if !compact || !draft.hasMark {
            Text(batch ? "逐张读取所选信息，缺失项自动跳过。" : "自定义文字与拍摄信息均可单独使用。")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field(_ label: String, _ selected: Binding<Bool>) -> some View {
        Button { selected.wrappedValue.toggle() } label: {
            HStack(spacing: 3) {
                Image(systemName: selected.wrappedValue ? "checkmark.circle.fill" : "circle")
                Text(label).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.caption.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 9)
            .foregroundStyle(selected.wrappedValue ? DarkroomStyle.accent : .secondary)
            .background(.white.opacity(0.06), in: Capsule())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected.wrappedValue ? .isSelected : [])
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        step: Double, id: String) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 61, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title).accessibilityIdentifier(id)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0...1)))
                .monospacedDigit().font(.caption).foregroundStyle(DarkroomStyle.accent)
                .frame(width: 46, alignment: .trailing)
        }
    }
}
