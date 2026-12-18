import PhotosUI
import SwiftUI

struct BatchPrintView: View {
    let recipe: RenderRecipe
    let title: String
    let recipeName: String?
    let engine: FilmEngine
    @Binding var options: ExportOptions
    let currentImage: CGImage?
    let currentMetadata: PhotoMetadata
    @State private var firstSample: PrintSample?
    @State private var sampleError = false

    private var sample: PrintSample? {
        if !items.isEmpty { return firstSample }
        return currentImage.map {
            PrintSample(image: $0, framing: includeFraming ? recipe.framing : Framing(), metadata: currentMetadata,
                        caption: "当前照片示意 · 选片后预览第一张")
        }
    }

    @State private var includeFraming = false
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotosPickerItem] = []
    @State private var progress = BatchProgress()
    @State private var job: Task<Void, Never>?
    @State private var status = ""
    @State private var attempted = false
    @State private var stopping = false
    @State private var error: String?
    @State private var outputs: [Int: URL] = [:]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "camera.aperture").font(.title).foregroundStyle(DarkroomStyle.accent)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(recipeName ?? "当前配方").font(.headline)
                            Text(title).font(.subheadline)
                            Text(String(format: "胶片曝光 %+.1f EV   ·   Display P3 %@", recipe.settings.exposure, options.format.rawValue))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("整批使用同一配方，按选择顺序逐张保存为新照片。原片和编辑中的照片都会保留。")
                    if recipe.masks.count > 0 { Text("局部蒙版只用于当前照片，不会套用到这一批。") }
                }
                Section {
                    if !attempted {
                        PhotosPicker(selection: $items, maxSelectionCount: 30, selectionBehavior: .ordered,
                                     matching: .images, preferredItemEncoding: .current) {
                            Label(items.isEmpty ? "选择照片" : "已选 \(items.count) 张 · 重新选择",
                                  systemImage: "photo.on.rectangle.angled")
                        }
                        .accessibilityIdentifier("batch.choose")
                        .onChange(of: items) { _, selection in
                            firstSample = nil
                            sampleError = false
                            progress = BatchProgress(count: selection.count)
                        }
                        if !items.isEmpty {
                            if let firstSample {
                                HStack(spacing: 14) {
                                    PrintProof(sample: firstSample, design: options.design)
                                        .frame(width: 98, height: 92)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("首张预览").font(.subheadline.weight(.medium))
                                        Text(options.design.summary).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } else if sampleError {
                                Text("首张预览不可用。仍可设置边框与水印并开始冲印。")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else { ProgressView("正在生成首张预览…") }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 13) {
                            HStack {
                                Text(status).font(.headline).accessibilityIdentifier("batch.status")
                                Spacer()
                                Text("\(progress.completed) / \(items.count)").monospacedDigit()
                            }
                            ProgressView(value: Double(progress.completed), total: Double(items.count))
                            HStack {
                                Label("已保存 \(progress.saved.count)", systemImage: "checkmark.circle")
                                Spacer()
                                Text("失败 \(progress.failures.count)")
                                Spacer()
                                Text("未处理 \(progress.remaining)")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("batch.counts")
                        }
                        .padding(.vertical, 6)
                    }
                    if let job {
                        Button(role: .destructive) {
                            stopping = true
                            status = "正在停止…"
                            job.cancel()
                        } label: {
                            Label("停止冲印", systemImage: "stop.circle")
                        }
                        .disabled(stopping)
                        .accessibilityIdentifier("batch.stop")
                    } else {
                        if attempted && !progress.pending.isEmpty {
                            Button(action: start) {
                                Label("继续冲印剩余 \(progress.pending.count) 张",
                                      systemImage: "play.fill")
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("batch.start")
                        }
                        if attempted {
                            Button("选择下一批") {
                                outputs.removeAll()
                                items = []
                                progress = BatchProgress()
                                attempted = false
                                error = nil
                            }
                            .accessibilityIdentifier("batch.reset")
                        }
                    }
                } header: {
                    Text(attempted ? "冲印进度" : "一次最多 30 张")
                } footer: {
                    if job != nil {
                        Text("冲印时请保持应用在前台。停止后，已写入相册的照片会保留。")
                    } else if let error {
                        Text(error).foregroundStyle(.orange)
                    } else if attempted && !progress.pending.isEmpty {
                        Text("继续冲印只会处理失败或未处理的照片。")
                    } else if attempted {
                        Text("照片已保存到系统相册。可在导出记录中查看和分享本机副本。")
                    } else {
                        Text("建议先用一张照片确认效果，再开始批量冲印。")
                    }
                }
                if !attempted {
                    DesignLink(design: $options.design, sample: sample, batch: true)
                        .disabled(!items.isEmpty && firstSample == nil && !sampleError)
                    ExportControls(options: $options)
                    if recipe.framing != Framing() {
                        Section {
                            Toggle("沿用当前裁剪与旋转", isOn: $includeFraming)
                                .onChange(of: includeFraming) { firstSample = nil }
                        } footer: {
                            Text("按相同比例和位置裁剪每张照片。关闭时保留各自完整画面。")
                        }
                    }
                }
                if !outputs.isEmpty {
                    Section("本批成片") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(outputs.keys.sorted(), id: \.self) { index in
                                if let url = outputs[index] {
                                    ExportThumbnail(url: url)
                                        .accessibilityLabel("第 \(index + 1) 张已保存")
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if !progress.failures.isEmpty {
                    Section("冲印失败") {
                        ForEach(progress.failures.keys.sorted(), id: \.self) { index in
                            Text("第 \(index + 1) 张 · \(progress.failures[index] ?? "")")
                        }
                    }
                }
                if !progress.missingHistory.isEmpty {
                    Section("本机记录") {
                        Text("有 \(progress.missingHistory.count) 张已保存到系统相册，但未能写入应用内的导出记录。")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !attempted && !items.isEmpty {
                    Button(action: start) {
                        Label("开始冲印 \(items.count) 张", systemImage: "play.fill")
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("batch.start")
                    .disabled(progress.pending.isEmpty)
                    .padding(.horizontal, 22).padding(.vertical, 9)
                    .background(.regularMaterial)
                }
            }
            .navigationTitle("批量冲印")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.disabled(job != nil).accessibilityIdentifier("batch.close")
                }
            }
            .interactiveDismissDisabled(job != nil)
            .task(id: SampleKey(items: items, crop: includeFraming, attempted: attempted)) {
                firstSample = nil
                sampleError = false
                guard !attempted, let item = items.first else { return }
                do {
                    let source = try await ImportedPhoto.load(item)
                    try Task.checkCancellation()
                    let request = recipe.forBatch(includeFraming: includeFraming)
                    let proof = FilmEngine(maxEdge: 1152, previewLongEdge: 1024)
                    let image = try await proof.render(url: source.url, recipe: request).image()
                    try Task.checkCancellation()
                    firstSample = PrintSample(image: image, framing: request.framing, metadata: source.metadata,
                                              caption: "第 1 张 · 批量预览")
                } catch {
                    if !Task.isCancelled { sampleError = true }
                }
            }
        }
        .tint(DarkroomStyle.accent)
    }

    private struct SampleKey: Equatable {
        let items: [PhotosPickerItem]
        let crop: Bool
        let attempted: Bool
    }

    private func start() {
        guard job == nil, !items.isEmpty else { return }
        let selection = items, request = recipe.forBatch(includeFraming: includeFraming)
        let output = options
        let pending = progress.pending
        attempted = true
        stopping = false
        status = "准备冲印…"
        error = nil
        job = Task { @MainActor in
            defer { job = nil }
            do {
                try await PhotoExport.authorize()
                try Task.checkCancellation()
                progress.beginRetry()
                for index in pending {
                    try Task.checkCancellation()
                    status = "正在冲印第 \(index + 1) 张"
                    do {
                        let photo = try await ImportedPhoto.load(selection[index])
                        try Task.checkCancellation()
                        let history = try await PhotoExport.save(photo, recipe: request, options: output, engine: engine)
                        progress.recordSaved(index, history: history != nil)
                        outputs[index] = history
                    } catch {
                        try Task.checkCancellation()
                        progress.recordFailure(index, reason: error.localizedDescription)
                    }
                }
                status = progress.failures.isEmpty ? "冲印完成" : "部分照片未能保存"
            } catch {
                if Task.isCancelled { status = "已停止" }
                else {
                    status = "未能开始冲印"
                    self.error = error.localizedDescription
                }
            }
            await engine.releaseResources()
        }
    }
}
