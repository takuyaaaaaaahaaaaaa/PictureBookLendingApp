#if os(iOS)
    import PictureBookLendingDomain
    import PictureBookLendingModel
    import PictureBookLendingUI
    import SwiftUI

    struct RecapSharingView: View {
        let child: User
        let close: () -> Void
        @Environment(LoanModel.self) private var loans
        @Environment(BookModel.self) private var books
        @Environment(\.scenePhase) private var phase
        @AppStorage(AnnualRecap.preferenceKey) private var enabled = false
        @State private var radio = Radio()
        @State private var iPhone = true
        @State private var includeName = false
        @State private var preparing = false
        @State private var issue: String?
        @State private var closed = false

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 20) {
                        if radio.running {
                            if let code = radio.code,
                                let url = URL(
                                    string: iPhone
                                        ? code.replacingOccurrences(
                                            of: Ticket.landingPage, with: Ticket.clipPage) : code)
                            {
                                Picker("受け取る端末", selection: $iPhone) {
                                    Text("iPhone").tag(true)
                                    Text("Android").tag(false)
                                }.pickerStyle(.segmented).frame(maxWidth: 340)
                                FeedbackQRCodeView(
                                    url: url,
                                    instruction: iPhone
                                        ? "カメラで読み取り「開く」を押してください。受信が始まらない場合は、アプリ内でもう一度読み取ってください。"
                                        : "カメラで読み取り、Chromeで開いてください。"
                                )
                                .id(url)
                                .frame(width: 338, height: 396)
                                .background(.white, in: .rect(cornerRadius: 16))
                                .environment(\.colorScheme, .light)
                            } else {
                                ProgressView(value: radio.progress)
                            }
                            Text(radio.status).multilineTextAlignment(.center)
                        } else if preparing {
                            ProgressView("絵本を集めています…")
                        } else {
                            Image(systemName: "gift.fill").font(.largeTitle).foregroundStyle(.tint)
                            Text("\(child.name)さんの絵本まとめ").font(.title2.bold())
                            Text("今年借りた絵本をスマートフォンで振り返れます。")
                            Toggle("まとめに名前を入れる", isOn: $includeName)
                            Text("QRコードは2分間有効です。近くで読み取った方はどなたでも受け取れます。受け取りが終わったら「完了」を押してください。")
                                .font(.callout).foregroundStyle(.secondary)
                            if let issue { Text(issue).foregroundStyle(.red) }
                            Button("絵本まとめを受け取る", systemImage: "qrcode") {
                                preparing = true
                            }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .kioskIdleTimeout(ticket: includeName ? 1 : 0, onTimeout: finish)
                        }
                        Button("完了", action: finish).buttonStyle(.bordered).controlSize(.large)
                    }
                    .frame(maxWidth: 420)
                    .padding(24)
                    .frame(maxWidth: .infinity)
                }
                .navigationTitle("今年の絵本まとめ")
                .navigationBarTitleDisplayMode(.inline)
            }
            .task(id: preparing) {
                if preparing { await issueCode() }
            }
            .onChange(of: radio.running) { wasRunning, running in
                if wasRunning && !running && !closed {
                    includeName = false
                    issue = radio.status
                }
            }
            .onChange(of: phase) { if phase == .background { finish() } }
            .onChange(of: enabled) { if !enabled { finish() } }
            .onDisappear { radio.finish("配布を終了しました。") }
        }

        private func finish() {
            guard !closed else { return }
            closed = true
            radio.finish("配布を終了しました。")
            close()
        }

        private func issueCode() async {
            defer { preparing = false }
            guard AnnualRecap.isAvailable(enabled: enabled), child.userType == .child else {
                return finish()
            }
            let recap = AnnualRecap(childID: child.id, loans: loans.getAllLoans())
            guard !recap.entries.isEmpty else {
                issue = "今年の貸出記録はありません。"
                return
            }
            guard recap.entries.count <= 100 else {
                issue = "100種類までの絵本を送信できます。"
                return
            }
            let catalog = Dictionary(
                books.books.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            do {
                let items = try await RecapBooks.prepare(
                    recap, catalog: catalog,
                    name: includeName ? child.name : nil)
                guard !Task.isCancelled, !closed, AnnualRecap.isAvailable(enabled: enabled) else {
                    return
                }
                radio.send(items)
                if !radio.running { issue = radio.status }
            } catch {
                issue = "絵本を準備できませんでした。もう一度お試しください。"
            }
        }
    }
#endif
