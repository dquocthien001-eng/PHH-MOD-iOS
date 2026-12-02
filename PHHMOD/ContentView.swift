import SwiftUI

struct ContentView: View {
    @ObservedObject var license: LicenseManager
    @State private var tab = "Aimbot"
    @State private var switches: [String: Bool] = [:]
    private let tabs = ["Aimbot", "ESP", "Ẩn màn"]
    private let sections = ["Aimbot": ["Kích hoạt Aim", "Aim đầu", "Aim Silent", "Aim Magnet", "Tâm kéo địch", "Aimkill V2.1"], "ESP": ["Kích hoạt ESP", "ESP Line", "ESP Box", "ESP Name", "ESP Distance", "ESP Health"], "Ẩn màn": ["Kích hoạt ẩn màn", "Ẩn giao diện", "Chế độ riêng tư"]]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PHHTitle(size: 25)
                Spacer()
                Button { license.logout() } label: { Image(systemName: "rectangle.portrait.and.arrow.right").padding(10) }.accessibilityLabel("Đăng xuất").disabled(license.busy)
            }
            HStack(spacing: 8) {
                Circle().fill(Color.green).frame(width: 7, height: 7)
                Text(license.status).font(.caption).foregroundColor(.secondary)
            }
            Divider()
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 10) {
                            Text(item).font(.subheadline.weight(.medium)).foregroundColor(tab == item ? phhBlue : .secondary)
                            Rectangle().fill(tab == item ? phhBlue : .clear).frame(height: 2)
                        }.frame(maxWidth: .infinity).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sections[tab] ?? [], id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { switches[name] ?? UserDefaults.standard.bool(forKey: "phh." + name) }, set: { value in switches[name] = value; UserDefaults.standard.set(value, forKey: "phh." + name) }))
                            .font(.subheadline).tint(phhBlue).frame(minHeight: 56)
                        Divider()
                    }
                }
            }
            Text("PHH MOD 4.0 · SIMULATION ONLY").font(.caption2).foregroundColor(.secondary).frame(maxWidth: .infinity)
        }.padding(20).frame(maxWidth: 650).frame(maxWidth: .infinity)
    }
}
