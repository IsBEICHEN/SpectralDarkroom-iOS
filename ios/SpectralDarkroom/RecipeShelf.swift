import SwiftUI

struct RecipeShelf: View {
    let library: RecipeLibrary
    let current: RenderRecipe
    let catalog: StockCatalog
    let apply: (RenderRecipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var renaming: SavedRecipe?
    @State private var deleting: SavedRecipe?
    @State private var error: String?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(catalog.description(of: renaming?.recipe ?? current), systemImage: "camera.aperture")
                        .font(.subheadline)
                    HStack {
                        TextField("配方名称", text: $name)
                            .focused($editing)
                            .submitLabel(.done)
                            .onSubmit(commit)
                            .accessibilityIdentifier("recipe.name")
                        if renaming != nil {
                            Button("取消") { reset() }.buttonStyle(.borderless)
                        }
                        Button(renaming == nil ? "保存" : "确认", action: commit)
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(.black)
                            .disabled(library.nameError(name, excluding: renaming?.id) != nil || library.unreadable)
                            .accessibilityIdentifier("recipe.save")
                    }
                } header: {
                    Text(renaming == nil ? "保存当前配方" : "重命名「\(renaming?.name ?? "")」")
                } footer: {
                    if library.unreadable {
                        Text("无法读取配方库，已保留原有数据。").foregroundStyle(.red)
                    } else if let warning = library.nameError(name, excluding: renaming?.id), !name.isEmpty {
                        Text(warning).foregroundStyle(.orange)
                    } else {
                        Text("保存在本机，包含胶片、相纸、微调和调色。裁剪与旋转只用于当前照片。")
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
            .alert("无法修改配方", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { }
            } message: { Text(error ?? "") }
        }
        .tint(DarkroomStyle.accent)
    }

    private func row(_ saved: SavedRecipe) -> some View {
        let valid = catalog.supports(saved.recipe)
        return HStack {
            Button {
                apply(saved.recipe)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(saved.name).font(.headline).foregroundStyle(.primary)
                        if current == saved.recipe {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(DarkroomStyle.accent)
                        }
                    }
                    Text(valid ? catalog.description(of: saved.recipe) : "当前版本不支持这组材料")
                        .font(.caption).foregroundStyle(.secondary)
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
                Button("重命名", systemImage: "pencil") {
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
        editing = false
    }

    private func commit() {
        do {
            if let renaming { try library.rename(renaming, to: name) }
            else { try library.save(current, name: name) }
            reset()
        } catch { self.error = error.localizedDescription }
    }
}
