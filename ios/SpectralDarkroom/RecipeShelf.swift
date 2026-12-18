import SwiftUI
import UniformTypeIdentifiers

private struct SharedRecipe: Transferable {
    let file: RecipeFile
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { item in
            try item.file.encoded()
        }
        .suggestedFileName { item in
            let safe = item.file.name.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
                .joined(separator: "-")
            return "光谱暗房 - " + safe + ".json"
        }
    }
}

struct RecipeShelf: View {
    let library: RecipeLibrary
    let luts: LUTLibrary
    let current: RenderRecipe
    let catalog: StockCatalog
    let apply: (RenderRecipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var importing = false
    @State private var reading = false
    @State private var incoming: RecipeFile?
    @State private var missing: SavedRecipe?
    @State private var renaming: SavedRecipe?
    @State private var deleting: SavedRecipe?
    @State private var error: String?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let source = incoming?.recipe ?? renaming?.recipe ?? current
                    Label(catalog.description(of: source), systemImage: "camera.aperture")
                        .font(.subheadline)
                    if let lut = luts.resolved(source).lut {
                        Label(lut.summary, systemImage: "cube")
                            .font(.caption).foregroundStyle(lut.unavailable ? Color.orange : .secondary)
                    }
                    HStack {
                        TextField("配方名称", text: $name)
                            .focused($editing)
                            .submitLabel(.done)
                            .onSubmit(commit)
                            .accessibilityIdentifier("recipe.name")
                        if renaming != nil || incoming != nil {
                            Button("取消") { reset() }.buttonStyle(.borderless)
                        }
                        Button(incoming != nil ? "导入" : renaming == nil ? "保存" : "确认", action: commit)
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(.black)
                            .disabled(library.nameError(name, excluding: renaming?.id) != nil || library.unreadable)
                            .accessibilityIdentifier("recipe.save")
                    }
                } header: {
                    Text(incoming != nil ? "确认导入配方" : renaming == nil ? "保存当前配方" : "重命名「\(renaming?.name ?? "")」")
                } footer: {
                    if library.unreadable {
                        Text("无法读取配方库，已保留原有数据。").foregroundStyle(.red)
                    } else if let warning = library.nameError(name, excluding: renaming?.id), !name.isEmpty {
                        Text(warning).foregroundStyle(.orange)
                    } else if let incoming, luts.missing(incoming.recipe.lut) {
                        Text("本机缺少该 LUT。导入后可先使用其他参数，再到「调色与效果 → LUT」导入原 .cube 文件。")
                            .foregroundStyle(.orange)
                    } else {
                        Text(incoming == nil ? "只保存调色参数和 LUT 引用，不含照片、构图、局部蒙版和 LUT 文件。" : "导入会新增一份本机配方，点按列表中的配方即可套用。")
                    }
                }
                if incoming == nil {
                    Section {
                        Button { editing = false; importing = true } label: {
                            HStack {
                                Label("从文件导入配方", systemImage: "square.and.arrow.down")
                                Spacer()
                                if reading { ProgressView() }
                            }
                        }
                        .disabled(reading || library.unreadable)
                        .accessibilityIdentifier("recipe.import")
                    } footer: {
                        Text("点配方右侧的更多按钮，选择「分享配方」导出 JSON。")
                    }
                }
                Section("我的配方 · \(library.recipes.count)") {
                    if library.recipes.isEmpty {
                        Text("保存后，点按配方即可套用到其他照片。").foregroundStyle(.secondary)
                    }
                    ForEach(library.recipes) { saved in
                        row(saved)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("配方库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("recipe.close")
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                Task { @MainActor in
                    reading = true
                    defer { reading = false }
                    do {
                        let url = try result.get()
                        let doc = try await Task.detached(priority: .userInitiated) { [catalog] in
                            try RecipeFile.read(url, catalog: catalog)
                        }.value
                        reset()
                        name = library.availableName(doc.name)
                        incoming = doc
                    } catch { self.error = error.localizedDescription }
                }
            }
            .alert("本机缺少 LUT", isPresented: Binding(get: { missing != nil }, set: { if !$0 { missing = nil } }),
                   presenting: missing) { saved in
                Button("先套用其他参数") { apply(saved.recipe); dismiss() }
                Button("取消", role: .cancel) {}
            } message: { saved in
                Text("配方引用「\(saved.recipe.lut?.name ?? "")」。在「微调 → 调色与效果 → LUT」重新导入相同的 .cube 文件即可恢复。")
            }
            .confirmationDialog("删除「\(deleting?.name ?? "")」？",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting) { item in
                Button("删除配方", role: .destructive) {
                    do {
                        try library.remove(item)
                        if renaming?.id == item.id { reset() }
                    } catch { self.error = error.localizedDescription }
                }
                Button("取消", role: .cancel) {}
            }
            .alert("配方提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { }
            } message: { Text(error ?? "") }
        }
        .tint(DarkroomStyle.accent)
    }

    private func row(_ saved: SavedRecipe) -> some View {
        let valid = catalog.supports(saved.recipe)
        return HStack {
            Button {
                if luts.missing(saved.recipe.lut) { missing = saved }
                else { apply(saved.recipe); dismiss() }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(saved.name).font(.headline).foregroundStyle(.primary)
                        if current == luts.resolved(saved.recipe) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(DarkroomStyle.accent)
                        }
                    }
                    Text(valid ? catalog.description(of: saved.recipe) : "当前版本不支持这组材料")
                        .font(.caption).foregroundStyle(.secondary)
                    if let lut = luts.resolved(saved.recipe).lut {
                        Label(lut.summary, systemImage: "cube").font(.caption)
                            .foregroundStyle(lut.unavailable ? Color.orange : DarkroomStyle.accent)
                    }
                    Text(String(format: "曝光 %+.1f EV   ·   颗粒 %@   ·   光晕 %@",
                                saved.recipe.settings.exposure,
                                saved.recipe.settings.grainActive ? "开" : "关",
                                saved.recipe.settings.halationActive ? "开" : "关"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!valid)
            .accessibilityLabel("套用\(saved.name)")
            Menu {
                let file = RecipeFile(name: saved.name, recipe: saved.recipe)
                ShareLink(item: SharedRecipe(file: file), preview: SharePreview(saved.name)) {
                    Label("分享配方", systemImage: "square.and.arrow.up")
                }
                Button("重命名", systemImage: "pencil") {
                    incoming = nil
                    renaming = saved
                    name = saved.name
                    editing = true
                }
                Button("删除", systemImage: "trash", role: .destructive) { deleting = saved }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 38, height: 44)
            }
            .accessibilityLabel("管理\(saved.name)")
        }
    }

    private func reset() {
        name = ""
        renaming = nil
        incoming = nil
        editing = false
    }

    private func commit() {
        do {
            if let renaming { try library.rename(renaming, to: name) }
            else { try library.save(incoming?.recipe ?? current, name: name) }
            reset()
        } catch { self.error = error.localizedDescription }
    }
}
