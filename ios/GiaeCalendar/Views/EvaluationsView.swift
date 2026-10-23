import GiaeCalendarKit
import SwiftUI

/// Port of `avaliacoes/index.html.erb`.
///
/// The page is a table of subjects against evaluation periods. A `LazyVGrid`
/// cannot do that — the row and column counts are only known at runtime and
/// both axes can be long — so it is a horizontally scrolling stack of rows with
/// a pinned subject column, which is also how the Rails table behaves once the
/// periods outgrow the viewport.
struct EvaluationsView: View {
    @Environment(EvaluationsViewModel.self) private var viewModel
    @Environment(CalendarViewModel.self) private var calendarViewModel

    private let subjectColumnWidth: CGFloat = 96
    private let cellWidth: CGFloat = 52

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BrandTopBar(
                    balanceText: nil,
                    isRefreshing: viewModel.isRefreshing,
                    canRefresh: viewModel.selectedChild != nil,
                    onRefresh: { Task { await viewModel.refresh() } },
                    childMenu: {
                        ChildSwitcherControl(
                            photoData: viewModel.selectedChild?.photoData,
                            name: viewModel.selectedChild?.displayName
                        ) {
                            // Selecting here goes through the calendar view
                            // model, which owns the child selection. `AppTabs`
                            // watches it and loads these grades, so there is only
                            // one switcher state. `avaliacoes/index.html.erb`
                            // has no child management of its own, so this bare
                            // switcher has no add/remove.
                            ChildSwitcherMenu(
                                children: viewModel.children,
                                selectedChildID: viewModel.childID,
                                onSelect: { id in await calendarViewModel.selectChild(id) }
                            ) { EmptyView() }
                        }
                    }
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let message = viewModel.errorMessage {
                            ErrorBanner(message: message) {}
                        }

                        if let label = viewModel.schoolYearLabel {
                            schoolYearHeader(label)
                        }

                        if let overview = viewModel.overview, viewModel.hasData {
                            gradesTable(overview)
                            finalEvaluationCard(overview)
                        } else if !viewModel.isRefreshing {
                            emptyState
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                }
                .background(Color(.systemGroupedBackground))
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Pieces

    private func schoolYearHeader(_ label: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("School Year")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
            if viewModel.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("No evaluation data available.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                Task { await viewModel.refresh() }
            } label: {
                Label("Fetch Evaluations", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isRefreshing || viewModel.selectedChild == nil)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func gradesTable(_ overview: EvaluationsOverview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow(overview.columns)
            Divider()
            ForEach(Array(overview.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Divider() }
                dataRow(row, columns: overview.columns)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color(.separator), lineWidth: 0.5)
        )
    }

    private func headerRow(_ columns: [EvaluationColumn]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                Text("Subject")
                    .font(.caption2.weight(.semibold))
                    .frame(width: subjectColumnWidth, alignment: .leading)
                    .padding(.horizontal, 8)

                ForEach(columns) { column in
                    Text(column.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .frame(width: cellWidth)
                        .help(column.description ?? "")
                }
            }
            .padding(.vertical, 8)
        }
        .background(Color(.tertiarySystemGroupedBackground))
    }

    private func dataRow(_ row: EvaluationRow, columns: [EvaluationColumn]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                Text(row.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .frame(width: subjectColumnWidth, alignment: .leading)
                    .padding(.horizontal, 8)
                    .help(row.longTitle)

                ForEach(columns) { column in
                    cell(for: row.marks[column.id])
                        .frame(width: cellWidth)
                }
            }
            .padding(.vertical, 6)
        }
    }

    /// Rails shows the grade when there is one, otherwise the sub-test
    /// description, otherwise an em dash.
    @ViewBuilder
    private func cell(for mark: EvaluationMark?) -> some View {
        if let grade = mark?.grade, !grade.trimmingCharacters(in: .whitespaces).isEmpty {
            Text(grade)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(GradeStyle(grade: grade).fill)
                .foregroundStyle(GradeStyle(grade: grade).ink)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if let description = mark?.itemDescription,
                  !description.trimmingCharacters(in: .whitespaces).isEmpty {
            Text(description)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        } else {
            Text("—")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func finalEvaluationCard(_ overview: EvaluationsOverview) -> some View {
        if !overview.finalEvaluations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Final Evaluation")
                    .font(.subheadline.weight(.semibold))

                ForEach(overview.finalEvaluations) { final in
                    VStack(alignment: .leading, spacing: 4) {
                        if let rfa = final.endOfYearDescription, !rfa.isEmpty {
                            labeledLine("End of Year Result", value: rfa, isPositive: final.isEndOfYearPositive)
                        }
                        if let rfc = final.endOfCycleDescription, !rfc.isEmpty {
                            labeledLine("End of Cycle Result", value: rfc, isPositive: final.isEndOfCyclePositive)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func labeledLine(_ label: String, value: String, isPositive: Bool?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(label):")
                .font(.footnote.weight(.medium))
            Text(value)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if isPositive == true {
                Text("Positive")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.green)
            }
            Spacer()
        }
    }
}

extension GradeStyle {
    var fill: Color {
        switch self {
        case .veryPositive: Color(red: 0.867, green: 0.949, blue: 0.867)
        case .positive: Color(red: 0.867, green: 0.914, blue: 0.976)
        case .satisfactory: Color(red: 0.996, green: 0.965, blue: 0.804)
        case .insufficient, .notSatisfactory: Color(red: 0.996, green: 0.867, blue: 0.867)
        case .other: Color(red: 0.933, green: 0.933, blue: 0.933)
        }
    }

    var ink: Color {
        switch self {
        case .veryPositive: Color(red: 0.145, green: 0.392, blue: 0.145)
        case .positive: Color(red: 0.145, green: 0.310, blue: 0.596)
        case .satisfactory: Color(red: 0.706, green: 0.51, blue: 0.086)
        case .insufficient, .notSatisfactory: Color(red: 0.702, green: 0.11, blue: 0.11)
        case .other: Color(red: 0.263, green: 0.267, blue: 0.278)
        }
    }
}
