import SwiftUI

struct FinishControls: View {
    @Binding var finish: PrintFinish
    let mix: Bool
    let editing: (Bool) -> Void
    @State private var band: HueBand = .orange
    @Environment(\.verticalSizeClass) private var vertical
    private var compact: Bool { vertical == .compact }

    var body: some View {
        VStack(spacing: compact ? 7 : 16) {
            if mix { mixer } else { effects }
        }
    }

    private var mixer: some View {
        let current = Binding<ColorMix>(get: { finish[band] }, set: { finish[band] = $0 })
        return VStack(spacing: compact ? 5 : 12) {
            HStack(spacing: 2) {
                ForEach(HueBand.allCases, id: \.self) { item in
                    let color = Color(hue: Double(item.degrees) / 360, saturation: 0.86, brightness: 1)
                    Button {
                        band = item
                    } label: {
                        Circle().fill(color)
                            .frame(width: 24, height: 24)
                            .overlay {
                                if finish[item] != ColorMix() {
                                    Circle().fill(.black.opacity(0.68)).frame(width: 6, height: 6)
                                }
                            }
                            .padding(3)
                            .overlay(Circle().stroke(.white.opacity(band == item ? 1 : 0), lineWidth: 1.5))
                            .frame(maxWidth: .infinity, minHeight: compact ? 32 : 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.name + "色")
                    .accessibilityIdentifier("mix.band.\(item.rawValue)")
                    .accessibilityAddTraits(band == item ? .isSelected : [])
                }
            }
            HStack {
                Text(band.name + "色").font(.subheadline.weight(.semibold))
                Spacer()
                Button("重置此色") { finish[band] = ColorMix() }
                    .disabled(finish[band] == ColorMix())
                Button("全部重置") { finish.resetMix() }
                    .disabled(!finish.hasMix)
            }
            .font(.caption)
            control("色相", current.hue, -45...45, units: "°", id: "mix.hue")
            control("饱和度", current.saturation, -1...1, id: "mix.saturation")
            control("明度", current.lightness, -1...1, id: "mix.lightness")
            if !compact {
                Text("点击色块单独调整颜色，圆点表示该颜色已有调整。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var effects: some View {
        VStack(spacing: compact ? 4 : 12) {
            HStack {
                Label("暗角", systemImage: "circle.lefthalf.filled")
                Spacer()
                Button("重置") {
                    var next = finish
                    next.vignette = 0
                    next.midpoint = 0.5
                    finish = next
                }
                .accessibilityLabel("重置暗角")
            }
            .font(.subheadline.weight(.medium))
            control("边缘亮度", $finish.vignette, -2...2, units: " EV", id: "effects.vignette")
            control("中点", $finish.midpoint, 0...1, id: "effects.midpoint")
                .disabled(finish.vignette == 0)
            Divider()
            HStack {
                Label("锐化", systemImage: "triangle")
                Spacer()
                Button("重置") {
                    var next = finish
                    next.sharpness = 0
                    next.radius = 1
                    finish = next
                }
                .accessibilityLabel("重置锐化")
            }
            .font(.subheadline.weight(.medium))
            control("强度", $finish.sharpness, 0...2, id: "effects.sharpness")
            control("半径", $finish.radius, 0.5...3, units: " px", id: "effects.radius")
                .disabled(finish.sharpness == 0)
        }
    }

    private func control(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                         units: String = "%", id: String) -> some View {
        let format: String = switch units {
        case "%", "°": range.lowerBound < 0 ? "%+.0f" : "%.0f"
        case " EV": "%+.2f"
        default: "%.1f"
        }
        let amount = String(format: format, value.wrappedValue * (units == "%" ? 100 : 1)) + units
        let layout = compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            HStack {
                Text(label).foregroundStyle(.primary)
                Spacer()
                Text(amount).monospacedDigit().foregroundStyle(DarkroomStyle.accent)
            }
            .frame(width: compact ? 118 : nil)
            .font(.subheadline)
            Slider(value: value, in: range, step: units == "°" ? 1 : (units == " px" ? 0.1 : 0.01),
                   onEditingChanged: editing)
                .accessibilityIdentifier(id)
                .accessibilityLabel(label)
                .accessibilityValue(amount)
        }
    }
}

struct HistogramOverlay: View {
    let image: CGImage
    let framing: Framing
    @Binding var visible: Bool
    @AppStorage("histogramRGB") private var rgb = true
    @State private var histogram: Histogram?
    private struct Request: Equatable {
        let id: ObjectIdentifier
        let framing: Framing
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            if visible {
                Button { rgb.toggle() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rgb ? "RGB" : "亮度")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                        chart.frame(width: 116, height: 40)
                    }
                    .padding(7)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(rgb ? "RGB 直方图" : "亮度直方图")
                .accessibilityHint("点按切换显示方式")
                .accessibilityIdentifier("histogram.chart")
                .task(id: Request(id: ObjectIdentifier(image), framing: framing)) {
                    let next = await Histogram.measure(image, framing: framing)
                    if !Task.isCancelled { histogram = next }
                }
            }
            Button { visible.toggle() } label: {
                Image(systemName: visible ? "chevron.compact.right" : "chart.bar.xaxis")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: visible ? 24 : 38, height: visible ? 64 : 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(visible ? "收起直方图" : "显示直方图")
            .accessibilityIdentifier("histogram.toggle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.14)))
        .padding(10)
    }

    private var chart: some View {
        Canvas { context, size in
            guard let histogram else { return }
            let channels: [([Int], Color)] = rgb
                ? [(histogram.red, .red), (histogram.green, .green), (histogram.blue, .blue)]
                : [(histogram.luma, .white)]
            var grid = Path()
            for i in 0...4 {
                let x = size.width * Double(i) / 4
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(grid, with: .color(.white.opacity(0.25)), lineWidth: 0.5)
            context.blendMode = .plusLighter
            let peak = Double(max(1, channels.compactMap { $0.0.max() }.max() ?? 1))
            for (bins, color) in channels {
                var plot = Path()
                plot.move(to: CGPoint(x: 0, y: size.height))
                for i in 0...255 {
                    plot.addLine(to: CGPoint(x: Double(i) * size.width / 255,
                                             y: size.height * (1 - sqrt(Double(bins[i]) / peak))))
                }
                plot.addLine(to: CGPoint(x: size.width, y: size.height))
                context.fill(plot, with: .color(color.opacity(0.55)))
                context.stroke(plot, with: .color(color.opacity(0.9)), lineWidth: 0.7)
            }
        }
    }
}
