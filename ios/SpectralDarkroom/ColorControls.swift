import SwiftUI

struct ColorControls: View {
    @Binding var curve: ToneCurve
    @Binding var balance: WhiteBalance
    @Binding var finish: PrintFinish
    @Binding var selection: LUTSelection?
    let luts: LUTLibrary
    let editing: (Bool) -> Void
    @Environment(\.verticalSizeClass) private var vertical
    private var compact: Bool { vertical == .compact }
    @State private var section = 0
    @State private var point = 2
    @State private var dragging = false
    private let names = ["黑场", "阴影", "中间调", "高光", "白场"]

    var body: some View {
        VStack(spacing: compact ? 7 : 14) {
            Picker("调色工具", selection: $section) {
                Text("曲线").tag(0)
                Text("白平衡").tag(1)
                Text("HSL 分色").tag(2)
                Text("效果").tag(3)
                Text("LUT").tag(4)
            }
            .pickerStyle(.segmented)
            .disabled(luts.importing)
            switch section {
            case 0: curveControls
            case 1: whiteBalanceControls
            case 4: LUTControls(selection: $selection, luts: luts, editing: editing)
            default: FinishControls(finish: $finish, mix: section == 2, editing: editing)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, compact ? 4 : 12)
        .onDisappear { if dragging { editing(false) } }
    }

    private var curveControls: some View {
        VStack(spacing: compact ? 5 : 12) {
            HStack {
                ForEach(["线性", "对比", "柔和", "褪色"], id: \.self) { name in
                    let value: ToneCurve = switch name {
                    case "对比": .contrast
                    case "柔和": .soft
                    case "褪色": .fade
                    default: ToneCurve()
                    }
                    Button(name) { curve = value }
                        .buttonStyle(.bordered)
                        .tint(curve == value ? DarkroomStyle.accent : .gray)
                        .accessibilityAddTraits(curve == value ? .isSelected : [])
                }
                Spacer()
                Button { curve = ToneCurve() } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("重置曲线")
            }
            .font(.subheadline)
            .controlSize(.small)
            graph
            HStack {
                ForEach(names.indices, id: \.self) { i in
                    Button(names[i]) { point = i }
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(i == point ? DarkroomStyle.accent : .secondary)
                        .accessibilityAddTraits(i == point ? .isSelected : [])
                }
            }
            .font(.caption)
            HStack {
                Slider(value: value(at: point), in: 0...1, onEditingChanged: editing)
                    .accessibilityLabel(names[point])
                    .accessibilityIdentifier("curve.value")
                Text(curve[keyPath: ToneCurve.controls[point]], format: .percent.precision(.fractionLength(0)))
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 49, alignment: .trailing)
            }
        }
    }

    private func value(at i: Int) -> Binding<Double> {
        Binding(get: { curve[keyPath: ToneCurve.controls[i]] },
                set: { curve[keyPath: ToneCurve.controls[i]] = $0 })
    }

    private var graph: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: 14, dy: 14)
            func position(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: box.minX + x * box.width, y: box.maxY - y * box.height)
            }
            var grid = Path()
            for i in 0...4 {
                let t = Double(i) / 4
                grid.move(to: position(t, 0)); grid.addLine(to: position(t, 1))
                grid.move(to: position(0, t)); grid.addLine(to: position(1, t))
            }
            context.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 0.75)
            var base = Path()
            base.move(to: position(0, 0)); base.addLine(to: position(1, 1))
            context.stroke(base, with: .color(.white.opacity(0.38)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            let samples = curve.samples(count: 161)
            var line = Path()
            line.move(to: position(0, samples[0]))
            for i in 1..<samples.count { line.addLine(to: position(Double(i) / 160, samples[i])) }
            var area = line
            area.addLine(to: position(1, 0)); area.addLine(to: position(0, 0)); area.closeSubpath()
            let gold = DarkroomStyle.accent
            context.fill(area, with: .linearGradient(Gradient(colors: [gold.opacity(0.22), gold.opacity(0.01)]),
                                                     startPoint: position(0, 1), endPoint: position(0, 0)))
            context.stroke(line, with: .color(gold), lineWidth: 2)
            for i in 0...4 {
                let center = position(Double(i) / 4, samples[i * 40])
                let radius: CGFloat = i == point ? 7 : 5
                let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                  width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(i == point ? gold : DarkroomStyle.panel))
                context.stroke(dot, with: .color(i == point ? .white : gold), lineWidth: 1.5)
            }
        }
        .frame(height: compact ? 108 : 162)
        .background(DarkroomStyle.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            GeometryReader { area in
                Color.clear.contentShape(Rectangle()).gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        let index = min(4, max(0, Int(((drag.startLocation.x - 14) * 4 / max(1, area.size.width - 28)).rounded())))
                        if !dragging { editing(true); dragging = true; point = index }
                        let y = 1 - (drag.location.y - 14) / max(1, area.size.height - 28)
                        curve[keyPath: ToneCurve.controls[index]] = min(1, max(0, y))
                    }.onEnded { _ in dragging = false; editing(false) }
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("色调曲线")
        .accessibilityIdentifier("curve.graph")
    }

    private var whiteBalanceControls: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 18) {
            HStack {
                ForEach([("灯光", 3200), ("日光", 5500), ("中性", 6500), ("阴天", 7500)], id: \.0) { item in
                    let target = WhiteBalance(kelvin: Double(item.1))
                    Button(item.0) { balance = target }
                        .tint(balance == target ? DarkroomStyle.accent : .gray)
                        .accessibilityAddTraits(balance == target ? .isSelected : [])
                        .buttonStyle(.bordered)
                }
                Spacer()
                Button { balance = WhiteBalance() } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("重置白平衡")
            }
            .controlSize(.small)
            .font(.subheadline)
            balanceSlider("色温", $balance.kelvin, range: 2500...10000, step: 50,
                          text: "\(Int(balance.kelvin)) K", colors: [.blue, .orange])
            balanceSlider("色调", $balance.tint, range: -100...100, step: 1,
                          text: String(format: "%+.0f", balance.tint), colors: [.green, .pink])
            Text("向右调高色温可让画面偏暖。色调用于校正绿色或品红色偏。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func balanceSlider(_ name: String, _ value: Binding<Double>, range: ClosedRange<Double>,
                               step: Double, text: String, colors: [Color]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(name)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(DarkroomStyle.accent)
            }
            .font(.subheadline)
            HStack {
                Circle().fill(colors[0]).frame(width: 11, height: 11)
                Slider(value: value, in: range, step: step, onEditingChanged: editing)
                    .accessibilityLabel(name)
                    .accessibilityValue(text)
                Circle().fill(colors[1]).frame(width: 11, height: 11)
            }
        }
    }
}
