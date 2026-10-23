import GiaeCalendarKit
import SwiftUI

/// The calendar screen: header with the child menu and balance, today's menu,
/// the month grid, the legend, and the day sheet.
struct RootView: View {
    @Environment(CalendarViewModel.self) private var viewModel
    @State private var isAddingChild = false
    @State private var isShowingSettings = false

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationStack {
            VStack(spacing: 0) {
                BrandTopBar(
                    balanceText: viewModel.balanceText,
                    isRefreshing: viewModel.isRefreshing,
                    canRefresh: viewModel.selectedChildID != nil,
                    onRefresh: { Task { await viewModel.refresh() } },
                    showsSettings: true,
                    onOpenSettings: { isShowingSettings = true },
                    childMenu: {
                        ChildSwitcherControl(
                            photoData: viewModel.selectedChild?.photoData,
                            name: viewModel.selectedChild?.displayName
                        ) {
                            ChildMenu()
                        }
                    }
                )

                ScrollView {
                VStack(spacing: 16) {
                    if let failed = failureMessage {
                        ErrorBanner(message: failed) {
                            Task { await viewModel.refresh() }
                        }
                    }

                    if !viewModel.warnings.isEmpty {
                        WarningBanner(warnings: viewModel.warnings)
                    }

                    if viewModel.children.isEmpty {
                        NoChildrenCard { isAddingChild = true }
                    } else {
                        // Rails renders `calendars/_refresh_status` here, under
                        // the header, not in a system bar.
                        RefreshStatusView(
                            isRefreshing: viewModel.isRefreshing,
                            lastRefreshText: viewModel.lastRefreshText,
                            lastRefreshedAt: viewModel.lastRefreshedAt
                        )

                        if let todayDetails = todayDetails {
                            TodayMenuCard(details: todayDetails)
                        }

                        MonthCard(
                            title: viewModel.month.title,
                            showsTodayChip: !isCurrentMonth,
                            weeks: viewModel.weeks,
                            isSelectedDay: { viewModel.selectedDay?.id == $0.id },
                            onPreviousMonth: { Task { await viewModel.moveMonth(by: -1) } },
                            onNextMonth: { Task { await viewModel.moveMonth(by: 1) } },
                            onToday: { Task { await viewModel.goToToday() } },
                            onSelectDay: { day in Task { await viewModel.selectDay(day) } }
                        )

                        CalendarLegend()
                    }
                }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                }
                .background(Color(.systemGroupedBackground))
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await viewModel.refresh()
            }
            .sheet(isPresented: $isAddingChild) {
                AddChildView()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(item: Binding<DaySelection?>(
                get: { viewModel.selectedDay.map { DaySelection(date: $0.date) } },
                set: { selection in
                    if selection == nil { viewModel.clearSelection() }
                }
            )) { selection in
                DayDetailSheet(
                    date: selection.date,
                    details: viewModel.selectedDayDetails,
                    ticket: viewModel.selectedDay?.ticket
                )
            }
        }
    }

    private var failureMessage: String? {
        if case .failed(let message) = viewModel.state { return message }
        return nil
    }

    private var isCurrentMonth: Bool {
        viewModel.month == .current()
    }

    /// The Rails view shows today's menus above the grid whenever they exist.
    private var todayDetails: [MealDetail]? {
        viewModel.todayDetails.isEmpty ? nil : viewModel.todayDetails
    }
}

/// Identifies the day sheet's presented selection.
struct DaySelection: Identifiable, Equatable {
    let date: Date
    var id: Date { date }
}
