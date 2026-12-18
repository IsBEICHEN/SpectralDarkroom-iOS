import SwiftUI

struct ExportControls: View {
    @Binding var options: ExportOptions

    var body: some View {
        Section {
            Picker("格式", selection: $options.format) {
                Text("JPEG").tag(ExportFormat.jpeg)
                Text("PNG · 16 位").tag(ExportFormat.png)
            }
            .pickerStyle(.segmented)
            if options.format == .jpeg {
                HStack {
                    Text("质量")
                    Slider(value: Binding(get: { Double(options.quality) },
                                          set: { options.quality = Int($0.rounded()) }),
                           in: 70...100, step: 1)
                        .accessibilityLabel("JPEG 质量")
                    Text("\(options.quality)%").monospacedDigit().frame(width: 54, alignment: .trailing)
                }
                .font(.subheadline)
            }
            Picker("长边", selection: $options.longEdge) {
                Text("最大可用尺寸").tag(0)
                Text("最高 2560 px").tag(2560)
                Text("最高 1600 px").tag(1600)
            }
            .accessibilityIdentifier("export.edge")
        } header: {
            Text("导出设置 · Display P3")
        } footer: {
            Text(options.format == .png
                 ? "每通道 16 位，采用无损压缩。文件较大，批量导出前请留意存储空间。"
                 : "JPEG 适合日常分享。质量越高，文件通常越大。")
        }
    }
}

struct ExportSheet: View {
    @Binding var options: ExportOptions
    let image: CGImage
    let inputSize: CGSize
    let framing: Framing
    let metadata: PhotoMetadata
    private var sample: PrintSample { PrintSample(image: image, framing: framing, metadata: metadata) }
    let title: String
    let save: () -> Void
    private var size: CGSize {
        options.dimensions(framing.rotated(framing.sourceRect(inputSize).size))
    }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        PrintProof(sample: sample, design: options.design)
                            .frame(width: 104, height: 104)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(.subheadline.weight(.medium))
                            Text("\(Int(size.width)) × \(Int(size.height)) px")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(DarkroomStyle.accent)
                                .accessibilityIdentifier("export.dimensions")
                            Text(framing == Framing() ? "完整画面" : "按当前构图导出")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                DesignLink(design: $options.design, sample: sample)
                ExportControls(options: $options)
                Text("成片会存入相册与导出记录。长边上限为 4096 像素，边框计入画布尺寸。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(.black)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export.save")
                .padding(.horizontal, 22).padding(.vertical, 9)
                .background(.regularMaterial)
            }
            .navigationTitle("导出照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
        .tint(DarkroomStyle.accent)
    }
}
