import SwiftUI
import UniformTypeIdentifiers

struct LUTControls: View {
    @Binding var selection: LUTSelection?
    let luts: LUTLibrary
    let editing: (Bool) -> Void
    @State private var picking = false
    @State private var removing: LUTItem?
    @State private var error: String?
    @Environment(\.verticalSizeClass) private var vertical

    var body: some View {
        VStack(alignment: .leading, spacing: vertical == .compact ? 9 : 14) {
            HStack {
                Label("我的 LUT", systemImage: "cube.transparent").font(.subheadline.weight(.semibold))
                Spacer()
                if luts.importing { ProgressView().controlSize(.small) }
                Button("导入 .cube", systemImage: "square.and.arrow.down") { picking = true }
                    .font(.subheadline).accessibilityIdentifier("lut.import")
            }
            if let selected = selection {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(selected.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("移除") { selection = nil }.font(.caption)
                            .accessibilityIdentifier("lut.clear")
                        Toggle("启用 LUT", isOn: Binding(get: { selection?.enabled ?? false },
                                                       set: { selection?.enabled = $0 }))
                            .labelsHidden().fixedSize().disabled(selected.unavailable)
                            .accessibilityIdentifier("lut.enabled")
                    }
                    if selected.unavailable {
                        Label("缺少原文件。重新导入相同的 LUT 可恢复强度，其他调色仍然生效。", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        HStack {
                            Text(selected.enabled ? "强度" : "已暂停")
                            Slider(value: Binding(get: { selection?.intensity ?? 0 }, set: { selection?.intensity = $0 }),
                                   in: 0...1, step: 0.01, onEditingChanged: editing)
                                .disabled(!selected.enabled)
                                .accessibilityLabel("LUT 强度").accessibilityIdentifier("lut.intensity")
                            Text(selected.intensity, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit().frame(width: 46, alignment: .trailing)
                                .foregroundStyle(DarkroomStyle.accent)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(14)
                .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            }
            if luts.items.isEmpty && selection == nil {
                VStack(spacing: 10) {
                    Image(systemName: "cube").font(.largeTitle).foregroundStyle(DarkroomStyle.accent)
                    Text("从「文件」添加调色表").font(.headline)
                    Text("导入后可调节强度，或暂时关闭效果来对比。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
                .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 16))
            }
            ForEach(luts.items) { item in
                HStack(spacing: 10) {
                    Button {
                        if selection?.id != item.id { selection = item.selection }
                        else { selection?.enabled = true }
                    } label: {
                        HStack {
                            Image(systemName: selection?.id == item.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selection?.id == item.id ? DarkroomStyle.accent : .secondary)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(item.size)³").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("使用 \(item.name)")
                    Button(role: .destructive) { removing = item } label: {
                        Image(systemName: "trash").frame(width: 36, height: 40)
                    }
                    .accessibilityLabel("删除 \(item.name)").accessibilityIdentifier("lut.delete.\(item.id)")
                }
                .font(.subheadline)
            }
            Text("支持 2–65 阶三维 .cube，最大 16 MB。按 Display P3 处理，在曲线之后应用。配方只记录关联信息，分享时请另附原 LUT。")
                .font(.caption).foregroundStyle(.secondary).lineSpacing(3)
        }
        .disabled(luts.importing)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            Task { @MainActor in
                do {
                    let url = try result.get()
                    let item = try await luts.install(url)
                    if selection?.id == item.id {
                        selection?.unavailable = false
                    } else {
                        selection = item.selection
                    }
                } catch { self.error = error.localizedDescription }
            }
        }
        .confirmationDialog("从本机删除「\(removing?.name ?? "")」？",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { item in
            Button("删除 LUT", role: .destructive) {
                do {
                    try luts.remove(item)
                    if selection?.id == item.id { selection = nil }
                } catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已存配方会保留关联和强度，重新导入同一个文件即可恢复。不会删除「文件」中的原件。")
        }
        .alert("LUT 提示", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") {}
        } message: { Text(error ?? "") }
    }
}
