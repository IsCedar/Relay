import SwiftUI

struct ScrollPreferences: DynamicProperty {
    @AppStorage("scroll.reversed") var reverseHorizontal = true
    @AppStorage("scroll.contentFollowsFingers") var contentFollowsFingers = true
    @AppStorage("scroll.sensitivity") var sensitivity = 0.5
}

struct ScrollSettings: View {
    private var preferences = ScrollPreferences()

    var body: some View {
        Form {
            Section {
                Toggle("反转左右翻页方向", isOn: preferences.$reverseHorizontal)
                Picker("双指上划时", selection: preferences.$contentFollowsFingers) {
                    Text("内容上移，浏览下方").tag(true)
                    Text("内容下移，回看上方").tag(false)
                }
                HStack {
                    Text("纵向灵敏度")
                    Slider(value: preferences.$sensitivity, in: 0.1...1, step: 0.05)
                        .accessibilityLabel("纵向灵敏度")
                    Text(preferences.sensitivity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }
            } header: {
                Text("双指滚动")
            } footer: {
                Text("左右滑动每次翻一页。灵敏度仅影响上下滚动。")
            }
        }
        .formStyle(.grouped)
        .frame(width: 400, height: 240)
    }
}
