import SwiftUI
import WebKit

/// Parked-only entertainment hub (Browser / Theater / Mini Arcade).
/// Automatically pauses and returns to cockpit as soon as speed > 3 km/h.
struct ParkedEntertainmentView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var selectedTab = 0
    @State private var urlString = "https://m.youtube.com"
    @State private var activeURL = URL(string: "https://m.youtube.com")!

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("模式", selection: $selectedTab) {
                    Text("影音 / 劇院").tag(0)
                    Text("網頁瀏覽").tag(1)
                    Text("反應小遊戲").tag(2)
                }
                .pickerStyle(.segmented)
                Spacer()
                Button("返回座艙") {
                    coordinator.setDisplayMode(.standard3D)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(Color(red: 0.06, green: 0.09, blue: 0.14))

            if selectedTab == 0 || selectedTab == 1 {
                HStack {
                    TextField("輸入網址", text: $urlString)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    Button("前往") {
                        let normalized = urlString.hasPrefix("http") ? urlString : "https://\(urlString)"
                        if let u = URL(string: normalized) {
                            activeURL = u
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                SimpleWebView(url: activeURL)
            } else {
                ReactionArcadeView()
            }
        }
        .background(Color.black.ignoresSafeArea())
    }
}

private struct SimpleWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        return WKWebView(frame: .zero, configuration: cfg)
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}

private struct ReactionArcadeView: View {
    @State private var targetPos = CGPoint(x: 160, y: 160)
    @State private var score = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.04, green: 0.07, blue: 0.12)
                VStack {
                    Text("停車反應訓練 • 分數：\(score)")
                        .font(.title2.bold())
                        .foregroundStyle(.cyan)
                        .padding()
                    Spacer()
                }
                Circle()
                    .fill(Color.orange)
                    .frame(width: 58, height: 58)
                    .position(targetPos)
                    .onTapGesture {
                        score += 1
                        targetPos = CGPoint(
                            x: CGFloat.random(in: 50...max(60, geo.size.width - 50)),
                            y: CGFloat.random(in: 90...max(110, geo.size.height - 60))
                        )
                    }
            }
        }
    }
}
