import SwiftUI
import AVFoundation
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

    var body: some View {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 12) {
                        Color.clear.frame(height: 1).id("top")
                        if radio.running || (liveRecord != nil && archive.selected?.id == liveRecord) {
                            StoryView(batches: radio.batches, started: radio.started).id(sessionID)
                                .frame(height: 598)
                        } else if let record = archive.selected {
                            StoryView(batches: record.replay).id(record.id)
                                .frame(height: 598)
                        } else {
                            Text("絵本まとめ").font(.title.bold())
                            Text("園のiPadに表示されたQRコードを読み取ってください。")
                        }
                        if radio.running {
                            ProgressView(value: radio.progress)
                            Text("iPadの近くで受信中… \(radio.progress, format: .percent)")
                                .monospacedDigit()
                            Button("中止", role: .cancel) { radio.finish("中止しました。") }
                        } else {
                            Button("QRコードを読み取る", systemImage: "qrcode.viewfinder") {
                                Task {
                                    guard DataScannerViewController.isSupported,
                                          await AVCaptureDevice.requestAccess(for: .video),
                                          DataScannerViewController.isAvailable else {
                                        radio.finish("カメラの使用許可と対応端末を確認してください。")
                                        return
                                    }
                                    scanning = true
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            Text(radio.status).multilineTextAlignment(.center).font(.footnote)
                            if archive.records.isEmpty && archive.selected == nil {
                                Button("見本を見る") { archive.selected = Self.example }
                            } else if archive.selected?.id == Self.example.id {
                                Button("見本を閉じる") { archive.selected = nil }
                            }
                            LibraryView(archive: archive)
                        }
                    }.padding(.horizontal, 12)
                }
                .onChange(of: archive.selected?.id) { scroll.scrollTo("top") }
                .onChange(of: sessionID) { scroll.scrollTo("top") }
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

    // A local preview works year-round without a second device or a child record.
    private static let example: Record = {
        let titles = ["ほしの よる", "きつねの もり", "うみの たび"]
        let symbols = ["moon.stars.fill", "leaf.fill", "sailboat.fill"]
        let colors = [UIColor.systemIndigo, UIColor.systemTeal, UIColor.systemBlue]
        let books = titles.indices.map { i in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let cover = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 320), format: format).jpegData(withCompressionQuality: 0.85) { context in
                colors[i].setFill()
                context.fill(CGRect(x: 0, y: 0, width: 256, height: 320))
                UIImage(systemName: symbols[i])?.withTintColor(.white, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: 68, y: 72, width: 120, height: 120))
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                (titles[i] as NSString).draw(in: CGRect(x: 0, y: 228, width: 256, height: 55),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 25), .paragraphStyle: style, .foregroundColor: UIColor.white])
            }
            return SampleBook(id: i+1, day: 24+i*31, cover: cover, repeatDays: i == 0 ? [107, 183] : nil,
                              title: titles[i], recapYear: Calendar(identifier: .gregorian).component(.year, from: Date()), recipientName: "みほん")
        }
        return Record(id: UUID(), date: Date(), books: books)
    }()

    private func receive(_ url: URL?) {
        if url?.fragment == nil { return }
        guard let url, let ticket = Ticket(invocationURL: url) else {
            radio.finish("受け取り用のQRコードをもう一度読み取ってください。")
            return
        }
        receive(ticket)
    }

    private func receive(_ ticket: Ticket) {
        guard !radio.running else { return }
        sessionID = UUID()
        liveRecord = nil
        archive.message = nil
        archive.selected = nil
        radio.receive(ticket)
    }
}

private struct LibraryView: View {
    let archive: Archive
    @State private var deleting: Record?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("保存した記録").font(.title2.bold())
            Text("この端末だけに保存します。アプリが削除されると記録も消えます。")
                .font(.footnote).foregroundStyle(.secondary)
            if let message = archive.message { Text(message).font(.callout.bold()) }
            if archive.records.isEmpty { Text("まだ保存した記録はありません。") }
            ForEach(archive.records) { record in
                HStack {
                    Button {
                        archive.selected = record
                        archive.message = nil
                    } label: {
                        Label {
                            Text(record.label)
                        } icon: {
                            Image(systemName: archive.selected?.id == record.id ? "book.fill" : "book")
                        }
                    }
                    .frame(minHeight: 44)
                    Spacer()
                    Button("削除", role: .destructive) { deleting = record }
                        .frame(minHeight: 44)
                        .accessibilityLabel("\(record.label)を削除")
                }
                Divider()
            }
        }
        .alert("記録を削除しますか？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { record in
            Button("削除", role: .destructive) { archive.delete(record) }
            Button("キャンセル", role: .cancel) {}
        } message: { record in
            Text("\(record.label)をこの端末から削除します。元に戻せません。")
        }
    }
}

private extension Record {
    var replay: [BookBatch] { BookBatch.make(books) }

    var label: String {
        let name = books.compactMap(\.recipientName).first.map { $0 + "さん ・ " } ?? ""
        return name + "\(date.formatted(date: .numeric, time: .standard)) ・ \(books.count)冊"
    }
}
