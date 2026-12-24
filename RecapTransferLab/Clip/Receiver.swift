import AVFoundation
import SwiftUI
import VisionKit

#if RECAP_CLIP
    @main
    struct Receiver: App {
        var body: some Scene {
            WindowGroup { RecapReceiver() }
        }
    }
#else
    struct RecapReceiverScreen: View {
        var url: URL? = nil
        @Environment(\.dismiss) private var dismiss
        var body: some View {
            NavigationStack {
                RecapReceiver(initialURL: url)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("閉じる") { dismiss() }
                        }
                    }
            }
        }
    }
#endif

struct RecapReceiver: View {
    var initialURL: URL? = nil
    @State private var scanning = false
    @State private var radio = Radio()
    @State private var archive = Archive()
    @State private var liveRecord: UUID?
    @State private var sessionID = UUID()
    @Environment(\.scenePhase) private var phase

    @State private var confirmDiscard = false
    @State private var openedSession: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var unsaved: Bool {
        liveRecord != nil && !archive.records.contains { $0.id == liveRecord }
    }

    private func returnToLibrary() {
        archive.selected = nil
        liveRecord = nil
    }

    private var isWaiting: Bool { radio.running && openedSession != sessionID }

    private var isLive: Bool {
        radio.running || (liveRecord != nil && archive.selected?.id == liveRecord)
    }

    var body: some View {
        ZStack {
            if isLive || archive.selected != nil {
                reader
                    .accessibilityHidden(isWaiting)
                    .allowsHitTesting(!isWaiting)
                if isWaiting {
                    ReceivingView(progress: radio.progress, status: radio.status, cancel: cancel)
                        .transition(.opacity)
                }
            } else {
                LibraryView(archive: archive, status: radio.receiverNotice, scan: scan) {
                    archive.selected = Self.example
                }
            }
        }
        .foregroundStyle(Ink.green)
        .tint(Ink.green)
        .background(Ink.paper.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: openedSession)
        .alert("保存せずに本棚に戻りますか？", isPresented: $confirmDiscard) {
            Button("本棚に戻る", role: .destructive, action: returnToLibrary)
            Button("このまま見る", role: .cancel) {}
        } message: {
            Text("この記録は開き直せません。残すには最後のページでPDFを保存してください。")
        }
        .onAppear {
            archive.load()
            radio.onBooks = { [archive, selection = $liveRecord] books in
                archive.save(books)
                selection.wrappedValue = archive.selected?.id
            }
        }
        .task(id: initialURL) {
            if let initialURL { receive(initialURL) }
        }
        .onDisappear { if radio.running { radio.finish("受信を終了しました。") } }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                QRScanner { ticket in
                    scanning = false
                    guard let ticket else {
                        radio.finish("カメラを起動できませんでした。もう一度お試しください。")
                        return
                    }
                    receive(ticket)
                }
                .navigationTitle("絵本まとめのQRを読み取る")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { scanning = false }
                    }
                }
            }
        }
        #if RECAP_CLIP
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                receive(activity.webpageURL)
            }
        #endif
        #if DEBUG
            .task {
                if let value = ProcessInfo.processInfo.environment["RECAP_CLIP_URL"] {
                    receive(URL(string: value))
                }
            }
        #endif
        .onChange(of: phase) {
            if phase == .background && radio.running { radio.finish("画面を閉じたため中止しました。") }
        }
    }

    private var reader: some View {
        GeometryReader { size in
            // Match story.css. Only shrink short screens enough to keep the footer visible.
            let height =
                size.size.width >= 600 ? 432 : min(600, max(548, size.size.width * 1.38 + 58))
            let scale = min(1, max(0.85, (size.size.height - 44) / height))
            ScrollView {
                VStack(spacing: 0) {
                    ViewThatFits {
                        HStack { controls }
                        VStack { controls }
                    }
                    .padding(.horizontal, 16)
                    Spacer(minLength: 0)
                    if !radio.running && !radio.receiverNotice.isEmpty {
                        Text(radio.receiverNotice).font(.callout).padding(.horizontal)
                    }
                    Group {
                        if isLive {
                            story(batches: radio.batches, started: radio.started) { [sessionID] in
                                openedSession = sessionID
                            }.id(sessionID)
                        } else if let record = archive.selected {
                            story(batches: record.replay).id(record.id)
                        }
                    }
                    .frame(height: height)
                    .scaleEffect(scale)
                    .frame(height: height * scale)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: size.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private func story(
        batches: [BookBatch], started: ContinuousClock.Instant? = nil, onCover: (() -> Void)? = nil
    ) -> some View {
        if reduceMotion {
            StoryView(batches: batches, started: started, onCover: onCover)
        } else {
            CurlStory(batches: batches, started: started, onCover: onCover)
        }
    }

    @ViewBuilder private var controls: some View {
        if radio.running {
            Text("iPadのそばで受信中 \(radio.progress, format: .percent)")
                .monospacedDigit()
            Spacer(minLength: 8)
            Button("中止", action: cancel).frame(minHeight: 44)
        } else {
            Button("わたしの本棚", systemImage: "chevron.left") {
                if unsaved { confirmDiscard = true } else { returnToLibrary() }
            }.frame(minHeight: 44)
            Spacer(minLength: 8)
            if isLive {
                if !unsaved {
                    Label("受け取りました", systemImage: "checkmark").font(.footnote)
                } else {
                    Text("端末に保存できません。最後のページでPDF保存を。")
                        .font(.footnote).foregroundStyle(.red)
                }
            } else if archive.selected?.id == Self.example.id {
                Text("見本").font(.footnote)
            }
        }
    }

    private func cancel() {
        radio.finish("受け取りを中止しました。")
    }

    private func scan() {
        Task {
            guard DataScannerViewController.isSupported,
                await AVCaptureDevice.requestAccess(for: .video),
                DataScannerViewController.isAvailable
            else {
                radio.finish("カメラの使用許可と対応端末を確認してください。")
                return
            }
            scanning = true
        }
    }

    // A local preview works year-round without a second device or a child record.
    private static let example: Record = {
        let titles = ["ほしの よる", "きつねの もり", "うみの たび"]
        let symbols = ["moon.stars.fill", "leaf.fill", "sailboat.fill"]
        let colors = [UIColor.systemIndigo, UIColor.systemTeal, UIColor.systemBlue]
        let books = titles.indices.map { i in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let cover = UIGraphicsImageRenderer(
                size: CGSize(width: 256, height: 320), format: format
            )
            .jpegData(withCompressionQuality: 0.85) { context in
                colors[i].setFill()
                context.fill(CGRect(x: 0, y: 0, width: 256, height: 320))
                UIImage(systemName: symbols[i])?.withTintColor(
                    .white, renderingMode: .alwaysOriginal
                )
                .draw(in: CGRect(x: 68, y: 72, width: 120, height: 120))
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                (titles[i] as NSString).draw(
                    in: CGRect(x: 0, y: 228, width: 256, height: 55),
                    withAttributes: [
                        .font: UIFont.boldSystemFont(ofSize: 25), .paragraphStyle: style,
                        .foregroundColor: UIColor.white,
                    ])
            }
            return SampleBook(
                id: i + 1, day: 24 + i * 31, cover: cover, repeatDays: i == 0 ? [107, 183] : nil,
                title: titles[i],
                recapYear: Calendar(identifier: .gregorian).component(.year, from: Date()),
                recipientName: "みほん")
        }
        return Record(id: UUID(), date: Date(), books: books)
    }()

    private func receive(_ url: URL?) {
        guard let url, url.fragment != nil else { return }
        guard let ticket = Ticket(invocationURL: url) else {
            radio.finish("受け取り用のQRコードをもう一度読み取ってください。")
            return
        }
        receive(ticket)
    }

    private func receive(_ ticket: Ticket) {
        guard !radio.running else { return }
        if unsaved {
            confirmDiscard = true
            return
        }
        sessionID = UUID()
        liveRecord = nil
        archive.message = nil
        archive.selected = nil
        radio.receive(ticket)
    }
}

private enum Ink {
    static let green = Color(red: 0.09, green: 0.25, blue: 0.22)
    static let paper = Color(red: 0.98, green: 0.965, blue: 0.925)
    static let gold = Color(red: 0.96, green: 0.81, blue: 0.53)
}

private struct LibraryView: View {
    #if RECAP_CLIP
        private let retentionNote = "このApp Clipを最後に使ってから10日後に、\n記録は自動で削除されます。\n残したいときは最後のページでPDF保存を。"
    #else
        private let retentionNote = "記録は消えることがあります。\n残したいときは最後のページでPDF保存を。"
    #endif

    let archive: Archive
    let status: String
    let scan: () -> Void
    let sample: () -> Void
    @State private var deleting: Record?

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 16) {
                    Text("✦    My Library    ✦")
                        .font(.system(.headline, design: .serif).italic())
                        .foregroundStyle(.brown).accessibilityHidden(true)
                    Text("わたしの本棚")
                        .font(.system(.title, design: .serif, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(
                        archive.records.isEmpty
                            ? "園のiPadに表示されたQRコードを読み取ってください。"
                            : "この端末に保存した絵本まとめ"
                    )
                    .font(.subheadline)
                    if !status.isEmpty {
                        Text(status).font(.callout)
                    }
                    if let message = archive.message {
                        Text(message).font(.callout.bold())
                    }
                    if archive.records.isEmpty {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 64)).padding(.top, 28).accessibilityHidden(true)
                        Button("見本を見る", action: sample).frame(minHeight: 44)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(archive.records) { record in
                            Divider()
                            row(record)
                        }
                    }
                    Spacer(minLength: 16)
                    Button(action: scan) {
                        Label("QRコードを読み取る", systemImage: "qrcode.viewfinder").foregroundStyle(
                            Ink.paper
                        )
                        .font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    Text(retentionNote)
                        .font(.footnote).foregroundStyle(Ink.green.opacity(0.8))
                }
                .multilineTextAlignment(.center)
                .padding(.vertical, 24)
                .padding(.horizontal, bounds.size.width < 360 ? 14 : 24)
                .frame(maxWidth: 480, minHeight: bounds.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .alert(
            "記録を削除しますか？",
            isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting
        ) { record in
            Button("削除", role: .destructive) { archive.delete(record) }
            Button("キャンセル", role: .cancel) {}
        } message: { record in
            Text("\(record.label)をこの端末から削除します。元に戻せません。")
        }
    }
    private func row(_ record: Record) -> some View {
        HStack(spacing: 8) {
            Button {
                archive.selected = record
                archive.message = nil
            } label: {
                HStack(spacing: 12) {
                    if let data = record.featured?.cover, let cover = UIImage(data: data) {
                        Image(uiImage: cover).resizable().scaledToFit()
                            .frame(width: 69, height: 98)
                            .shadow(color: .black.opacity(0.16), radius: 4, y: 4)
                            .rotationEffect(.degrees(-4)).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.year).font(.footnote)
                        Text(record.title).font(.system(.title3, design: .serif, weight: .bold))
                        Text("\(record.count)回 借りました").font(.subheadline)
                        Text(record.date.formatted(date: .numeric, time: .standard))
                            .font(.caption).foregroundStyle(Ink.green.opacity(0.8))
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("削除", systemImage: "trash", role: .destructive) { deleting = record }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
            .accessibilityLabel("\(record.label)の操作")
        }
        .padding(.vertical, 18)
    }
}

extension Record {
    fileprivate var replay: [BookBatch] { BookBatch.make(books) }
    fileprivate var featured: SampleBook? { books.first { $0.recapYear != nil } ?? books.first }
    fileprivate var year: String { featured?.recapYear.map { String($0) + "年" } ?? "絵本まとめ" }
    fileprivate var title: String { featured?.recipientName.map { $0 + "さん" } ?? "あなたの絵本まとめ" }
    fileprivate var count: Int { books.reduce(0) { $0 + 1 + ($1.repeatDays?.count ?? 0) } }
    fileprivate var label: String {
        "\(title) ・ \(date.formatted(date: .numeric, time: .standard)) ・ \(count)回"
    }
}

private struct ReceivingView: View {
    let progress: Double
    let status: String
    let cancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var raised = false

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    ZStack {
                        Canvas { context, size in
                            context.scaleBy(x: size.width / 340, y: size.height / 285)
                            drawBook(in: &context)
                        }
                        .aspectRatio(340 / 285.0, contentMode: .fit)
                        stars.offset(y: raised ? -12 : 0).opacity(raised ? 0.68 : 1)
                    }
                    .frame(maxWidth: min(340, max(180, bounds.size.height * 0.46)))
                    .accessibilityHidden(true)
                    Text("おもいでを\nあつめているよ")
                        .font(.system(.title, design: .serif, weight: .bold))
                        .lineSpacing(6)
                    Text("園のiPadのそばで、この画面を\n開いたままお待ちください。")
                        .font(.subheadline).lineSpacing(4)
                    if progress == 0 {
                        ProgressView().tint(Ink.gold)
                        Text(status).font(.callout)
                    } else {
                        ProgressView(value: progress)
                            .tint(Ink.gold)
                            .overlay {
                                GeometryReader { size in
                                    Text("✦").font(.title2).foregroundStyle(Ink.gold)
                                        .shadow(color: Ink.gold, radius: 5)
                                        .position(
                                            x: size.size.width * progress, y: size.size.height / 2)
                                }
                            }
                            .frame(maxWidth: 250).padding(.top, 14)
                            .accessibilityLabel("受信の進み具合")
                        Text(progress, format: .percent)
                            .font(.system(.title3, design: .serif).italic().monospacedDigit())
                            .foregroundStyle(Ink.gold).accessibilityHidden(true)
                    }
                    Spacer(minLength: 16)
                    Button("受け取りを中止", action: cancel)
                        .tint(Ink.paper).frame(minHeight: 44)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Ink.paper)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }
        }
        .background {
            RadialGradient(
                colors: [Color(red: 0.23, green: 0.41, blue: 0.35), Ink.green],
                center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 300
            )
            .ignoresSafeArea()
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                    raised = true
                }
            }
        }
    }

    private var stars: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 340, y: size.height / 285)
            let points: [(CGFloat, CGFloat, CGFloat)] = [
                (170, 82, 46), (124, 61, 18), (218, 111, 25), (157, 129, 12), (230, 40, 13),
                (75, 105, 15), (280, 125, 10), (193, 25, 8), (272, 77, 7), (90, 54, 8),
                (199, 144, 8), (115, 104, 8), (160, 40, 5), (52, 141, 5), (195, 63, 5),
                (243, 81, 7),
            ]
            for (x, y, scale) in points {
                context.draw(
                    Text("✦").font(.system(size: scale)).foregroundColor(Ink.gold),
                    at: CGPoint(x: x, y: y))
            }
        }.aspectRatio(340 / 285.0, contentMode: .fit)
    }

    private func drawBook(in context: inout GraphicsContext) {
        let center = CGPoint(x: 170, y: 141)
        context.fill(
            Path(ellipseIn: CGRect(x: 40, y: 11, width: 260, height: 260)),
            with: .radialGradient(
                Gradient(colors: [Ink.gold.opacity(0.46), .clear]),
                center: center, startRadius: 0, endRadius: 130))
        for side in [1.0, -1.0] {
            var half = context
            half.translateBy(x: 170, y: 0)
            half.scaleBy(x: side, y: 1)
            func leaf(_ x: CGFloat, _ y: CGFloat, _ color: Color) {
                let path = Path { p in
                    p.move(to: CGPoint(x: 0, y: 218 + (y - 119) / 4))
                    p.addQuadCurve(
                        to: CGPoint(x: x - 17, y: y + 60),
                        control: CGPoint(x: -43, y: y + 50))
                    p.addLine(to: CGPoint(x: x, y: y))
                    p.addQuadCurve(to: CGPoint(x: 0, y: 183), control: CGPoint(x: -26, y: y + 6))
                    p.closeSubpath()
                }
                half.fill(path, with: .color(color))
            }
            leaf(-110, 154, Ink.gold)
            leaf(-106, 149, .brown)
            leaf(-101, 143, Ink.paper)
            leaf(-90, 134, Ink.gold)
            leaf(-75, 119, Color(red: 1, green: 0.94, blue: 0.76))
        }
        context.fill(
            Path { p in
                p.move(to: CGPoint(x: 170, y: 220))
                for (x, y) in [(164, 252), (175, 246), (183, 254), (177, 220)] {
                    p.addLine(to: CGPoint(x: x, y: y))
                }
                p.closeSubpath()
            }, with: .color(Color(red: 0.8, green: 0.37, blue: 0.24)))
    }
}
