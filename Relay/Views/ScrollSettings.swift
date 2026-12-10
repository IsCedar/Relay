import SwiftUI

struct ScrollPreferences: DynamicProperty {
    @AppStorage("scroll.reversed") var reversed = true
    @AppStorage("scroll.sensitivity") var sensitivity = 0.5

    var multiplier: CGFloat {
        (reversed ? -1 : 1) * sensitivity / 48
    }
}

struct ScrollSettings: View {
    private var preferences = ScrollPreferences()

    var body: some View {
        Form {
            Section {
                Toggle("反转滚动方向", isOn: preferences.$reversed)
                HStack {
                    Text("灵敏度")
                    Slider(value: preferences.$sensitivity, in: 0.1...1, step: 0.05)
                        .accessibilityLabel("灵敏度")
                    Text(preferences.sensitivity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }
            } header: {
                Text("双指滚动")
            } footer: {
                Text("相对于 macOS 的滚动方向，同时调整横向和纵向滚动。")
            }
        }
        .formStyle(.grouped)
        .frame(width: 400, height: 190)
    }
}
