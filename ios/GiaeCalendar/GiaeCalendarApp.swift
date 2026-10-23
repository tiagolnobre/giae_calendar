import GiaeCalendarKit
import SwiftData
import SwiftUI

/// Wires the object graph once and hands it to the views.
///
/// The store and the child directory deliberately share one `ModelContext`: a
/// child row's `lastRefreshedAt` is written by the sync engine and read by the
/// header, and duplicating that field would let the two drift.
@MainActor
struct AppEnvironment {
    let modelContainer: ModelContainer
    let viewModel: CalendarViewModel
    let evaluationsViewModel: EvaluationsViewModel
    let credentialStore: any CredentialStore
    private let childDirectory: SwiftDataChildDirectory

    init(inMemory: Bool = false) throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        let container = try ModelContainer(
            for: StoredChild.self,
            StoredMealTicket.self,
            StoredMealDetail.self,
            StoredSaldoRecord.self,
            StoredNotification.self,
            StoredSchoolYear.self,
            StoredEvaluationType.self,
            StoredSubject.self,
            StoredEvaluation.self,
            StoredFinalEvaluation.self,
            configurations: configuration
        )
        self.modelContainer = container

        let context = container.mainContext
        let store = SwiftDataMealStore(context: context)
        let directory = SwiftDataChildDirectory(context: context)
        self.childDirectory = directory
        self.credentialStore = KeychainCredentialStore()

        self.viewModel = CalendarViewModel(
            store: store,
            directory: directory,
            credentials: KeychainCredentialStore()
        )

        self.evaluationsViewModel = EvaluationsViewModel(
            store: SwiftDataEvaluationStore(context: context),
            directory: directory,
            credentials: KeychainCredentialStore()
        )
    }
}

@main
struct GiaeCalendarApp: App {
    @State private var environment: AppEnvironment?
    @State private var startupError: String?
    @AppStorage(AppSettings.Keys.theme) private var themeRaw = ThemePreference.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // `BGTaskScheduler.register` has to run before launch completes, which a
        // `.task` modifier is too late for.
        BackgroundRefresher.register()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let environment {
                    AppTabs()
                        .environment(environment.viewModel)
                        .environment(environment.evaluationsViewModel)
                        .modelContainer(environment.modelContainer)
                        .preferredColorScheme(colorScheme)
                } else if let startupError {
                    StartupFailureView(message: startupError)
                } else {
                    ProgressView("Loading...")
                }
            }
            .task {
                if environment == nil, startupError == nil {
                    do {
                        environment = try AppEnvironment()
                    } catch {
                        startupError = error.localizedDescription
                    }
                }
                await environment?.viewModel.load()
                // The container exists now, so the background task has something
                // to refresh with.
                if let environment {
                    BackgroundRefresher.setHandler {
                        await environment.viewModel.refreshAllChildren() > 0
                    }
                }
                BackgroundRefresher.scheduleNext()
                // The reliable half of the nightly refresh: catch up now if the
                // scheduled time passed while the app was not running.
                await environment?.viewModel.refreshOverdueChildren()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, let environment else { return }
                Task {
                    await environment.viewModel.refreshOverdueChildren()
                }
            }
        }
    }

    private var colorScheme: ColorScheme? {
        switch ThemePreference(rawValue: themeRaw) ?? .system {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct StartupFailureView: View {
    let message: String

    var body: some View {
        ContentUnavailableView(
            "Could not open the database",
            systemImage: "externaldrive.badge.exclamationmark",
            description: Text(message)
        )
    }
}
