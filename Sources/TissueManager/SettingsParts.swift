import SwiftUI

// The settings window's building blocks: outlined cards of rows, each a title, an optional line of explanation, and
// one control in the system's accent colour.

extension EnvironmentValues {
    /// What is typed in the search field. Rows that don't match step back.
    @Entry var settingsSearch = ""
}

struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { Hairline() }
                    }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.white.opacity(0.13)) }
        }
    }
}

struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// A title and explanation on the left, a control on the right.
struct Row<Control: View>: View {
    let title: String
    var text: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14)).fixedSize()
                if let text { Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control
        }
        .rowStyle(matching: [title, text])
    }
}

struct SwitchRow: View {
    let title: String
    var text: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, text: text) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch) }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    /// Off for changes that can't be taken back by sliding on: then only where the slider is let go counts.
    let live: Bool
    @State private var draft: Double?
    @State private var sliding = false

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, live: Bool = true, format: @escaping (Double) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.live = live
        self.format = format
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(format(draft ?? value)).font(.system(size: 14)).monospacedDigit().foregroundStyle(.secondary)
            }
            slider.labelsHidden()
        }
        .rowStyle(matching: [title])
    }

    /// The system draws a tick for every step, which past a couple of dozen is just a smudge.
    @ViewBuilder private var slider: some View {
        if (range.upperBound - range.lowerBound) / step <= 24 {
            Slider(value: shown, in: range, step: step) { Text(title) } onEditingChanged: { on in
                sliding = on
                if !on, let draft { value = draft; self.draft = nil }
            }
        } else {
            Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range) { Text(title) }
        }
    }

    private var shown: Binding<Double> {
        Binding(get: { draft ?? value }, set: { if live || !sliding { value = $0 } else { draft = $0 } })
    }

    static func points(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) + " pt" }
    static func percent(_ v: Double) -> String { v.formatted(.percent.precision(.fractionLength(0))) }
    static func times(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) + "×" }
}

/// A glass capsule with the chosen option filled in.
struct Switcher<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(String, Value)]
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.1) { name, value in
                let on = value == selection
                Button { withAnimation(.smooth(duration: 0.22)) { selection = value } } label: {
                    Text(name)
                        .font(.system(size: 13, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? .white : .secondary)
                        .padding(.horizontal, options.count > 4 ? 9 : 14)
                        .frame(height: 30)
                        .background { if on { Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "chosen", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }
}

struct ColorRow: View {
    let title: String
    var text: String?
    @Binding var rgb: Settings.RGB

    var body: some View {
        Row(title: title, text: text) {
            ColorPicker(title, selection: Binding(
                get: { rgb.cgColor },
                set: { color in
                    guard let c = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return }
                    rgb = .init(red: c[0], green: c[1], blue: c[2])
                }), supportsOpacity: false)
                .labelsHidden()
        }
    }
}

private struct RowStyle: ViewModifier {
    let words: [String?]
    @Environment(\.settingsSearch) private var search

    func body(content: Content) -> some View {
        let found = search.isEmpty || words.contains { $0?.localizedCaseInsensitiveContains(search) == true }
        content.padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).opacity(found ? 1 : 0.35)
    }
}

extension View {
    func rowStyle(matching words: [String?] = []) -> some View { modifier(RowStyle(words: words)) }
}
