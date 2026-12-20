import PictureBookLendingDomain
import PictureBookLendingInfrastructure
import PictureBookLendingModel
import PictureBookLendingUI
import SwiftUI

/// 返却モードのContainer View（返却タブのルート）
///
/// 現在貸出中の利用者を名前のみで一覧表示し、名前タップで家庭の返却Sheetを表示します。
/// 「延滞のみ」フィルタにより先生の月末俯瞰を兼ねます（SCREEN_DESIGN_PHASE2 §3）。
/// 検索は名前でも図書タイトルでもヒットします（本を手に持って来る人向け）。
struct ReturnListContainerView: View {
    @Environment(UserModel.self) private var userModel
    @Environment(LoanModel.self) private var loanModel
    @Environment(BookModel.self) private var bookModel
    @Environment(ClassGroupModel.self) private var classGroupModel
    @Environment(\.analytics) private var analytics
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
        @State private var completion: RecapCompletion?
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var selectedBorrower: BorrowerRowDisplay?
    @State private var searchText = ""
    @State private var isSearchFocused = false
    @State private var isOverdueOnly = false
    /// 一覧をトップへ戻すトリガ（返却完了ごとにインクリメント）
    @State private var scrollToTopTrigger = 0
    /// 全冊返却後、完了カードの表示が終わったら一覧へ戻るための予約フラグ
    @State private var isDismissPendingAfterReturn = false
    /// 家庭の画面の無操作タイマーのトークン（操作のたびに更新して待ち時間を延長する）
    @State private var idleTicket = 0
    @State private var alertState = AlertState()
    @State private var undoFeedback = UndoFeedback()
    @State private var undoBorrowerId: UUID?
    /// 設定画面表示状態
    @State private var isSettingsPresented = false
    /// 家庭の画面を開いてからの所要時間の計測（開くたびに作り直す）
    @State private var familyStopwatch: FlowStopwatch?

    /// 見本ホストでは実データを扱う設定への入口を表示しない。
    let showsSettings: Bool

    init(showsSettings: Bool = true) {
        self.showsSettings = showsSettings
    }

    var body: some View {
        NavigationStack {
            BorrowerListView(
                sections: filteredSections,
                layoutStyle: .adaptiveColumns,
                chipBehavior: .scrollIndex(scrollToTopTrigger: scrollToTopTrigger),
                isOverdueOnly: $isOverdueOnly,
                showsDisclosureIndicator: false,
                onSelect: handleSelect(_:)
            ) {
                #if os(iOS)
                    LendingSearchBar(
                        searchText: $searchText,
                        isSearchFocused: $isSearchFocused,
                        prompt: "名前 または 図書のタイトルで検索"
                    )
                #endif
            }
            .navigationTitle("返却")
            #if os(iOS)
                .navigationBarTitleDisplayMode(horizontalSizeClass == .regular ? .inline : .large)
            #else
                .searchable(text: $searchText, prompt: "名前 または 図書のタイトルで検索")
            #endif
            .toolbar {
                if showsSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("設定", systemImage: "gearshape") {
                            isSettingsPresented = true
                        }
                    }
                }
            }
            #if os(macOS)
                .sheet(isPresented: $isSettingsPresented) {
                    SettingsContainerView()
                }
            #else
                .fullScreenCover(isPresented: $isSettingsPresented) {
                    SettingsContainerView()
                }
            #endif
        }
        .sheet(item: $selectedBorrower) { borrower in
            NavigationStack {
                familyScreen(for: borrower)
                    .toolbar {
                        Button(role: .close, action: dismissFamily)
                            .accessibilityIdentifier("return.close")
                    }
            }
            #if os(iOS)
                .interactiveDismissDisabled(completion != nil)
                .recapCompletion(
                    completion, undo: handleUndoReturn, close: closeReturnRecap)
            #endif
            // タイマーは一覧側のundoFeedbackに任せ、Sheetにはカードだけを表示する。
            // 通常の返却では、手動で閉じても同じ取り消し状態が一覧に残る。
            .undoFeedbackCard(undoFeedback, isVisible: undoBorrowerId == borrower.id) {
                undoFeedback.dismiss()
                handleUndoReturn()
            }
            .alert(alertState.title, isPresented: $alertState.isPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertState.message)
            }
            .presentationSizing(.page)
        }
        // Sheet表示中のエラーはSheet側で提示する。
        .alert(
            alertState.title,
            isPresented: Binding(
                get: { alertState.isPresented && selectedBorrower == nil },
                set: { alertState.isPresented = $0 }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertState.message)
        }
        .undoFeedback($undoFeedback, onUndo: handleUndoReturn)
        .onChange(of: undoFeedback.isPresented) { wasPresented, isPresented in
            #if os(iOS)
                guard completion == nil else { return }
            #endif
            // カードがタイムアウトで消えたら一覧へ戻る（Undoで消えた場合は
            // handleUndoReturnが先に予約を取り消しているため、その場に留まる）
            if wasPresented && !isPresented && isDismissPendingAfterReturn
                && selectedBorrower != nil
            {
                dismissFamilyAndScrollTop()
            }
        }
        .onChange(of: selectedBorrower) { _, borrower in
            if borrower == nil {
                #if os(iOS)
                    completion = nil
                #endif
                isDismissPendingAfterReturn = false
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // バックグラウンドに居た時間は返却の所要時間として意味を持たないため計測を捨てる
            // （docs/ANALYTICS_DESIGN.md §4）。
            // `.inactive`（コントロールセンターの引き下げ・通知バナー等の一過性の遷移）では捨てない：
            // 計測は復帰できないため、アプリを離れていない遷移で無効化すると所要時間を取りこぼす
            if newPhase == .background {
                familyStopwatch?.invalidate()
            }
        }
        .onChange(of: isOverdueOnly) { _, isOn in
            // 先生の月末俯瞰＝1タップ動線が使われているかの答え合わせ。
            // ONにしたときだけ記録する（解除は同じ意味を持たない）
            if isOn {
                analytics.track(.overdueFilterToggled)
            }
        }
        .refreshable {
            refreshData()
        }
    }

    // MARK: - Private Views

    /// 一家庭分の返却を行うSheet
    private func familyScreen(for borrower: BorrowerRowDisplay) -> some View {
        ScrollView {
            FamilyLoanSlotsContainerView(
                undoFeedback: $undoFeedback,
                userId: borrower.id,
                context: .returning(
                    onReturnCompleted: handleReturnCompleted(hasRemainingLoans:wasOverdue:))
            )
            .padding()
        }
        .background {
            LibrarySurfaceBackgroundView()
                .ignoresSafeArea()
        }
        .kioskIdleTimeout(ticket: idleTicket) {
            #if os(iOS)
                guard completion == nil else { return }
            #endif
            dismissFamilyAndScrollTop()
        }
        .navigationTitle(Text("\(borrower.name)さんの返却"))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    // MARK: - Computed Properties

    /// 借用者1人分の内部データ（フィルタ用に非表示の図書タイトルも保持）
    private struct BorrowerEntry {
        let row: BorrowerRowDisplay
        let classGroupId: UUID
        let bookTitles: [String]
    }

    /// 貸出がある家庭の一覧（家庭の代表＝園児の名前順・家庭で1行）
    ///
    /// 保護者名義の貸出は`userModel.familyRepresentative(of:)`で紐づく園児（家庭の代表）の
    /// 行に寄せる（IA_REVIEW 追記16）。貸出フローの利用者選択と同じ
    /// 「家庭のキーは園児名」の原則で、園児と保護者が両方借りている家庭も1行にまとまる。
    /// 利用者が削除済みで解決できない場合は貸出時のスナップショット（`loan.user`）を使う。
    /// タップ先の家庭の画面には従来どおり家庭全員の貸出が並ぶ
    private var borrowerEntries: [BorrowerEntry] {
        let now = Date()
        let activeLoans = loanModel.activeLoans
        // body評価のたびに走るため、ループ内の線形検索を避けて
        // id→要素の辞書を先に1回だけ作る（200利用者・500冊規模への備え）
        let booksById = Dictionary(uniqueKeysWithValues: bookModel.books.map { ($0.id, $0) })

        var familyLoans: [UUID: (representative: User, loans: [Loan])] = [:]
        for loan in activeLoans {
            let representative = userModel.familyRepresentative(of: loan.user.id) ?? loan.user
            familyLoans[representative.id, default: (representative, [])].loans.append(loan)
        }

        return familyLoans.values
            .map { representative, loans in
                BorrowerEntry(
                    row: BorrowerRowDisplay(
                        id: representative.id,
                        name: representative.name,
                        isGuardian: representative.userType.category == .guardian,
                        isOverdue: loans.contains { $0.isOverdue(at: now) }
                    ),
                    classGroupId: representative.classGroupId,
                    bookTitles: loans.compactMap { booksById[$0.bookId]?.title }
                )
            }
            .sorted { $0.row.name < $1.row.name }
    }

    /// 検索語（前後の空白を落としたもの）
    ///
    /// 表示の絞り込み（`filteredEntries`）と記録の判定（`resolveFindMethod`）で
    /// 同じ検索語を使い、空白だけの入力で「絞り込まれているのに記録は`browse`」になる
    /// 食い違いを防ぐ
    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespaces)
    }

    /// 検索・延滞フィルタを適用した借用者（組はフィルタせずインデックスでスクロール）
    private var filteredEntries: [BorrowerEntry] {
        // 200人規模でbody評価のたびに走るため、トリムは1回だけ行って閉じ込める
        let query = trimmedSearchText
        return
            borrowerEntries
            .filter { entry in
                if isOverdueOnly && !entry.row.isOverdue {
                    return false
                }
                if !query.isEmpty {
                    let matchesName = entry.row.name.localizedStandardContains(query)
                    let matchesTitle = entry.bookTitles.contains {
                        $0.localizedStandardContains(query)
                    }
                    return matchesName || matchesTitle
                }
                return true
            }
    }

    /// 組セクション単位の表示データ（既存の貸出管理・絵本一覧と同じ見た目の慣習）
    private var filteredSections: [BorrowerListSection] {
        let classGroupOrder = Dictionary(
            uniqueKeysWithValues: classGroupModel.getAllClassGroups().enumerated().map {
                ($1.id, $0)
            }
        )

        return Dictionary(grouping: filteredEntries) { $0.classGroupId }
            .map { classGroupId, entries in
                BorrowerListSection(
                    id: classGroupId,
                    title: classGroupModel.findClassGroupById(classGroupId)?.name ?? "未分類",
                    rows: entries.map(\.row)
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

    /// 家庭を見つけた方法（返却フロー開始の記録用）
    ///
    /// 検索中かどうかは`filteredEntries`と同じ判定で見分ける
    /// （名前でヒットしたのか、手に持ってきた図書のタイトルでヒットしたのか）。
    /// 組チップ・スクロールの判別はUI層の改修が必要なため、v1では`browse`にまとめる
    private func resolveFindMethod(for row: BorrowerRowDisplay) -> AnalyticsEvent.ReturnFindMethod {
        let query = trimmedSearchText
        guard !query.isEmpty else { return .browse }
        if row.name.localizedStandardContains(query) {
            return .searchName
        }
        let matchesBookTitle =
            borrowerEntries
            .first { $0.row.id == row.id }?
            .bookTitles
            .contains { $0.localizedStandardContains(query) } ?? false
        return matchesBookTitle ? .searchBookTitle : .browse
    }

    // MARK: - Actions

    private func handleSelect(_ row: BorrowerRowDisplay) {
        analytics.track(
            .returnFamilyOpened(
                findMethod: resolveFindMethod(for: row),
                isOverdueFilterActive: isOverdueOnly
            )
        )
        familyStopwatch = FlowStopwatch()
        selectedBorrower = row
    }

    /// 返却完了時：すぐには戻らず、Undoカードの表示中は家庭の画面に留まる
    /// （枠が「借りていません」に変わるのを見せて確認とする＝状態が画面に残る原則）。
    /// 家庭の本がすべて返ったときだけ、カードが消えた後に一覧へ自動で戻る。
    /// まだ貸出が残っていれば留まり続け、2冊目の返却を時間制限なしで行える
    private func handleReturnCompleted(hasRemainingLoans: Bool, wasOverdue: Bool) {
        analytics.track(
            .returnCompleted(elapsedMs: familyStopwatch?.elapsedMs(), wasOverdue: wasOverdue)
        )
        isDismissPendingAfterReturn = !hasRemainingLoans
        undoBorrowerId = selectedBorrower?.id
        idleTicket += 1
        #if os(iOS)
            if let borrower = selectedBorrower,
                let offer = RecapCompletion.offer(
                    child: userModel.familyRepresentative(of: borrower.id),
                    loans: loanModel.getAllLoans(),
                    message: "\(borrower.name)さんの絵本を返却しました")
            {
                // 通常の3秒タイマーを止め、取り消し対象のIDはそのまま使う。
                undoFeedback.dismiss()
                completion = offer
            }
        #endif
    }

    #if os(iOS)
        private func closeReturnRecap() {
            completion = nil
            if isDismissPendingAfterReturn || scenePhase == .background {
                dismissFamilyAndScrollTop()
            } else {
                idleTicket += 1
            }
        }
    #endif

    private func dismissFamily() {
        isDismissPendingAfterReturn = false
        selectedBorrower = nil
    }

    /// 一覧のトップへ戻る（次の親子への画面の引き継ぎ）
    private func dismissFamilyAndScrollTop() {
        dismissFamily()
        scrollToTopTrigger += 1
    }

    /// 返却の取り消し（Undoカードの「元に戻す」）
    ///
    /// 取り消したらその場（家庭の画面）に留まり、枠に本が戻るのを見せる
    private func handleUndoReturn() {
        #if os(iOS)
            completion = nil
        #endif
        isDismissPendingAfterReturn = false
        idleTicket += 1
        guard let loanId = undoFeedback.targetId else { return }
        do {
            try loanModel.undoReturn(loanId: loanId)
            // 完了系のイベントと同じく、成立した操作だけを記録する
            analytics.track(.undoPerformed(flow: .returning))
        } catch {
            alertState = .error("返却の取り消しに失敗しました", message: error.localizedDescription)
        }
    }

    private func refreshData() {
        userModel.refreshUsers()
        loanModel.refreshLoans()
        bookModel.refreshBooks()
        classGroupModel.refreshClassGroups()
    }
}

#Preview {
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

    // 家庭2組と貸出をセットアップ
    let momo = ClassGroup(name: "もも組", ageGroup: AgeGroup.age(4), year: 2026)
    try! mockFactory.classGroupRepository.save(momo)

    let sakura = try! userModel.registerUser(User(name: "いとう さくら", classGroupId: momo.id))
    let yumiko = try! userModel.registerUser(
        User(
            name: "伊藤 由美子", classGroupId: momo.id,
            userType: .guardian(relatedChildId: sakura.id)))
    let haruto = try! userModel.registerUser(User(name: "あおき はると", classGroupId: momo.id))

    let guriToGura = try! bookModel.registerBook(Book(title: "ぐりとぐら", author: "中川李枝子"))
    let daiku = try! bookModel.registerBook(Book(title: "だいくとおにろく", author: "松居直"))
    let aomushi = try! bookModel.registerBook(Book(title: "はらぺこあおむし", author: "エリック・カール"))

    _ = try! loanModel.lendBook(bookId: guriToGura.id, userId: sakura.id)
    _ = try! loanModel.lendBook(bookId: daiku.id, userId: yumiko.id)
    _ = try! loanModel.lendBook(bookId: aomushi.id, userId: haruto.id)

    return ReturnListContainerView()
        .environment(userModel)
        .environment(loanModel)
        .environment(bookModel)
        .environment(classGroupModel)
}
