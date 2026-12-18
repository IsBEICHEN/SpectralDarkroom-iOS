import CoreGraphics
import Foundation
import PhotosUI
import SwiftUI
import UIKit

@main
struct SpectralDarkroomApp: App {
    init() { ImportedPhoto.removeAbandonedFiles() }

    var body: some Scene {
        WindowGroup {
            EditorView()
        }
    }
}

private enum StockSort: String {
    case defaultOrder = "default"
    case name = "name"
    case iso = "iso"
    case recent = "recent"
    case custom = "custom"

    var title: String {
        switch self {
        case .defaultOrder: "默认"
        case .name: "名称"
        case .iso: "感光度"
        case .recent: "最近使用"
        case .custom: "自定义"
        }
    }
}

private struct ThumbnailRequest: Equatable {
    let url: URL
    let recipe: RenderRecipe
}

private struct StockPreviewCard: View {
    let stock: Stock
    let chosen: Bool
    let available: Bool
    let isFilm: Bool
    let photo: ImportedPhoto?
    let candidate: RenderRecipe
    let thumbnails: FilmEngine
    let paused: Bool
    let favorite: Bool
    let toggleFavorite: () -> Void
    let action: () -> Void
    @State private var lastRequest: ThumbnailRequest?
    @State private var thumbnail: CGImage?
    @State private var failed: ThumbnailRequest?

    private var request: ThumbnailRequest? {
        guard available, let photo else { return nil }
        return ThumbnailRequest(url: photo.url, recipe: candidate)
    }

    @ViewBuilder private var artwork: some View {
        if let request {
            if lastRequest == request, let thumbnail {
                Image(uiImage: candidate.framing.display(thumbnail)).resizable().scaledToFill()
            } else if failed == request {
                Text("预览不可用").font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small).tint(.white)
            }
        } else if let url = Bundle.main.url(forResource: stock.id, withExtension: "jpg",
                                            subdirectory: isFilm ? "StockPreviews/films" : "StockPreviews/papers"),
                  let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFill()
        }
    }

    private func makeThumbnail() async {
        guard let request, lastRequest != request, let photo else { return }
        defer { withExtendedLifetime(photo) {} }
        do {
            try await Task.sleep(for: .milliseconds(180))
            let result = try await thumbnails.render(url: request.url, recipe: request.recipe)
            try Task.checkCancellation()
            thumbnail = try result.image()
            lastRequest = request
            failed = nil
        } catch {
            if !Task.isCancelled { failed = request }
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 15)
                    .fill(
                        LinearGradient(
                            colors: chosen
                                ? [Color(red: 0.31, green: 0.26, blue: 0.20),
                                   Color(red: 0.18, green: 0.18, blue: 0.17)]
                                : [Color.white.opacity(0.09), Color.white.opacity(0.045)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                artwork
                    .frame(width: 160, height: 114)
                    .clipped()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.86)],
                    startPoint: .top, endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 3) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(chosen ? DarkroomStyle.accent : .white.opacity(0.75))
                    Spacer(minLength: 0)
                    Text(stock.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(stock.strongHalation ? "强光晕 · \(stock.originalName)" : stock.originalName)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
                .padding(12)
            }
            .frame(width: 160, height: 114)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(chosen ? DarkroomStyle.accent.opacity(0.8)
                                         : .white.opacity(0.12), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.36)
        .accessibilityLabel(available ? stock.label : "\(stock.label)，当前胶片不可搭配")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityValue(request != nil && request == lastRequest ? "当前照片预览" : "")
        .overlay(alignment: .topTrailing) {
            if isFilm {
                Button(action: toggleFavorite) {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(favorite ? DarkroomStyle.accent : .white)
                        .frame(width: 28, height: 28)
                        .background(.black.opacity(0.48), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((favorite ? "取消收藏" : "收藏") + stock.label)
                .accessibilityIdentifier("favorite.\(stock.id)")
            }
        }
        .task(id: paused ? nil : request, priority: .utility) {
            if !paused { await makeThumbnail() }
        }
    }
}

enum DarkroomStyle {
    static let background = Color(red: 0.055, green: 0.060, blue: 0.064)
    static let panel = Color(red: 0.105, green: 0.110, blue: 0.114)
    static let accent = Color(red: 0.91, green: 0.72, blue: 0.47)
    static let muted = Color(red: 0.62, green: 0.63, blue: 0.62)
}

private struct GlassActionStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct NavigationGlass: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

private struct ExportRecord: Identifiable {
    let url: URL
    let date: Date
    var id: URL { url }
}

private enum EditPanel: String, CaseIterable {
    case film = "胶片"
    case paper = "相纸"
    case adjust = "微调"

    var symbol: String {
        switch self {
        case .film: "camera.aperture"
        case .paper: "square.stack.3d.up"
        case .adjust: "slider.horizontal.3"
        }
    }
}

private struct EditorView: View {
    @State private var photo: ImportedPhoto?
    @State private var displayedRecipe: RenderRecipe?
    @State private var drafts = DraftStore()
    @State private var draftTask: Task<Void, Never>?
    @State private var draftStatus = "自动草稿"
    @State private var didCheckDraft = false
    @State private var confirmDiscard = false
    @State private var draftError: String?
    @AppStorage("draftsEnabled") private var draftsEnabled = true
    @AppStorage("editorHistogram") private var editorHistogram = false
    @AppStorage("colorHistogram") private var colorHistogram = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var previewTask: Task<Void, Never>?
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var savedNotice = false
    @State private var confirmRemoval = false
    @State private var removalError = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var preview: CGImage?
    @State private var original: CGImage?
    @State private var inputSize = CGSize.zero
    @State private var edits = EditHistory(.initial)
    @State private var isSliding = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showingHistory = false
    @State private var records: [ExportRecord] = []
    @State private var selectedRecord: ExportRecord?
    private var isWorking: Bool { isImporting || isExporting || previewTask != nil }
    @State private var error: String?
    @State private var activePanel: EditPanel = .film
    @State private var showingAdjustments = false
    @State private var showingColor = false
    @State private var showingMasks = false
    @State private var showingCrop = false
    @State private var showingExport = false
    @State private var pendingExport = false
    @State private var exportOptions = ExportOptions()
    @State private var showingStockOrder = false
    @State private var showingStockBrowser = false
    @State private var browsingFilm = true
    @State private var stockQuery = ""
    @State private var browserCategory = "全部"
    @State private var editingFilmOrder = true
    @State private var draftOrder: [String] = []
    @AppStorage("filmStockSort") private var filmSort = StockSort.defaultOrder.rawValue
    @AppStorage("paperStockSort") private var paperSort = StockSort.defaultOrder.rawValue
    @AppStorage("filmCustomOrder") private var filmOrder = ""
    @AppStorage("paperCustomOrder") private var paperOrder = ""
    @AppStorage("filmRecentUse") private var filmRecentUse = ""
    @AppStorage("paperRecentUse") private var paperRecentUse = ""
    @State private var recipe = RenderRecipe.initial
    @State private var engine = FilmEngine()
    @State private var thumbnails = FilmEngine(maxEdge: 320, previewLongEdge: 800)
    @State private var library = RecipeLibrary()
    @State private var luts = LUTLibrary()
    @State private var showingRecipes = false
    @State private var showingBatch = false
    @State private var favoritesOnly = false

    private let catalog = StockCatalog.load()
    private var film: String { recipe.film }
    private var paper: String { recipe.paper }
    private var scanFilm: Bool { recipe.scanFilm }
    private var settings: RenderSettings { recipe.settings }

    private var selectedGrade: PaperGrades.Grade? {
        recipe.usesGrades ? PaperGrades.bundled?.grades[settings.paperGrade] : nil
    }

    private var printRange: ClosedRange<Double> {
        settings.exposureRange(grade: selectedGrade)
    }

    private func editorLayout(_ size: CGSize) -> some View {
        let wide = size.width > size.height
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let panelHeight = wide ? max(180, size.height - 100) : (size.height < 690 ? 208 : 242)
        return layout {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, wide ? 12 : 22)
                    .padding(.top, 8)
                    .padding(.bottom, wide ? 8 : 14)
                photoStage()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, wide ? 8 : 18)
                    .padding(.bottom, wide ? 8 : 16)
            }
            VStack(spacing: 0) {
                controls
                    .frame(height: panelHeight)
                    .frame(maxWidth: .infinity)
                    .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 28))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28)
                            .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                bottomNavigation
            }
            .frame(width: wide ? min(382, size.width * 0.49) : nil)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            editorLayout(geometry.size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DarkroomStyle.background.ignoresSafeArea())
                .preferredColorScheme(.dark)
                .tint(DarkroomStyle.accent)
                .disabled(isImporting || isExporting)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Task {
                        await thumbnails.releaseResources()
                        await engine.releaseResources()
                    }
                }
                .task { await restoreDraft() }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active && !isImporting {
                        finishSlider()
                        if recipe != displayedRecipe { saveDraft(recipe) }
                    }
                }
                .onChange(of: displayedRecipe) { _, completed in
                    if let completed, !isSliding, completed == recipe && !isImporting {
                        saveDraft(completed)
                    }
                }
                .onDisappear {
                    previewTask?.cancel()
                    previewTask = nil
                }
                .onAppear {
                    if displayedRecipe != recipe { schedulePreview() }
                }
                .onChange(of: luts.items) { _, _ in
                    recipe = luts.resolved(recipe)
                }
                .onChange(of: recipe) { previous, next in
                    if previous.film != next.film && !library.favorites.contains(next.film) {
                        favoritesOnly = false
                    }
                    if !isSliding { edits.commit(next) }
                    schedulePreview(interactive: isSliding)
                }
                .onChange(of: selectedPhoto) { _, item in
                    guard let item else { return }
                    importPhoto(item)
                }
                .sheet(isPresented: $showingRecipes) {
                    RecipeShelf(library: library, luts: luts, current: recipe.portable, catalog: catalog) { saved in
                        var next = luts.resolved(saved)
                        next.framing = recipe.framing
                        next.masks = recipe.masks
                        recipe = next
                        markUsed(saved.film, isFilm: true)
                        if !saved.scanFilm { markUsed(saved.paper, isFilm: false) }
                    }
                }
                .sheet(isPresented: $showingBatch) {
                    BatchPrintView(recipe: recipe, title: outputTitle,
                                   recipeName: library.recipes.first { luts.resolved($0.recipe) == recipe.portable }?.name,
                                   engine: engine, options: $exportOptions,
                                   currentImage: preview, currentMetadata: photo?.metadata ?? PhotoMetadata())
                        .task { await thumbnails.releaseResources() }
                }
                .sheet(isPresented: $showingCrop) {
                    if let preview {
                        CropEditor(image: preview, draft: recipe.framing) { recipe.framing = $0 }
                    }
                }
                .sheet(isPresented: $showingMasks, onDismiss: finishSlider) {
                    if let preview {
                        MaskEditor(image: preview, framing: recipe.framing, masks: $recipe.masks,
                                   busy: previewTask != nil, editing: { active in
                            if active { isSliding = true } else { finishSlider() }
                        }) { editActions }
                    }
                }
                .sheet(isPresented: $showingColor, onDismiss: finishSlider) {
                    colorSheet
                }
                .sheet(isPresented: $showingExport, onDismiss: {
                    if pendingExport { pendingExport = false; exportPhoto() }
                }) {
                    if let preview {
                        ExportSheet(options: $exportOptions, image: preview, inputSize: inputSize,
                                    framing: recipe.framing, metadata: photo?.metadata ?? PhotoMetadata(),
                                    title: outputTitle + (recipe.masks.count > 0 ? "\n局部蒙版 · \(recipe.masks.count)" : "")) {
                            pendingExport = true
                            showingExport = false
                        }
                    }
                }
                .sheet(isPresented: $showingHistory) {
                    historyView
                }
                .sheet(isPresented: $showingAdjustments, onDismiss: finishSlider) {
                    adjustmentSheet
                }
                .sheet(isPresented: $showingStockOrder) {
                    stockOrderSheet
                }
                .sheet(isPresented: $showingStockBrowser) {
                    stockBrowserSheet
                }
                .confirmationDialog("关闭自动保存并删除本机草稿？", isPresented: $confirmDiscard,
                                    titleVisibility: .visible) {
                    Button("关闭并删除草稿", role: .destructive) { discardDraft() }
                    Button("取消", role: .cancel) { }
                } message: {
                    Text("当前照片仍可继续编辑，原片、已保存的配方和导出记录都会保留。")
                }
                .alert("已保存到系统相册", isPresented: $savedNotice) {
                    Button("好") { }
                }
                .alert("暗房提示", isPresented: Binding(
                    get: { error != nil },
                    set: { if !$0 { error = nil } }
                )) {
                    Button("好") { error = nil }
                } message: {
                    Text(error ?? "")
                }
        }
    }

    private var editActions: some View {
        HStack(spacing: 0) {
            Button {
                if let previous = edits.undo() { recipe = luts.resolved(previous) }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!edits.canUndo)
            .accessibilityLabel("撤销")
            .accessibilityIdentifier("editor.undo")
            Button {
                if let next = edits.redo() { recipe = luts.resolved(next) }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!edits.canRedo)
            .accessibilityLabel("重做")
            .accessibilityIdentifier("editor.redo")
        }
        .font(.system(size: 17, weight: .medium))
        .buttonStyle(.borderless)
        .disabled(isSliding)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SPECTRAL")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .tracking(3.8)
                    .foregroundStyle(DarkroomStyle.accent)
                Text("暗房")
                    .font(.system(size: 29, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if photo != nil || edits.canUndo || edits.canRedo {
                editActions
                    .background(.white.opacity(0.065), in: Capsule())
            }
            PhotosPicker(selection: $selectedPhoto, matching: .images,
                         preferredItemEncoding: .current) {
                Label("相册", systemImage: "photo.badge.plus")
                    .labelStyle(.iconOnly)
                    .frame(width: 26, height: 32)
            }
            .modifier(GlassActionStyle())
            .accessibilityLabel("从相册选取照片")
            Button {
                showingExport = true
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 26, height: 32)
            }
            .modifier(GlassActionStyle())
            .accessibilityLabel("导出到相册")
            .disabled(photo == nil || isWorking || isSliding || displayedRecipe != recipe)
        }
    }

    private func photoStage(inSheet: Bool = false) -> some View {
        GeometryReader { area in
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.black.opacity(0.38))
                if let preview, let original {
                    PhotoCanvas(edited: preview, original: original, framing: recipe.framing)
                        .id(photo?.url)
                } else {
                    VStack(spacing: 18) {
                        Image(systemName: "photo.artframe")
                            .font(.system(size: 42, weight: .ultraLight))
                            .foregroundStyle(DarkroomStyle.accent.opacity(0.8))
                        VStack(spacing: 7) {
                            Text("把照片带进暗房")
                                .font(.system(size: 22, weight: .medium, design: .serif))
                                .foregroundStyle(.white)
                            Text("从相册选一张照片，试试胶片与相纸的组合")
                                .font(.system(size: 13))
                                .foregroundStyle(DarkroomStyle.muted)
                                .multilineTextAlignment(.center)
                        }
                        PhotosPicker(selection: $selectedPhoto, matching: .images,
                                     preferredItemEncoding: .current) {
                            Label("从相册选取", systemImage: "photo.on.rectangle")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DarkroomStyle.accent)
                        .foregroundStyle(.black)
                    }
                    .padding(18)
                }
                if isImporting || isExporting {
                    Color.black.opacity(0.35)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    ProgressView(isImporting ? "正在导入" : "正在导出")
                        .tint(DarkroomStyle.accent)
                        .padding(18)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .frame(width: area.size.width, height: area.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .bottomTrailing) {
                if let preview, !isImporting && !isExporting,
                   inSheet || (!showingColor && !showingAdjustments) {
                    HistogramOverlay(image: preview, framing: recipe.framing,
                                     visible: showingColor ? $colorHistogram : $editorHistogram)
                }
            }
            .overlay(alignment: .topTrailing) {
                if previewTask != nil && !isSliding {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                        .padding(8)
                        .background(.black.opacity(0.55), in: Circle())
                        .padding(10)
                        .allowsHitTesting(false)
                        .accessibilityLabel("正在更新预览")
                }
            }
        }
    }

    private var outputTitle: String {
        let stocks = catalog.description(of: recipe)
        guard let lut = recipe.lut else { return stocks }
        return stocks + "\nLUT · " + lut.summary
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack {
                Text(activePanel.rawValue)
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                Spacer()
                HStack(spacing: 12) {
                    if photo != nil {
                        Button { showingMasks = true } label: {
                            Label(recipe.masks.count == 0 ? "局部" : "局部 \(recipe.masks.count)",
                                  systemImage: "circle.dashed")
                        }
                        .disabled(isWorking)
                        .accessibilityIdentifier("editor.masks")
                        Button { showingCrop = true } label: { Label("裁剪", systemImage: "crop") }
                            .disabled(isWorking)
                            .accessibilityIdentifier("editor.crop")
                    }
                    Button { showingRecipes = true } label: {
                        Label("配方", systemImage: "bookmark")
                    }
                    .accessibilityIdentifier("editor.recipes")
                    Button { showingBatch = true } label: {
                        Label("批量冲印", systemImage: "square.stack")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("editor.batch")
                }
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .disabled(isSliding)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)

            ScrollView {
                Group {
                    switch activePanel {
                    case .film:
                        stockChoices(catalog.films, subtitle: "FILM STOCK", isFilm: true)
                    case .paper:
                        if selectedFilm?.positive == true {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("直接扫描", systemImage: "scanner")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(DarkroomStyle.accent)
                                Text("反转片按原始胶片观看，无需选择相纸")
                                    .font(.system(size: 12))
                                    .foregroundStyle(DarkroomStyle.muted)
                            }
                            .padding(.horizontal, 24)
                        } else {
                            stockChoices(catalog.papers, subtitle: "PRINT PAPER", isFilm: false)
                        }
                    case .adjust:
                        VStack(alignment: .leading, spacing: 8) {
                            adjustment("胶片曝光", value: $recipe.settings.exposure, range: -8...8,
                                       format: "%.1f EV")
                            if !scanFilm {
                                adjustment("印相曝光", value: $recipe.settings.printExposure, range: printRange,
                                           format: "%.2f")
                            }
                            HStack {
                                Button { showingColor = true } label: {
                                    Label("调色与效果", systemImage: "chart.line.uptrend.xyaxis")
                                }
                                .accessibilityIdentifier("editor.color")
                                Spacer()
                                Button { showingAdjustments = true } label: {
                                    Label("全部参数", systemImage: "slider.horizontal.3")
                                }
                                .accessibilityLabel("展开全部微调参数")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 24)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 13)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)

            HStack(spacing: 7) {
                Circle()
                    .fill(photo == nil ? DarkroomStyle.muted : DarkroomStyle.accent)
                    .frame(width: 6, height: 6)
                Text(photo == nil ? "等待照片" : "长按对比 · 双指缩放")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                draftMenu
            }
            .foregroundStyle(DarkroomStyle.muted)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 9)
        }
    }

    private var draftMenu: some View {
        Menu {
            if draftsEnabled {
                Section("本机仅保留最近一张照片和编辑参数") {
                    if let draftError { Text(draftError) }
                    if photo != nil {
                        Button("立即保存", systemImage: "square.and.arrow.down") { saveDraft(recipe) }
                    }
                    Button("关闭并删除草稿", systemImage: "trash", role: .destructive) {
                        confirmDiscard = true
                    }
                }
            } else {
                Button("开启自动保存", systemImage: "doc.badge.plus") {
                    draftsEnabled = true
                    draftStatus = "自动草稿"
                    saveDraft(recipe)
                }
            }
        } label: {
            Label(draftsEnabled ? draftStatus : "草稿已关闭",
                  systemImage: !draftsEnabled ? "doc" : (draftError == nil ? "doc.badge.clock" : "exclamationmark.triangle"))
                .font(.system(size: 11))
                .foregroundStyle(draftError == nil ? DarkroomStyle.muted : .orange)
                .contentShape(Rectangle().inset(by: -8))
        }
        .accessibilityIdentifier("editor.draft")
    }

    private var selectedFilm: Stock? {
        catalog.films.first(where: { $0.id == film })
    }

    private var bottomNavigation: some View {
        HStack(spacing: 10) {
            GeometryReader { area in
                navigationItems
                    .frame(width: area.size.width, height: 58)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { gesture in
                                guard abs(gesture.translation.width) >
                                      abs(gesture.translation.height) else { return }
                                let width = area.size.width
                                guard width > 0 else { return }
                                let index = min(max(Int(gesture.location.x / (width / 3)), 0), 2)
                                let panel = EditPanel.allCases[index]
                                if activePanel != panel {
                                    withAnimation(.snappy(duration: 0.16)) {
                                        activePanel = panel
                                    }
                                }
                            }
                    )
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .modifier(NavigationGlass())
            Button {
                records = loadRecords()
                showingHistory = true
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(NavigationGlass())
            .accessibilityLabel("导出记录")
        }
        .padding(.horizontal, 18)
        .frame(height: 78)
        .frame(maxWidth: .infinity)
        .background(DarkroomStyle.background)
    }

    private var navigationItems: some View {
        HStack(spacing: 0) {
            ForEach(EditPanel.allCases, id: \.self) { panel in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { activePanel = panel }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: panel.symbol)
                            .font(.system(size: 20, weight: .medium))
                            .frame(height: 23)
                        Text(panel.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                    }
                        .foregroundStyle(activePanel == panel ? DarkroomStyle.accent : .white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(activePanel == panel ? .white.opacity(0.14) : .clear,
                                    in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .id(panel)
                .accessibilityAddTraits(activePanel == panel ? .isSelected : [])
            }
        }
        .padding(3)
    }

    private func stockChoices(_ stocks: [Stock], subtitle: String, isFilm: Bool) -> some View {
        let sort = StockSort(rawValue: isFilm ? filmSort : paperSort) ?? .defaultOrder
        let sorted = orderedStocks(stocks, isFilm: isFilm)
        let filtered = favoritesOnly ? sorted.filter { library.favorites.contains($0.id) } : sorted
        let ordered = isFilm ? filtered : sorted.filter(isPaperCompatible)
            + sorted.filter { !isPaperCompatible($0) }
        let selected = isFilm ? film : paper
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(photo == nil ? subtitle : "本片预览")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(DarkroomStyle.muted)
                Spacer()
                if isFilm {
                    Button {
                        favoritesOnly.toggle()
                    } label: {
                        Label(favoritesOnly ? "全部" : "收藏", systemImage: favoritesOnly ? "square.grid.2x2" : "star.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .accessibilityIdentifier("editor.favorites")
                }
                Button {
                    browsingFilm = isFilm
                    stockQuery = ""
                    browserCategory = "全部"
                    showingStockBrowser = true
                } label: {
                    Label("查找", systemImage: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                }
                .accessibilityLabel(isFilm ? "查找胶片" : "查找相纸")
                Menu {
                    ForEach(isFilm ? [StockSort.defaultOrder, .name, .iso, .recent, .custom]
                                   : [StockSort.defaultOrder, .name, .recent, .custom],
                            id: \.rawValue) { option in
                        Button {
                            if isFilm { filmSort = option.rawValue }
                            else { paperSort = option.rawValue }
                            if option == .custom { openStockOrder(isFilm: isFilm) }
                        } label: {
                            if sort == option {
                                Label(option.title, systemImage: option == .custom
                                      ? "line.3.horizontal.decrease" : "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    Label("排序：\(sort.title)", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                }
                .accessibilityLabel("材料排序")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .padding(.horizontal, 24)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        if isFilm && ordered.isEmpty && favoritesOnly {
                            Button("还没有收藏，返回全部胶片点亮星标") { favoritesOnly = false }
                                .font(.subheadline)
                                .frame(height: 114)
                        }
                        ForEach(ordered) { stock in
                            let chosen = selected == stock.id
                            let available = isFilm || isPaperCompatible(stock)
                            StockPreviewCard(
                                stock: stock, chosen: chosen, available: available,
                                isFilm: isFilm, photo: photo,
                                candidate: recipe.selecting(stock, isFilm: isFilm),
                                thumbnails: thumbnails,
                                paused: isWorking || isSliding || showingBatch || showingRecipes || showingHistory
                                    || showingCrop || showingColor || showingMasks || showingExport,
                                favorite: library.favorites.contains(stock.id),
                                toggleFavorite: { toggleFavorite(stock) }
                            ) {
                                chooseStock(stock, isFilm: isFilm)
                            }
                            .id(stock.id)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    DispatchQueue.main.async { proxy.scrollTo(selected, anchor: .center) }
                }
                .onChange(of: activePanel) { _, panel in
                    if panel == (isFilm ? .film : .paper) {
                        DispatchQueue.main.async { proxy.scrollTo(selected, anchor: .center) }
                    }
                }
                .onChange(of: selected) { _, id in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: favoritesOnly) { _, _ in
                    let target = ordered.contains { $0.id == selected } ? selected : ordered.first?.id
                    if let target { DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) } }
                }
                .onChange(of: sort) { _, _ in
                    DispatchQueue.main.async { proxy.scrollTo(selected, anchor: .center) }
                }
            }
            .id(isFilm ? "film-cards" : "paper-cards")
        }
    }

    private func toggleFavorite(_ stock: Stock) {
        do {
            try library.toggleFavorite(stock.id)
            if library.favorites.isEmpty { favoritesOnly = false }
        } catch { self.error = error.localizedDescription }
    }

    private func chooseStock(_ stock: Stock, isFilm: Bool) {
        guard isFilm || isPaperCompatible(stock) else { return }
        recipe = recipe.selecting(stock, isFilm: isFilm)
        if isFilm {
            markUsed(stock.id, isFilm: true)
            if !library.favorites.contains(stock.id) { favoritesOnly = false }
        }
        if !scanFilm { markUsed(paper, isFilm: false) }
    }

    private func isPaperCompatible(_ stock: Stock) -> Bool {
        selectedFilm?.positive == false
            && (selectedFilm?.calibratedPapers.contains(stock.id) ?? false)
    }

    private func orderedStocks(_ stocks: [Stock], isFilm: Bool) -> [Stock] {
        let sort = StockSort(rawValue: isFilm ? filmSort : paperSort) ?? .defaultOrder
        let custom = (isFilm ? filmOrder : paperOrder).split(separator: ",").map(String.init)
        let recent = recentUse(isFilm: isFilm)
        let initial = Dictionary(uniqueKeysWithValues: stocks.enumerated().map { ($0.element.id, $0.offset) })
        switch sort {
        case .defaultOrder:
            return stocks
        case .name:
            return stocks.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        case .iso:
            return stocks.sorted {
                $0.iso == $1.iso
                    ? $0.label.localizedStandardCompare($1.label) == .orderedAscending
                    : $0.iso < $1.iso
            }
        case .recent:
            return stocks.sorted {
                let first = recent[$0.id] ?? 0
                let second = recent[$1.id] ?? 0
                return first == second
                    ? (initial[$0.id] ?? 0) < (initial[$1.id] ?? 0)
                    : first > second
            }
        case .custom:
            return stocks.sorted {
                let first = custom.firstIndex(of: $0.id) ?? custom.count + (initial[$0.id] ?? 0)
                let second = custom.firstIndex(of: $1.id) ?? custom.count + (initial[$1.id] ?? 0)
                return first < second
            }
        }
    }

    private func recentUse(isFilm: Bool) -> [String: TimeInterval] {
        let stored = isFilm ? filmRecentUse : paperRecentUse
        return (try? JSONDecoder().decode([String: TimeInterval].self, from: Data(stored.utf8))) ?? [:]
    }

    private func markUsed(_ id: String, isFilm: Bool) {
        var usage = recentUse(isFilm: isFilm)
        usage[id] = Date().timeIntervalSince1970
        guard let data = try? JSONEncoder().encode(usage),
              let value = String(data: data, encoding: .utf8) else { return }
        if isFilm { filmRecentUse = value }
        else { paperRecentUse = value }
    }

    private func openStockOrder(isFilm: Bool) {
        editingFilmOrder = isFilm
        draftOrder = orderedStocks(isFilm ? catalog.films : catalog.papers, isFilm: isFilm)
            .map(\.id)
        showingStockOrder = true
    }

    private var stockOrderSheet: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(draftOrder, id: \.self) { id in
                        if let stock = (editingFilmOrder ? catalog.films : catalog.papers)
                            .first(where: { $0.id == id }) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(stock.label)
                                Text(stock.originalName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { source, destination in
                        draftOrder.move(fromOffsets: source, toOffset: destination)
                        let stored = draftOrder.joined(separator: ",")
                        if editingFilmOrder {
                            filmOrder = stored
                            filmSort = StockSort.custom.rawValue
                        } else {
                            paperOrder = stored
                            paperSort = StockSort.custom.rawValue
                        }
                    }
                } header: {
                    Text("拖动右侧手柄调整显示顺序")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(editingFilmOrder ? "排列胶片" : "排列相纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showingStockOrder = false }
                }
            }
        }
    }

    private var browserCategories: [String] {
        if browsingFilm {
            return ["全部", "我的收藏", "彩色负片", "电影负片", "黑白胶片", "反转片"]
        }
        let available = Set(catalog.papers.map(\.category))
        return ["全部", "推荐搭配", "彩色相纸", "电影拷贝", "黑白相纸"]
            .filter { $0 == "全部" || $0 == "推荐搭配" || available.contains($0) }
    }

    private var browserStocks: [Stock] {
        let all = browsingFilm ? catalog.films : catalog.papers
        let sorted = orderedStocks(all, isFilm: browsingFilm)
        let ordered = browsingFilm ? sorted : sorted.filter(isPaperCompatible)
            + sorted.filter { !isPaperCompatible($0) }
        return ordered.filter { stock in
            let matchesCategory: Bool
            if browserCategory == "我的收藏" {
                matchesCategory = library.favorites.contains(stock.id)
            } else if browserCategory == "推荐搭配" {
                matchesCategory = stock.id == selectedFilm?.targetPrint
            } else {
                matchesCategory = browserCategory == "全部" || stock.category == browserCategory
            }
            return matchesCategory && (stockQuery.isEmpty ||
                stock.label.localizedStandardContains(stockQuery) ||
                stock.originalName.localizedStandardContains(stockQuery) ||
                stock.id.localizedStandardContains(stockQuery))
        }
    }

    private func matchDescription(_ stock: Stock) -> String {
        if browsingFilm {
            if stock.strongHalation { return "强光晕 · 明亮文字和边缘可能发光" }
            if stock.positive { return "反转片 · 自动直接扫描" }
            return stock.category
        }
        guard let selected = selectedFilm else { return stock.category }
        if selected.targetPrint == stock.id { return "推荐搭配 · \(stock.category)" }
        return isPaperCompatible(stock)
            ? "可搭配 · \(stock.category)"
            : "当前胶片不可搭配"
    }

    private var stockBrowserSheet: some View {
        NavigationStack {
            List {
                Section {
                    Picker("类型", selection: $browserCategory) {
                        ForEach(browserCategories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    Text(browsingFilm
                         ? "CineStill 800T 的强光晕来自原始胶片配置，可在微调中调低或关闭。"
                         : "可搭配的相纸排在前面；置灰的相纸没有对应滤色数据，无法选择。")
                }
                Section {
                    ForEach(browserStocks) { stock in
                        Button {
                            chooseStock(stock, isFilm: browsingFilm)
                            showingStockBrowser = false
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(stock.label)
                                        .foregroundStyle(.primary)
                                    Text(stock.originalName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(matchDescription(stock))
                                        .font(.caption2)
                                        .foregroundStyle(stock.strongHalation
                                                         ? DarkroomStyle.accent : .secondary)
                                }
                                Spacer(minLength: 0)
                                if browsingFilm && library.favorites.contains(stock.id) {
                                    Image(systemName: "star.fill").foregroundStyle(DarkroomStyle.accent)
                                }
                                if stock.id == (browsingFilm ? film : paper) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(DarkroomStyle.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .disabled(!browsingFilm && !isPaperCompatible(stock))
                        .opacity(browsingFilm || isPaperCompatible(stock) ? 1 : 0.4)
                    }
                } header: {
                    Text("共 \(browserStocks.count) 项")
                }
            }
            .searchable(text: $stockQuery, prompt: "搜索名称、品牌或感光度")
            .navigationTitle(browsingFilm ? "选择胶片" : "选择相纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showingStockBrowser = false }
                }
            }
        }
    }

    private func constrainSettings() {
        let grade = selectedGrade
        recipe.settings.constrain(grade: grade)
    }

    private func finishSlider() {
        guard isSliding else { return }
        isSliding = false
        edits.commit(recipe)
        if recipe == displayedRecipe { saveDraft(recipe) }
        schedulePreview()
    }

    private func adjustment(_ title: String, value: Binding<Double>,
                            range: ClosedRange<Double>, format: String) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .foregroundStyle(.white)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(DarkroomStyle.accent)
            }
            .font(.system(size: 13, weight: .medium))
            Slider(value: value, in: range) { editing in
                if editing { isSliding = true } else { finishSlider() }
            }
            .accessibilityLabel(title)
            .accessibilityValue(String(format: format, value.wrappedValue))
        }
        .padding(.horizontal, showingAdjustments ? 0 : 24)
    }

    private func switchAdjustment(_ title: String, value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value)
            .font(.system(size: 14))
    }

    private var adjustmentList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                adjustmentGroup("拍摄与底片") {
                    switchAdjustment("自动测光", value: $recipe.settings.autoExposure)
                    adjustment("胶片曝光", value: $recipe.settings.exposure, range: -8...8, format: "%.1f EV")
                    adjustment("画幅宽度", value: $recipe.settings.filmFormat, range: 4...200, format: "%.0f mm")
                    adjustment("镜头模糊", value: $recipe.settings.lensBlur, range: 0...50, format: "%.1f µm")
                    adjustment("底片曲线", value: $recipe.settings.densityGamma, range: 0.2...4, format: "%.2f")
                    adjustment("扫描镜头模糊", value: $recipe.settings.scannerBlur, range: 0...20,
                               format: "%.1f")
                }
                adjustmentGroup("场景宽容度") {
                    switchAdjustment("启用宽容度映射", value: $recipe.settings.latitudeActive)
                    adjustment("高光拐点", value: $recipe.settings.highlightKnee, range: settings.highlightRange,
                               format: "%+.1f EV")
                    adjustment("高光空间", value: $recipe.settings.highlightRoom, range: 0...8,
                               format: "%.1f EV")
                    adjustment("暗部拐点", value: $recipe.settings.shadowKnee, range: settings.shadowRange,
                               format: "%+.1f EV")
                    adjustment("暗部空间", value: $recipe.settings.shadowRoom, range: 0...8,
                               format: "%.1f EV")
                    adjustment("过渡柔和度", value: $recipe.settings.latitudeRolloff, range: 1...4,
                               format: "%.1f")
                }
                if !scanFilm {
                    adjustmentGroup("放大与印相") {
                        if paper == "ilford_multigrade_iv_rc" {
                            Picker("黑白相纸反差等级", selection: Binding(
                                get: { settings.paperGrade },
                                set: { grade in
                                    recipe.settings.paperGrade = grade
                                    constrainSettings()
                                }
                            )) {
                                ForEach(["00", "0", "1", "2", "3", "4", "5"], id: \.self) {
                                    Text($0).tag($0)
                                }
                            }
                        }
                        adjustment("印相曝光", value: $recipe.settings.printExposure, range: printRange, format: "%.2f")
                        adjustment("滤色幅度", value: $recipe.settings.filterScale, range: 1...60, format: "%.0f CC")
                        adjustment("品红滤色", value: $recipe.settings.magenta, range: -1...1, format: "%+.2f")
                        adjustment("黄色滤色", value: $recipe.settings.yellow, range: -1...1, format: "%+.2f")
                        adjustment("预曝光", value: $recipe.settings.preflash, range: 0...1, format: "%.2f")
                    }
                }
                adjustmentGroup("胶片质感") {
                    switchAdjustment("颗粒", value: $recipe.settings.grainActive)
                    adjustment("颗粒强度", value: $recipe.settings.grain, range: 0...2, format: "%.2f")
                    switchAdjustment("光晕", value: $recipe.settings.halationActive)
                    adjustment("光晕面积", value: $recipe.settings.halation, range: 0...4, format: "%.2f")
                    adjustment("高光光晕补偿", value: $recipe.settings.halationBoost, range: 0...8,
                               format: "%.1f EV")
                    adjustment("散射", value: $recipe.settings.scatter, range: 0...1, format: "%.2f")
                    switchAdjustment("移除防光晕层", value: $recipe.settings.antiHalationRemoved)
                    switchAdjustment("成色剂耦合", value: $recipe.settings.dirActive)
                    adjustment("耦合强度", value: $recipe.settings.dirCouplers, range: 0...4, format: "%.2f")
                }
                adjustmentGroup("相纸与局部反差") {
                    switchAdjustment("扫描白点校正", value: $recipe.settings.scannerWhite)
                    switchAdjustment("扫描黑点校正", value: $recipe.settings.scannerBlack)
                    if !scanFilm {
                        switchAdjustment("相纸眩光", value: $recipe.settings.glareActive)
                        adjustment("眩光面积", value: $recipe.settings.glare, range: 0...30, format: "%.1f")
                        switchAdjustment("反差蒙版", value: $recipe.settings.contrastMaskActive)
                        adjustment("高光", value: $recipe.settings.contrastHighlights, range: 0...3, format: "%.2f")
                        adjustment("阴影", value: $recipe.settings.contrastShadows, range: 0...3, format: "%.2f")
                        adjustment("核心宽度", value: $recipe.settings.contrastCore, range: 0...3, format: "%.2f")
                        adjustment("蒙版尺度", value: $recipe.settings.contrastScale, range: 0.002...0.12,
                                   format: "%.3f")
                    }
                }
                Button("恢复默认参数") {
                    recipe.settings = RenderSettings()
                    recipe.balance = WhiteBalance()
                    recipe.curve = ToneCurve()
                    recipe.finish = PrintFinish()
                    recipe.lut = nil
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
        }
    }

    private var colorSheet: some View {
        let wide = verticalSizeClass == .compact
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return NavigationStack {
            layout {
                if preview != nil {
                    photoStage(inSheet: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(minHeight: wide ? 110 : 142)
                        .padding(.horizontal, 14)
                }
                ScrollView {
                    ColorControls(curve: $recipe.curve, balance: $recipe.balance, finish: $recipe.finish,
                                  selection: $recipe.lut, luts: luts) { active in
                        if active { isSliding = true } else { finishSlider() }
                    }
                }
                .frame(width: wide && preview != nil ? 370 : nil, height: wide ? nil : 402)
            }
            .background(DarkroomStyle.background)
            .interactiveDismissDisabled(luts.importing)
            .navigationTitle("调色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { editActions }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showingColor = false }
                        .disabled(luts.importing)
                        .accessibilityIdentifier("color.done")
                }
            }
        }
        .tint(DarkroomStyle.accent)
    }

    private var adjustmentSheet: some View {
        let wide = verticalSizeClass == .compact
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return NavigationStack {
            layout {
                if preview != nil {
                    photoStage(inSheet: true)
                        .frame(height: wide ? nil : 192)
                        .padding(.horizontal, wide ? 8 : 18)
                        .padding(.bottom, 10)
                }
                adjustmentList
            }
            .background(DarkroomStyle.background)
            .navigationTitle("微调")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { editActions }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showingAdjustments = false }
                }
            }
        }
        .tint(DarkroomStyle.accent)
    }

    private func adjustmentGroup<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .foregroundStyle(DarkroomStyle.accent)
            content()
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 20))
    }

    private func restoreDraft() async {
        guard !didCheckDraft else { return }
        didCheckDraft = true
        guard draftsEnabled else {
            // Finish a previous discard even if the app quit during deletion.
            try? await drafts.discard()
            return
        }
        guard photo == nil, !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            guard let snapshot = try await drafts.load() else { return }
            guard catalog.supports(snapshot.recipe) else { throw RenderError.message("当前版本不支持草稿中的材料") }
            let copy = try await ImportedPhoto.restore(from: snapshot.source)
            try await open(copy, with: luts.resolved(snapshot.recipe))
            if let lut = recipe.lut, lut.unavailable {
                error = "草稿已恢复，缺少「\(lut.name)」。在「微调 → 调色与效果 → LUT」中重新导入原文件即可恢复效果。"
            }
            await drafts.attachRestoredCopy(copy.url)
            draftStatus = "已恢复草稿"
        } catch {
            draftStatus = "草稿未恢复"
            draftError = error.localizedDescription
            self.error = "未能恢复上次编辑，已保留原草稿。" + error.localizedDescription
        }
    }

    private func saveDraft(_ request: RenderRecipe) {
        guard draftsEnabled, let photo else { return }
        draftTask?.cancel()
        draftStatus = "保存中…"
        draftTask = Task { @MainActor in
            defer { withExtendedLifetime(photo) {} }
            do {
                try await drafts.save(source: photo.url, recipe: request)
                guard !Task.isCancelled else { return }
                draftError = nil
                draftStatus = "草稿已保存"
            } catch {
                guard !Task.isCancelled else { return }
                draftError = error.localizedDescription
                draftStatus = "草稿保存失败"
            }
        }
    }

    private func discardDraft() {
        draftTask?.cancel()
        draftsEnabled = false
        draftTask = Task { @MainActor in
            do {
                try await drafts.discard()
                draftError = nil
            } catch {
                draftsEnabled = true
                draftStatus = "草稿删除失败"
                draftError = error.localizedDescription
                self.error = "无法删除本机草稿。" + error.localizedDescription
            }
        }
    }

    private func open(_ next: ImportedPhoto, with request: RenderRecipe) async throws {
        let images = try await engine.initialImages(url: next.url, recipe: request)
        photo = next
        recipe = request
        inputSize = images.inputSize
        original = images.original
        preview = images.edited
        displayedRecipe = request
        edits = EditHistory(request)
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        guard !isImporting, !isExporting else { return }
        isImporting = true
        previewTask?.cancel()
        previewTask = nil
        Task { @MainActor in
            defer {
                isImporting = false
                selectedPhoto = nil
                if displayedRecipe != recipe { schedulePreview() }
            }
            do {
                let next = try await ImportedPhoto.load(item)
                try await open(next, with: recipe.portable)
                saveDraft(recipe)
            } catch {
                // Keep the previous photo editable if the new file fails.
                self.error = error.localizedDescription
            }
        }
    }

    // One in-flight render, with the newest value sampled on each pass.
    // Waiting for a quiet period on every slider tick would starve the preview.
    private func schedulePreview(interactive: Bool = false) {
        guard let photo, !isImporting, !isExporting else { return }
        if interactive && previewTask != nil { return }
        previewTask?.cancel()
        // Geometry normally changes only the viewport. A vignette follows
        // the crop center, so it must also be re-rendered when framing changes.
        if recipe == displayedRecipe || (recipe.finish.vignette == 0 && recipe.unframed == displayedRecipe?.unframed) {
            displayedRecipe = recipe
            previewTask = nil
            return
        }
        previewTask = Task { @MainActor in
            defer { if !Task.isCancelled { previewTask = nil } }
            do {
                if !interactive { try await Task.sleep(for: .milliseconds(25)) }
                while !Task.isCancelled && self.photo === photo && recipe != displayedRecipe {
                    let request = recipe
                    let nextTick = ContinuousClock.now + .milliseconds(50)
                    let result = try await engine.render(url: photo.url, recipe: request)
                    try Task.checkCancellation()
                    guard self.photo === photo else { return }
                    // While dragging, completed samples appear in order. On release
                    // or a discrete edit, only the final matching frame may appear.
                    if request == recipe || (isSliding && interactive) {
                        preview = try result.image()
                        displayedRecipe = request
                    }
                    if !isSliding { return }
                    try await Task.sleep(until: nextTick, clock: .continuous)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func exportPhoto() {
        guard let photo, !isWorking, !isSliding, displayedRecipe == recipe else { return }
        let request = recipe, options = exportOptions
        isExporting = true
        Task { @MainActor in
            defer { isExporting = false }
            do {
                try await PhotoExport.authorize()
                if let url = try await PhotoExport.save(photo, recipe: request, options: options, engine: engine) {
                    records.insert(ExportRecord(url: url, date: Date()), at: 0)
                    savedNotice = true
                } else {
                    self.error = "照片已保存到系统相册，但无法保存应用内的历史记录。"
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func loadRecords() -> [ExportRecord] {
        guard let directory = try? PhotoExport.historyDirectory(),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }
        return urls.filter { ["jpg", "png"].contains($0.pathExtension.lowercased()) }
            .map { url in
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate)
                    ?? .distantPast
                return ExportRecord(url: url, date: date)
            }
            .sorted { $0.date > $1.date }
    }

    private var historyView: some View {
        NavigationStack {
            ScrollView {
                if records.isEmpty {
                    ContentUnavailableView("暂无导出记录", systemImage: "photo.stack",
                                           description: Text("保存到相册的照片会显示在这里"))
                        .padding(.top, 70)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                              spacing: 14) {
                        ForEach(records) { record in
                            Button { selectedRecord = record } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    ExportThumbnail(url: record.url)
                                    Text(record.date, format: .dateTime.year().month().day()
                                        .hour().minute())
                                        .font(.caption)
                                        .foregroundStyle(DarkroomStyle.muted)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
            .background(DarkroomStyle.background)
            .navigationTitle("导出记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showingHistory = false }
                }
            }
        }
        .sheet(item: $selectedRecord) { record in
            recordDetail(record)
        }
    }

    private func recordDetail(_ record: ExportRecord) -> some View {
        NavigationStack {
            GeometryReader { area in
                if let image = UIImage(contentsOfFile: record.url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: area.size.width, height: area.size.height)
                }
            }
            .background(DarkroomStyle.background)
            .navigationTitle("已保存到相册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { selectedRecord = nil }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    ShareLink(item: record.url) { Label("分享", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button(role: .destructive) { confirmRemoval = true } label: {
                        Label("删除记录", systemImage: "trash")
                    }
                    .confirmationDialog("删除这条导出记录？", isPresented: $confirmRemoval,
                                        titleVisibility: .visible) {
                        Button("删除本地记录", role: .destructive) {
                            do {
                                try FileManager.default.removeItem(at: record.url)
                                records.removeAll { $0.id == record.id }
                                selectedRecord = nil
                            } catch {
                                removalError = true
                            }
                        }
                    } message: {
                        Text("系统相册中的照片会保留。")
                    }
                }
            }
            .alert("无法删除本地记录", isPresented: $removalError) {
                Button("好") { }
            }
        }
    }
}
