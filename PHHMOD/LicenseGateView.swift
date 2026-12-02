import SwiftUI

let phhBackground = Color(red: 8/255, green: 10/255, blue: 14/255)
let phhBlue = Color(red: 84/255, green: 143/255, blue: 1)
struct PHHTitle: View {
    var size: CGFloat = 30
    var body: some View {
        (Text("PHH MOD ").foregroundColor(.white) + Text("4.0").foregroundColor(phhBlue))
            .font(.system(size: size, weight: .bold))
    }
}
struct LicenseGateView: View {
    @StateObject private var license = LicenseManager()
    @State private var key = ""
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            if license.isAuthorized {
                ContentView(license: license)
            } else {
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 18) {
                            Spacer(minLength: 24)
                            PHHTitle()
                            Capsule().fill(phhBlue).frame(width: 36, height: 2)
                            SecureField("Nhập License Key", text: $key)
                                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                                .padding(16).background(Color.white.opacity(0.07)).cornerRadius(12)
                                .padding(.top, 24)
                            Button {
                                Task { await license.activate(key: key); if license.isAuthorized { key = "" } }
                            } label: {
                                HStack { if license.busy { ProgressView().tint(.white) }; Text(license.busy ? "Đang xác thực…" : "Kích hoạt") }
                                    .font(.headline).frame(maxWidth: .infinity).padding(16)
                                    .background(Color(red: 0.20, green: 0.42, blue: 0.88)).cornerRadius(12)
                            }.disabled(license.busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Text(license.message).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                            Spacer(minLength: 24)
                            Text("© 2026 PHH MOD").font(.caption2).foregroundColor(.secondary)
                        }.frame(maxWidth: 400).padding(24).frame(maxWidth: .infinity)
                            .frame(minHeight: geo.size.height)
                    }
                }
            }
        }.background(phhBackground.ignoresSafeArea()).preferredColorScheme(.dark)
        .task { await license.restore() }
        .onChange(of: scenePhase) { phase in if phase == .active { Task { await license.restore() } } }
        .task { while !Task.isCancelled { do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }; if license.isAuthorized { await license.restore() } } }
    }
}
