#if os(iOS)
    import PictureBookLendingDomain
    import PictureBookLendingModel
    import PictureBookLendingUI
    import SwiftUI

    struct RecapCompletion {
        let child: User
        let message: String
        let milestone: String?

        // 受け取り履歴は判定に使わず、その都度、今の貸出記録を確認する。
        static func offer(
            child: User?, loans: @autoclosure () -> [Loan], message: String,
            milestone: String? = nil,
            at date: Date = .now, defaults: UserDefaults = .standard
        ) -> Self? {
            guard AnnualRecap.canDistribute(at: date, defaults: defaults),
                let child, child.userType == .child
            else { return nil }
            let recap = AnnualRecap(childID: child.id, loans: loans(), at: date)
            guard (1...Ticket.maxBooks).contains(recap.entries.count) else { return nil }
            return Self(child: child, message: message, milestone: milestone)
        }
    }

    extension View {
        func recapCompletion(
            _ completion: RecapCompletion?, undo: (() -> Void)? = nil,
            close: @escaping () -> Void
        ) -> some View {
            disabled(completion != nil)
                .accessibilityHidden(completion != nil)
                .overlay {
                    if let completion {
                        RecapCompletionCard(completion: completion, undo: undo, close: close)
                    }
                }
        }
    }

    /// 貸出・返却完了のメッセージと受け取りの選択肢を同じカードに載せる。
    private struct RecapCompletionCard: View {
        let completion: RecapCompletion
        let undo: (() -> Void)?
        @Environment(\.scenePhase) private var phase
        let close: () -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
        @State private var expanded = false

        var body: some View {
            ZStack {
                Color.black.opacity(0.22).ignoresSafeArea()
                if completion.milestone != nil && !reduceMotion && !expanded {
                    ConfettiView(seed: 1)
                }
                GeometryReader { bounds in
                    ScrollView {
                        VStack(spacing: 16) {
                            if !expanded {
                                if let milestone = completion.milestone {
                                    Image(systemName: "party.popper.fill").foregroundStyle(.orange)
                                        .font(.largeTitle)
                                    Text(milestone).font(.title2.bold())
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(
                                            AppColor.borrowActionForeground, AppColor.borrowAction
                                        )
                                        .font(.system(size: 56))
                                }
                                Text(completion.message).font(.title3.bold())
                                if let undo {
                                    Button(
                                        "元に戻す", systemImage: "arrow.uturn.backward", action: undo
                                    )
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("return.recap.undo")
                                }
                                Button {
                                    expanded = true
                                } label: {
                                    RecapInvitation()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("今年の絵本まとめを受け取る")
                                .accessibilityInputLabels(["スマホで受け取る", "今年の絵本まとめを受け取る"])
                                .accessibilityHint("名前を入れるか選んで、スマホ用のQRコードを表示できます。")
                                .accessibilityIdentifier(
                                    undo == nil ? "borrow.recap" : "return.recap"
                                )
                                .kioskIdleTimeout(
                                    ticket: 0, timeout: .seconds(voiceOver ? 15 : 7),
                                    onTimeout: close)
                                Button("完了", action: close).buttonStyle(.bordered)
                            } else {
                                RecapControls(child: completion.child, close: close)
                            }
                        }
                        .controlSize(.large)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .frame(maxWidth: 420)
                        .background(.regularMaterial, in: .rect(cornerRadius: 22))
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .accessibilityAddTraits(.isModal)
            .onChange(of: phase) {
                if phase == .background && !expanded { close() }
            }
        }
    }

    private struct RecapInvitation: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var lightPassed = false
        private let green = Color(red: 0.09, green: 0.27, blue: 0.23)
        private let gold = Color(red: 0.78, green: 0.51, blue: 0.13)

        private let shape = RoundedRectangle(cornerRadius: 18)
        private var sparkle: some View {
            Image(systemName: "sparkle").foregroundStyle(gold).font(.caption)
        }

        var body: some View {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    sparkle
                    Text("今年の絵本まとめ")
                        .font(.system(.title3, design: .serif, weight: .bold))
                    sparkle
                }
                Text("どんな絵本に出会ったかな？")
                    .font(.subheadline)
                HStack(spacing: 8) {
                    Image(systemName: "gift.fill").foregroundStyle(.white, Color.yellow)
                    Text("スマホで受け取る").font(.headline)
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(green, in: Capsule())
                .padding(.top, 4)
            }
            .foregroundStyle(green)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(
                    colors: [
                        Color(red: 1, green: 0.94, blue: 0.76),
                        Color(red: 1, green: 0.99, blue: 0.93),
                        Color(red: 1, green: 0.91, blue: 0.68),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .overlay {
                    if !reduceMotion {
                        GeometryReader { bounds in
                            LinearGradient(
                                colors: [.clear, .white.opacity(0.88), .clear],
                                startPoint: .leading, endPoint: .trailing
                            )
                            .frame(width: 80)
                            .rotationEffect(.degrees(18))
                            .offset(x: lightPassed ? bounds.size.width + 60 : -140)
                            .onAppear {
                                withAnimation(.easeInOut(duration: 1.3).delay(0.35)) {
                                    lightPassed = true
                                }
                            }
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(gold.opacity(0.55))
            }
            .contentShape(shape)
        }
    }

    struct RecapSharingView: View {
        let child: User
        let close: () -> Void

        var body: some View {
            NavigationStack {
                ScrollView {
                    RecapControls(child: child, close: close)
                        .frame(maxWidth: 420)
                        .padding(24)
                        .frame(maxWidth: .infinity)
                }
                .navigationTitle("今年の絵本まとめ")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private struct RecapControls: View {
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
                        QRCodeImage(url: url)
                            .id(url)
                            .padding(16)
                            .background(.white, in: .rect(cornerRadius: 16))
                            .environment(\.colorScheme, .light)
                        Text(
                            iPhone
                                ? "カメラで読み取り「開く」を押してください。受信が始まらない場合は、アプリ内でもう一度読み取ってください。"
                                : "カメラで読み取り、Chromeで開いてください。"
                        )
                        .font(.callout).foregroundStyle(.secondary)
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
                    Label("絵本の記録はサーバーに保存せず、Bluetoothで直接送ります。", systemImage: "lock.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Toggle("まとめに名前を入れる", isOn: $includeName)
                    Text("QRコードは2分間有効です。近くで読み取った方はどなたでも受け取れます。受け取りが終わったら「完了」を押してください。")
                        .font(.callout).foregroundStyle(.secondary)
                    if let issue { Text(issue).foregroundStyle(.red) }
                    Button("QRコードを表示", systemImage: "qrcode") {
                        preparing = true
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .kioskIdleTimeout(ticket: includeName ? 1 : 0, onTimeout: finish)
                }
                Button("完了", action: finish).buttonStyle(.bordered).controlSize(.large)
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
            guard AnnualRecap.canDistribute(), child.userType == .child else {
                return finish()
            }
            let catalog = Dictionary(
                books.books.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            let recap = AnnualRecap(
                childID: child.id, loans: loans.getAllLoans(), catalog: Set(catalog.keys))
            guard !recap.entries.isEmpty else {
                issue = "今年の貸出記録はありません。"
                return
            }
            guard recap.entries.count <= Ticket.maxBooks else {
                issue = "\(Ticket.maxBooks)種類までの絵本を送信できます。"
                return
            }
            do {
                let items = try await RecapBooks.prepare(
                    recap, catalog: catalog,
                    name: includeName ? child.name : nil)
                guard !Task.isCancelled, !closed, AnnualRecap.canDistribute() else {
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
