import GiaeCalendarKit
import SwiftUI

/// Appearance and refresh settings, behind a gear in the header.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.Keys.theme) private var themeRaw = ThemePreference.system.rawValue
    @AppStorage(AppSettings.Keys.nightlyRefreshEnabled) private var nightlyEnabled = true
    @AppStorage(AppSettings.Keys.nightlyRefreshMinutes) private var nightlyMinutes =
        AppSettings.defaultNightlyMinutes

    /// `AppStorage` holds the raw value because it cannot store an enum, so the
    /// picker is bound through a `Binding` that converts on the way out.
    private var themeBinding: Binding<ThemePreference> {
        Binding(
            get: { ThemePreference(rawValue: themeRaw) ?? .system },
            set: { themeRaw = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Theme", selection: themeBinding) {
                        ForEach(ThemePreference.allCases) { option in
                            Label(option.title, systemImage: option.symbolName)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("System follows the iPhone's Light or Dark setting.")
                }

                Section {
                    Toggle("Refresh every night", isOn: $nightlyEnabled)
                    if nightlyEnabled {
                        DatePicker(
                            "At",
                            selection: minuteBinding,
                            displayedComponents: .hourAndMinute
                        )
                    }
                } header: {
                    Text("Nightly refresh")
                } footer: {
                    // Stating the limitation here rather than letting the user
                    // discover it on a day the data is stale.
                    Text(
                        nightlyEnabled
                            ? "iOS decides when background refreshes actually run, so the app may refresh later than this or skip it. The app also refreshes on its own as soon as you open it after this time, so what you see is never staler than your last visit."
                            : "The app only refreshes when you pull to refresh or tap the refresh button."
                    )
                }

                Section {
                    LabeledContent("GIAE server", value: GiaeCredentials.defaultLoginURL.host ?? "aemgn.giae.pt")
                } footer: {
                    Text("Menus and balances are read from the school's GIAE account. Credentials stay in the iOS Keychain.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// `DatePicker` needs a `Date`, but the setting is stored as minutes from
    /// midnight so it cannot be reinterpreted after a timezone change.
    private var minuteBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: nightlyMinutes / 60,
                    minute: nightlyMinutes % 60,
                    second: 0,
                    of: Date()
                ) ?? Date()
            },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                nightlyMinutes = (parts.hour ?? 21) * 60 + (parts.minute ?? 0)
                // Changing the time has to take effect immediately, not at the
                // next launch.
                BackgroundRefresher.scheduleNext()
            }
        )
    }
}
