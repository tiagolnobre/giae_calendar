import GiaeCalendarKit
import SwiftUI

/// Child switcher, mirroring the Rails navbar dropdown, plus the add/remove
/// actions behind the child menu.
struct ChildMenu: View {
    @Environment(CalendarViewModel.self) private var viewModel
    @State private var isAddingChild = false
    @State private var childToRemove: ChildSummary?

    var body: some View {
        ChildSwitcherMenu(
            children: viewModel.children,
            selectedChildID: viewModel.selectedChildID,
            onSelect: { id in await viewModel.selectChild(id) }
        ) {
            if !viewModel.children.isEmpty {
                Divider()
            }

            Button {
                isAddingChild = true
            } label: {
                Label("Add child", systemImage: "plus")
            }

            if let selected = viewModel.selectedChild {
                Button(role: .destructive) {
                    childToRemove = selected
                } label: {
                    Label("Remove \(selected.displayName)", systemImage: "trash")
                }
            }
        }
        .sheet(isPresented: $isAddingChild) {
            AddChildView()
        }
        .confirmationDialog(
            "Remove \(childToRemove?.displayName ?? "child")?",
            isPresented: Binding(
                get: { childToRemove != nil },
                set: { if !$0 { childToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                guard let child = childToRemove else { return }
                Task {
                    try? await viewModel.removeChild(child.id)
                    childToRemove = nil
                }
            }
            Button("Cancel", role: .cancel) { childToRemove = nil }
        } message: {
            Text("The saved GIAE card number and PIN, plus the tickets and menus already downloaded, are deleted from this device.")
        }
    }
}

/// The child list itself, with no add/remove actions, so any screen can offer the
/// same switcher. `avaliacoes/index.html.erb` has no child management of its
/// own — it inherits it from the nav bar — so the Evaluations tab uses this
/// bare form and the Calendar tab layers the actions on top.
struct ChildSwitcherMenu<Extra: View>: View {
    let children: [ChildSummary]
    let selectedChildID: UUID?
    let onSelect: @MainActor (UUID) async -> Void
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        Menu {
            ForEach(children) { child in
                Button {
                    Task { await onSelect(child.id) }
                } label: {
                    if child.id == selectedChildID {
                        Label(child.displayName, systemImage: "checkmark")
                    } else {
                        Text(child.displayName)
                    }
                }
            }

            if !children.isEmpty {
                extra()
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
    }

    private var selectedName: String {
        children.first { $0.id == selectedChildID }?.displayName ?? "Menu"
    }
}

struct AddChildView: View {
    @Environment(CalendarViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var username = ""
    @State private var pin = ""
    @State private var schoolCode = GiaeCredentials.defaultSchoolCode
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var isPINRevealed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Child") {
                    TextField("Name (optional)", text: $name)
                        .textContentType(.name)
                }

                Section {
                    // GIAE's own form uses a plain text field here, and the value
                    // can be letters as well as the usual 9 digits. It is an
                    // identifier, so autocapitalisation and autocorrect have to
                    // be off or iOS will silently rewrite what was typed.
                    TextField("GIAE username", text: $username)
                        .textContentType(.username)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Group {
                            if isPINRevealed {
                                TextField("PIN", text: $pin)
                            } else {
                                SecureField("PIN", text: $pin)
                            }
                        }
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button {
                            isPINRevealed.toggle()
                        } label: {
                            Image(systemName: isPINRevealed ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(isPINRevealed ? "Hide PIN" : "Show PIN")
                    }
                    TextField("School code", text: $schoolCode)
                        .keyboardType(.numberPad)
                } header: {
                    Text("GIAE access")
                } footer: {
                    Text("The username is usually the child's 9-digit card number. The username and PIN are stored in the iOS Keychain, never in the app database.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add child")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(username.isEmpty || pin.isEmpty || isSaving)
                }
            }
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await viewModel.addChild(
                    displayName: name.trimmingCharacters(in: .whitespaces),
                    credentials: GiaeCredentials(
                        username: username.trimmingCharacters(in: .whitespaces),
                        password: pin,
                        schoolCode: schoolCode.trimmingCharacters(in: .whitespaces)
                    )
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }
}

struct NoChildrenCard: View {
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No children yet")
                .font(.headline)
            Text("Add a child with their GIAE username to see the school menu.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Add child", action: onAdd)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct ErrorBanner: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .font(.footnote)
                Button("Try again", action: onRetry)
                    .font(.caption.weight(.semibold))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct WarningBanner: View {
    let warnings: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(warnings, id: \.self) { warning in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(warning)
                        .font(.caption)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The child's GIAE photo, falling back to their initial.
///
/// Rails shows a blue circle with `nome_utilizador.first.upcase` when
/// `photo_data` is blank, and hides the whole thing when the name is unknown —
/// which only happens before the first refresh populates `fetch_info`.
struct ChildAvatar: View {
    let photoData: Data?
    var name: String?
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let photoData, let image = UIImage(data: photoData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let initial {
                Text(initial)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Color(red: 0.11, green: 0.35, blue: 0.65))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.90, green: 0.93, blue: 0.99))
            } else {
                // No name and no photo: nothing meaningful to show.
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var initial: String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = trimmed.first else { return nil }
        return String(first).uppercased()
    }
}
