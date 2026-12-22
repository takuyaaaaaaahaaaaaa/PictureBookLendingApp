#if os(iOS)
    import PictureBookLendingDomain
    import PictureBookLendingModel
    import PictureBookLendingUI
    import SwiftUI

    struct RecapListContainerView: View {
        @Environment(UserModel.self) private var users
        @Environment(LoanModel.self) private var loans
        @Environment(ClassGroupModel.self) private var groups
        @State private var child: User?
        @State private var selectedGroup: UUID?

        var body: some View {
            let sections = Self.sections(
                users: users.users, groups: groups.getAllClassGroups(), loans: loans.getAllLoans())
            NavigationStack {
                BorrowerListView(
                    sections: sections, layoutStyle: .selectionGrid,
                    chipBehavior: .filter(selection: $selectedGroup),
                    emptyStateTitle: "受け取れるまとめがありません",
                    emptyStateDescription: "今年、絵本を1〜100種類借りたお子さまが表示されます。",
                    showsDisclosureIndicator: false,
                    onSelect: { row in child = users.findUserById(row.id) }
                ) {
                    VStack(spacing: 5) {
                        if !sections.isEmpty {
                            Label {
                                Text("今年借りた絵本を、一年の思い出にまとめました。")
                                    .font(.headline)
                            } icon: {
                                Image(systemName: "gift.fill")
                                    .foregroundStyle(.orange)
                            }
                            Text("お子さまの名前を選んで、スマホで受け取ってください。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Label("受け取りは12月31日まで", systemImage: "calendar")
                            .font(.subheadline.weight(.semibold))
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .navigationTitle("今年の絵本まとめ")
                .navigationBarTitleDisplayMode(.inline)
            }
            .sheet(item: $child) { child in
                RecapSharingView(child: child) { self.child = nil }
            }
            .onChange(of: sections.map(\.id)) {
                if let selectedGroup, !sections.contains(where: { $0.id == selectedGroup }) {
                    self.selectedGroup = nil
                }
            }
        }

        static func sections(
            users: [User], groups: [ClassGroup], loans: [Loan], at date: Date = .now
        )
            -> [BorrowerListSection]
        {
            let ids = AnnualRecap.eligibleChildIDs(
                loans: loans, maxBooks: Ticket.maxBooks, at: date)
            let children = users.filter { $0.userType == .child && ids.contains($0.id) }
            let grouped = Dictionary(grouping: children, by: \.classGroupId)
            let order = groups.map(\.id)
            let names = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.name) })
            return (order + grouped.keys.filter { names[$0] == nil }).compactMap { id in
                guard let members = grouped[id] else { return nil }
                let rows = members.sorted { $0.name < $1.name }.map {
                    BorrowerRowDisplay(
                        id: $0.id, name: $0.name, isGuardian: false, isOverdue: false)
                }
                return BorrowerListSection(id: id, title: names[id] ?? "未分類", rows: rows)
            }
        }
    }
#endif
