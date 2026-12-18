import PictureBookLendingDomain
import PictureBookLendingInfrastructure
import PictureBookLendingModel
import PictureBookLendingUI
import SwiftUI

/// 貸出シートのContainer View（図書一覧から開く子シート）
///
/// 一時的な貸出タスク（「だれが借りますか？」→「どの枠で借りますか？」→ ✓カード）を
/// シートの中だけで完結させる。シート表示ごとに@Stateごと生成・破棄されるため、
/// 遷移パスや組の絞り込みは初期値（空・全組）から必ず始まる。前回の貸出の状態は残らない。
///
/// このViewの@State（`sheetPath`・`selectedClassGroupId`・各種フィードバック等）は
/// すべてシート内フロー専用。「画面の境界＝状態の境界」に従い、
/// 図書一覧（親）の状態とは混ぜない。
///
/// 親への通知はクロージャで最小限に：
/// - `onClose`: ✕ボタン・無操作タイムアウトでシートを閉じるだけ
/// - `onLendCompleted`: ✓カードが消えた後、シートを閉じて次の貸出へ引き継ぐ
///   （図書一覧の絞り込み解除・先頭スクロールは親側の状態なので親に委ねる）
struct BorrowSheetContainerView: View {
    @AppStorage("setupGuideStarted") private var setupStarted = false
    @AppStorage("setupGuideCompleted") private var setupCompleted = false
    @Environment(LoanModel.self) private var loanModel
    @Environment(UserModel.self) private var userModel
    @Environment(ClassGroupModel.self) private var classGroupModel
    @Environment(\.analytics) private var analytics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    /// フォームシート内部の遷移パス（利用者選択→枠確認）
    @State private var sheetPath = NavigationPath()
    /// 利用者選択画面で組チップにより絞り込み中の組ID（nilなら全組）
    @State private var selectedClassGroupId: UUID?
    @State private var alertState = AlertState()
    #if os(iOS)
        @State private var completion: RecapCompletion?
    #endif
    @State private var successFeedback = SuccessFeedback()
    /// 貸出が節目（同じ図書の繰り返し・連続週・種類数）に達したときの紙吹雪お祝いカード状態
    @State private var celebrationFeedback = CelebrationFeedback()
    /// 貸出後、✓カードの表示が終わったらシートを閉じる（図書一覧へ戻す）ための予約フラグ
    @State private var isPopPendingAfterLend = false
    /// 選択画面の無操作タイマーのトークン（操作のたびに更新して待ち時間を延長する）
    @State private var idleTicket = 0
    /// 枠確認画面での返却（本の入れ替え）用のUndoカード状態
    @State private var undoFeedback = UndoFeedback()
    /// 表紙の拡大表示状態（枠確認画面の表紙タップで開く）
    @State private var isCoverZoomPresented = false
    /// 貸出フローの所要時間の計測（シート表示＝このViewの生成で開始）
    @State private var stopwatch = FlowStopwatch()
    /// このシートの貸出フローの結末（離脱を記録してよいかの唯一の判断材料）
    ///
    /// 完了率・離脱率が狂わないよう、1回のシートにつき記録は高々1件に抑える。
    /// 完了後の閉じるは離脱ではなく、また無操作タイマーは選択画面と表紙の拡大表示の
    /// 両方で同時に生きていて同じチケットで同時に発火しうるため、
    /// 閉じる要求が何度来ても`.inProgress`のときだけ記録する
    @State private var sheetOutcome = SheetOutcome.inProgress
    /// 表紙⇄拡大表示のズーム遷移用Namespace
    @Namespace private var coverZoomNamespace

    /// タップされた図書と開いた時点の貸出状態のスナップショット（シートの提示単位）
    let context: BorrowSheetContext
    /// シートを閉じるだけの要求（✕ボタン・無操作タイムアウト）
    let onClose: () -> Void
    /// 貸出が完了し✓カードも消えたときの通知（親が図書一覧を次の貸出へ引き継ぐ）
    let onLendCompleted: () -> Void

    /// 貸出成功の✓カードの表示時間。カードの消滅がシートを閉じる合図を兼ねるため、
    /// 既定の1.5秒では読み切る前に画面が変わってしまう。読み切れる長さに延ばす
    private static let lendFeedbackDuration: Duration = .seconds(2.5)

    private enum Layout {
        static let sectionSpacing: CGFloat = 24
        static let headerContentSpacing: CGFloat = 16
        static let headerTextSpacing: CGFloat = 4
        /// 表紙（図書確認の主役として大きく見せる。文字が見えづらい利用者への配慮のため、
        /// 家庭の枠の貸出中カードのサムネイル寸法とはあえて揃えない）
        static let coverWidth: CGFloat = 140
        static let coverHeight: CGFloat = 180
        static let coverCornerRadius: CGFloat = 10
        /// 拡大できることを示す虫めがねバッジの内側余白と表紙端からの間隔
        static let zoomBadgeInnerPadding: CGFloat = 6
        static let zoomBadgeEdgePadding: CGFloat = 8
    }

    private var bookSummaryLayout: AnyLayout {
        dynamicTypeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Layout.headerContentSpacing))
            : AnyLayout(HStackLayout(spacing: Layout.headerContentSpacing))
    }

    /// 表紙⇄拡大表示のズーム遷移の対応付けID
    private enum CoverZoomSource: Hashable {
        case cover
    }

    /// 貸出フローの結末（`sheetOutcome`参照）
    private enum SheetOutcome: Hashable {
        /// まだ完了も離脱もしていない（＝閉じたら離脱として記録する）
        case inProgress
        /// 貸出が確定した
        case completed
        /// 離脱として記録済み
        case abandoned
    }

    private var lending: some View {
        NavigationStack(path: $sheetPath) {
            borrowerPickScreen(for: context)
                .navigationDestination(for: BorrowConfirmRoute.self) { route in
                    slotConfirmScreen(for: route)
                }
        }
    }

    var body: some View {
        lending
            .alert(alertState.title, isPresented: $alertState.isPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertState.message)
            }
            .successFeedback($successFeedback, displayDuration: Self.lendFeedbackDuration)
            // 貸出が節目に達したときは✓カードの代わりに紙吹雪でお祝いする
            // （自動終了・タップスキップ付き。DESIGN_PRINCIPLES「節目のお祝い」）
            .celebrationFeedback($celebrationFeedback)
            // 枠確認画面での返却（本の入れ替え）に対するUndoカード。
            // 取り消してもその場に留まり、枠に本が戻るのを見せる
            .undoFeedback($undoFeedback, onUndo: handleUndoReturn)
            #if os(iOS)
                .recapCompletion(completion, close: onLendCompleted)
                .sensoryFeedback(.success, trigger: completion != nil)
            #endif
            .onChange(of: successFeedback.isPresented) {
                if !successFeedback.isPresented { feedbackEnded() }
            }
            .onChange(of: celebrationFeedback.isPresented) {
                if !celebrationFeedback.isPresented { feedbackEnded() }
            }
            .onChange(of: scenePhase) { _, newPhase in
                // バックグラウンドに居た時間は貸出の所要時間として意味を持たないため計測を捨てる
                // （docs/ANALYTICS_DESIGN.md §4）。
                // `.inactive`（コントロールセンターの引き下げ・通知バナー等の一過性の遷移）では捨てない：
                // 計測は復帰できないため、アプリを離れていない遷移で無効化すると所要時間を取りこぼす
                if newPhase == .background {
                    stopwatch.invalidate()
                }
            }
            // 誤スワイプで貸出タスクが途中で消えないようにする（閉じるのは✕ボタンから。
            // 絵本管理の貸出フォームと同じ作法）。
            // ただし「貸出中です」の案内だけの画面は入力途中のタスクがなく、
            // すぐ閉じてよい画面なのでスワイプでの閉じるを許可する
            .interactiveDismissDisabled(!context.isAlreadyLent)
            // 表紙の拡大表示（枠確認画面の表紙タップで開く）。
            // 文字が見えづらい利用者向けに画面いっぱいのフルスクリーンで見せる。
            // 拡大中もシート側の無操作15秒の置き去り復帰は生きており、
            // 拡大したまま立ち去っても家庭の枠画面は残らない
            #if os(iOS)
                .fullScreenCover(isPresented: $isCoverZoomPresented) {
                    coverZoomScreen
                }
            #else
                .sheet(isPresented: $isCoverZoomPresented) {
                    coverZoomScreen
                }
            #endif
    }

    // MARK: - Private Views

    /// 利用者選択画面（フォームシートの最初の画面・「だれが借りますか？」）
    ///
    /// 貸出中の図書が選ばれた場合は貸出できない理由を説明する空状態を表示する。
    /// 判定はitemに焼き込んだスナップショットを使う（理由は`BorrowSheetContext`参照）
    private func borrowerPickScreen(for context: BorrowSheetContext) -> some View {
        sheetScreen(title: "だれが借りますか？") {
            if context.isAlreadyLent {
                ContentUnavailableView(
                    "この図書は貸出中です",
                    systemImage: "book.closed",
                    description: Text(lentBookDescription(for: context.book))
                )
            } else {
                BorrowerListView(
                    sections: allUserSections,
                    layoutStyle: .selectionGrid,
                    // 自分の組が分かっていて切り替えたい画面なので、
                    // チップはインデックスではなくフィルタとして動作させる
                    chipBehavior: .filter(selection: $selectedClassGroupId),
                    emptyStateTitle: "利用者が登録されていません",
                    emptyStateDescription: "設定画面から利用者を登録してください",
                    onSelect: { row in
                        analytics.track(.borrowUserSelected(elapsedMs: stopwatch.elapsedMs()))
                        sheetPath.append(BorrowConfirmRoute(book: context.book, userId: row.id))
                    }
                )
            }
        }
    }

    /// 枠確認画面（シート内で利用者タップから進む先・「どの枠で借りますか？」）
    ///
    /// 選んだ図書の要約（表紙＋タイトル＋著者）を上部に示し、
    /// 家庭の枠領域（貸出文脈）で空き枠を選ばせる。
    /// 表紙は図書確認の主役として大きく見せ、タップでさらに全画面へ拡大できる
    private func slotConfirmScreen(for route: BorrowConfirmRoute) -> some View {
        sheetScreen(title: "どの枠で借りますか？") {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
                    bookSummaryLayout {
                        coverZoomButton(for: route.book)

                        VStack(alignment: .leading, spacing: Layout.headerTextSpacing) {
                            Text("『\(route.book.title)』")
                                .font(.title3.bold())
                                .fixedSize(horizontal: false, vertical: true)
                            if let author = route.book.author {
                                Text(author)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    FamilyLoanSlotsContainerView(
                        undoFeedback: $undoFeedback,
                        userId: route.userId,
                        context: .borrowing(onSlotSelected: { slotUserId in
                            handleLend(route: route, slotUserId: slotUserId)
                        })
                    )
                    if setupStarted && !setupCompleted {
                        Text("「この枠で借りる」を押すと、貸出が確定します。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
        }
    }

    /// 枠確認画面の表紙（タップで全画面拡大・虫めがねバッジ付き）
    ///
    /// 文字が見えづらい利用者がタイトル等を確かめられるように、
    /// タップで表紙を画面いっぱいに拡大する。虫めがねバッジは
    /// 「押すと拡大できる」ことを示す視覚的な手がかり
    private func coverZoomButton(for book: Book) -> some View {
        Button {
            idleTicket += 1
            isCoverZoomPresented = true
        } label: {
            BookImageView(imageURL: book.resolvedImageSource) {
                Image(systemName: "book.closed")
                    .foregroundStyle(.secondary)
                    .font(.largeTitle)
            }
            .aspectRatio(contentMode: .fit)
            .frame(width: Layout.coverWidth, height: Layout.coverHeight)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: Layout.coverCornerRadius))
            .overlay(alignment: .bottomTrailing) {
                // 対象ユーザー（文字が見えづらい人）に見える手がかりであるため、
                // 小さな飾りではなくはっきりした大きさ・コントラストで出す
                Image(systemName: "plus.magnifyingglass")
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                    .padding(Layout.zoomBadgeInnerPadding)
                    .background(.regularMaterial, in: Circle())
                    .padding(Layout.zoomBadgeEdgePadding)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("表紙を拡大")
        #if os(iOS)
            .matchedTransitionSource(id: CoverZoomSource.cover, in: coverZoomNamespace)
        #endif
    }

    /// 表紙の拡大表示画面（タップか✕で閉じる）
    ///
    /// 拡大には小サムネイルではなく大きい画像（`resolvedImageSource`）を使い、
    /// 読み込み中は小サムネイルを段階表示して「同じものが大きくなった」連続性を保つ。
    /// シート側の無操作タイマーはfullScreenCover表示中も生き続けることを実測済みだが、
    /// OSバージョン差でライフサイクルが変わっても置き去り復帰（家庭の枠画面を
    /// 次の利用者に見せない）が破られないよう、拡大画面自身にも同じタイムアウトを掛ける
    private var coverZoomScreen: some View {
        BookCoverZoomView(
            imageURL: context.book.resolvedImageSource,
            placeholderImageURL: context.book.resolvedSmallImageSource,
            title: context.book.title
        ) {
            idleTicket += 1
            isCoverZoomPresented = false
        }
        .kioskIdleTimeout(ticket: idleTicket) {
            isCoverZoomPresented = false
            handleClose(reason: .idleTimeout)
        }
        #if os(iOS)
            .navigationTransition(.zoom(sourceID: CoverZoomSource.cover, in: coverZoomNamespace))
        #endif
    }

    /// シート内画面の共通装飾（無操作タイマー・インラインタイトル・✕閉じるボタン）
    ///
    /// ✕ボタンは、下スワイプでの閉じ方を知らない利用者のための明示的な閉じる手段
    private func sheetScreen(
        title: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        content()
            // コンテンツ領域のタッチ（タップ・スクロール）で無操作タイマーを延長する。
            // 200人の一覧をゆっくり探している最中に置き去り扱いで閉じないようにする。
            // ナビバー（戻る・✕）には掛けない：バーのボタンのタッチと競合して
            // 戻るボタンが効かなくなるため、コンテンツにだけ付ける
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { _ in idleTicket += 1 }
            )
            .kioskIdleTimeout(ticket: idleTicket) { handleClose(reason: .idleTimeout) }
            .navigationTitle(title)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button(role: .close) {
                        handleClose(reason: .userClosed)
                    }
                    .accessibilityIdentifier("borrow.close")
                }
            #endif
    }

    // MARK: - Computed Properties

    private var isBorrowInProgress: Bool {
        !context.isAlreadyLent && sheetOutcome == .inProgress
    }

    /// 利用者選択画面の組セクション（組は組一覧の並び順、組内は利用者名順）
    ///
    /// 一覧から隠すのは「別の入口から構造的に到達できる利用者」＝保護者だけ
    /// （保護者の枠は園児タップ後の家庭の画面から必ず選べる。IA_REVIEW 追記12）。
    /// 園児と、大人の組の独立利用者（先生・職員）はそのまま表示する。
    /// 紐づく園児が実在しない保護者は入口を失うため、本人を表示するフォールバック。
    /// 家庭の全員が借用中の行には「空き枠なし」バッジを付け、タップ前に結果を知らせる。
    /// 一覧に出す利用者の判定は`userModel.getFamilyEntranceUsers()`に委譲する。
    private var allUserSections: [BorrowerListSection] {
        let allUsers = userModel.getAllUsers()
        let entranceUsers = userModel.getFamilyEntranceUsers()
        let classGroupOrder = Dictionary(
            uniqueKeysWithValues: classGroupModel.getAllClassGroups().enumerated().map {
                ($1.id, $0)
            }
        )

        // 空き枠判定の材料：借用中の利用者IDと、園児→紐づく保護者の対応表
        let borrowedUserIds = Set(loanModel.activeLoans.map { $0.user.id })
        var guardiansByChildId: [UUID: [User]] = [:]
        for user in allUsers {
            if case .guardian(let relatedChildId) = user.userType {
                guardiansByChildId[relatedChildId, default: []].append(user)
            }
        }

        return Dictionary(grouping: entranceUsers) { $0.classGroupId }
            .map { classGroupId, users in
                BorrowerListSection(
                    id: classGroupId,
                    title: classGroupModel.findClassGroupById(classGroupId)?.name ?? "未分類",
                    rows:
                        users
                        .sorted { $0.name < $1.name }
                        .map { user in
                            // 家庭の全員（本人＋紐づく保護者）が借用中なら空き枠なし。
                            // `FamilyLoanSlotsContainerView.trackBlockedIfNoOpenSlot`と
                            // 同じ判定意図だが、入力（利用者＋借用者IDの集合／枠の表示データ）が
                            // 違うため別実装。判定を変えるときは両方を確認する
                            let familyMembers = [user] + (guardiansByChildId[user.id] ?? [])
                            return BorrowerRowDisplay(
                                id: user.id,
                                name: user.name,
                                isGuardian: user.userType.category == .guardian,
                                isOverdue: false,
                                hasNoOpenSlot: familyMembers.allSatisfy {
                                    borrowedUserIds.contains($0.id)
                                }
                            )
                        }
                )
            }
            .sorted { lhs, rhs in
                switch (classGroupOrder[lhs.id], classGroupOrder[rhs.id]) {
                case (let l?, let r?): l < r
                case (nil, nil): lhs.title < rhs.title
                case (nil, _): false
                case (_, nil): true
                }
            }
    }

    /// 貸出中の図書の説明文（「いつ戻るか」の目安を日付だけで知らせる）
    ///
    /// 誰が借りているかは表示しない（プライバシー配慮・IA_REVIEW 追記13）
    private func lentBookDescription(for book: Book) -> String {
        if let loan = loanModel.getCurrentLoan(bookId: book.id) {
            "\(loan.dueDateText)ごろ返却予定です"
        } else {
            "返却されると貸出できるようになります"
        }
    }

    /// 貸出先の枠の種別（記録用。利用者を解決できない場合は園児枠として扱う）
    private func slotType(of userId: UUID) -> AnalyticsEvent.SlotType {
        userModel.findUserById(userId)?.userType.category == .guardian ? .guardian : .child
    }

    // MARK: - Actions

    /// シートを閉じる（✕ボタン・無操作タイムアウトの共通経路）
    ///
    /// 完了しなかった貸出フローは離脱として記録する。
    /// 「貸出中です」の案内だけのシート（フロー未開始）と、
    /// 貸出が完了した後の閉じるは離脱ではないため記録しない。
    /// 複数の無操作タイマーが同時に発火しても記録は1件に抑える（`sheetOutcome`）
    private func handleClose(reason: AnalyticsEvent.AbandonReason) {
        #if os(iOS)
            guard completion == nil else { return }
        #endif
        if isBorrowInProgress {
            analytics.track(
                .borrowAbandoned(
                    lastStep: sheetPath.isEmpty ? .userSelection : .slotSelection,
                    reason: reason,
                    elapsedMs: stopwatch.elapsedMs()
                )
            )
            sheetOutcome = .abandoned
        }
        onClose()
    }

    /// 枠確認画面での返却の取り消し（Undoカードの「元に戻す」）
    ///
    /// 取り消したらその場に留まり、枠に本が戻るのを見せる
    private func handleUndoReturn() {
        guard let loanId = undoFeedback.targetId else { return }
        do {
            try loanModel.undoReturn(loanId: loanId)
            // 貸出フローの中で行われた返却の取り消し（枠の入れ替えのやり直し）。
            // 完了系のイベントと同じく、成立した操作だけを記録する
            analytics.track(.undoPerformed(flow: .borrow))
        } catch {
            alertState = .error("返却の取り消しに失敗しました", message: error.localizedDescription)
        }
    }

    private func feedbackEnded() {
        guard isPopPendingAfterLend else { return }
        isPopPendingAfterLend = false
        onLendCompleted()
    }

    /// 貸出の実行（枠選択のタップで確定・✓カードまたは節目のお祝いで完了を伝える）
    ///
    /// - Parameters:
    ///   - route: 名前一覧でタップされた利用者と選んだ図書
    ///   - slotUserId: 実際に借りる枠の持ち主（園児枠が埋まっていれば保護者枠になる）
    private func handleLend(route: BorrowConfirmRoute, slotUserId: UUID) {
        let book = route.book
        do {
            let loan = try loanModel.lendBook(bookId: book.id, userId: slotUserId)
            let name = userModel.findUserById(slotUserId)?.name ?? ""
            // 保護者枠へのフォールバック＝園児の名前で入ったのに保護者の枠で借りたか
            // （保護者の名前で入って園児の枠で借りるのは通常の代行操作でありフォールバックではない）
            let usedSlotType = slotType(of: slotUserId)
            analytics.track(
                .borrowCompleted(
                    totalMs: stopwatch.elapsedMs(),
                    slotType: usedSlotType,
                    isGuardianFallback: usedSlotType == .guardian
                        && slotType(of: route.userId) == .child,
                    findMethod: context.findMethod
                )
            )
            sheetOutcome = .completed
            idleTicket += 1
            let milestone = loanModel.achievedMilestones(for: loan).first
            let message =
                milestone?.celebrationMessage(userName: name, bookTitle: book.title)
                ?? "\(name)さんに『\(book.title)』を貸出しました"
            #if os(iOS)
                completion = RecapCompletion.offer(
                    child: userModel.familyRepresentative(of: slotUserId),
                    loans: loanModel.getAllLoans(), message: message,
                    milestone: milestone?.celebrationTitle)
                if completion != nil { return }
            #endif
            isPopPendingAfterLend = true
            if let milestone {
                celebrationFeedback.show(title: milestone.celebrationTitle, message: message)
            } else {
                successFeedback.show(message)
            }
        } catch {
            alertState = .error("貸出に失敗しました", message: error.localizedDescription)
        }
    }
}

/// 枠確認画面への遷移値（選んだ図書＋家庭を特定する利用者ID）
private struct BorrowConfirmRoute: Hashable {
    let book: Book
    let userId: UUID
}

#Preview("貸出先・空き枠なしと長い名前") {
    let mockFactory = MockRepositoryFactory()
    let bookModel = BookModel(
        repository: mockFactory.bookRepository,
        imageStorageRepository: mockFactory.imageStorageRepository)
    let userModel = UserModel(repository: mockFactory.userRepository)
    let classGroupModel = ClassGroupModel(repository: mockFactory.classGroupRepository)
    let loanModel = LoanModel(
        repository: mockFactory.loanRepository,
        bookRepository: mockFactory.bookRepository,
        userRepository: mockFactory.userRepository,
        loanSettingsRepository: mockFactory.loanSettingsRepository
    )

    // 1人だけの組と、保護者枠のみ空き・全枠使用中・長い名前の混在する組を確認する。
    let momo = ClassGroup(name: "もも組", ageGroup: AgeGroup.age(4), year: 2026)
    try! mockFactory.classGroupRepository.save(momo)

    let sakura = try! userModel.registerUser(User(name: "いとう さくら", classGroupId: momo.id))
    _ = try! userModel.registerUser(
        User(
            name: "伊藤 由美子", classGroupId: momo.id,
            userType: .guardian(relatedChildId: sakura.id)))
    let haruto = try! userModel.registerUser(User(name: "あおき はると", classGroupId: momo.id))
    for name in ["うえだ そうた", "かとう ひまり", "さとう こうのすけ", "たなか あおい", "なかむら ゆい", "ほしの りく"] {
        _ = try! userModel.registerUser(User(name: name, classGroupId: momo.id))
    }
    let tsubomi = ClassGroup(name: "つぼみ組", ageGroup: .age(3), year: 2026)
    try! mockFactory.classGroupRepository.save(tsubomi)
    _ = try! userModel.registerUser(User(name: "はる", classGroupId: tsubomi.id))
    let first = try! bookModel.registerBook(Book(title: "つきのもり"))
    let second = try! bookModel.registerBook(Book(title: "うみのたび"))
    _ = try! loanModel.lendBook(bookId: first.id, userId: haruto.id)
    _ = try! loanModel.lendBook(bookId: second.id, userId: sakura.id)

    let guriToGura = try! bookModel.registerBook(Book(title: "ぐりとぐら", author: "中川李枝子"))

    return BorrowSheetContainerView(
        context: BorrowSheetContext(book: guriToGura, isAlreadyLent: false),
        onClose: {},
        onLendCompleted: {}
    )
    .environment(bookModel)
    .environment(userModel)
    .environment(loanModel)
    .environment(classGroupModel)
}
