import SwiftUI

struct ScrollPreferences: DynamicProperty {
    @AppStorage("scroll.reversed") var reverseHorizontal = true
    @AppStorage("scroll.contentFollowsFingers") var contentFollowsFingers = true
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
            } header: {
                Text("双指滚动")
            } footer: {
                Text("双指滑动相当于在手机上用一根手指滑动。松手后的惯性和翻页由手机应用控制。")
            }
        }
        .formStyle(.grouped)
        .frame(width: 400, height: 240)
    }
}
