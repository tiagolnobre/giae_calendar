import GiaeCalendarKit
import SwiftUI

/// The colours of the Rails navbar and `public/icon.svg`, so the app icon, the
/// header and the avatar fallback cannot drift apart.
enum GiaeBrand {
    /// `#012a4a`, the navy in `public/icon.svg` and `layouts/application.html.erb`.
    static let navy = Color(red: 1 / 255, green: 0x2a / 255, blue: 0x4a / 255)

    static let background = LinearGradient(
        colors: [navy, navy.opacity(0.92)],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// The navy header, replacing the system navigation bar.
///
/// The Rails layout puts the `GIAE` wordmark on the left and the card balance,
/// notifications and avatar on the right, with the child dropdown in the middle
/// of the nav. Native bars cannot do a left wordmark and a right cluster
/// reliably, and the inline title previously showed the child's name where the
/// wordmark belongs, so the bar is drawn by hand.
struct BrandTopBar<ChildMenuContent: View>: View {
    let balanceText: String?
    let isRefreshing: Bool
    let canRefresh: Bool
    let onRefresh: () -> Void
    /// Only the Calendar tab hosts the settings sheet, so the gear is opt-in.
    let showsSettings: Bool
    let onOpenSettings: () -> Void
    /// A plain closure rather than a `@ViewBuilder` stored property: the wrapper
    /// attribute on a `let` reshapes the memberwise initialiser, which made the
    /// other arguments unreachable at the call site.
    let childMenu: () -> ChildMenuContent

    /// Only the Calendar tab hosts settings, so the gear defaults to hidden.
    init(
        balanceText: String?,
        isRefreshing: Bool,
        canRefresh: Bool,
        onRefresh: @escaping () -> Void,
        showsSettings: Bool = false,
        onOpenSettings: @escaping () -> Void = {},
        @ViewBuilder childMenu: @escaping () -> ChildMenuContent
    ) {
        self.balanceText = balanceText
        self.isRefreshing = isRefreshing
        self.canRefresh = canRefresh
        self.onRefresh = onRefresh
        self.showsSettings = showsSettings
        self.onOpenSettings = onOpenSettings
        self.childMenu = childMenu
    }

    var body: some View {
        HStack(spacing: 12) {
            // letter-spacing: 1 on the SVG's 64 viewBox, in points here.
            Text("GIAE")
                .font(.title3.weight(.heavy))
                .kerning(1.5)
                .accessibilityLabel("GIAE Calendar")

            Spacer(minLength: 8)

            if let balanceText {
                Text(balanceText)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
                    .accessibilityLabel("Card balance \(balanceText)")
            }

            Button(action: onRefresh) {
                if isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(isRefreshing || !canRefresh)
            .accessibilityLabel("Refresh")

            if showsSettings {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }

            childMenu()
                .foregroundStyle(.white)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(GiaeBrand.background)
        .foregroundStyle(.white)
    }
}

/// The child switcher as it appears in the header: photo or initial, the name,
/// and a chevron. `ChildMenu` supplies the menu, including add and remove.
struct ChildSwitcherControl<Content: View>: View {
    let photoData: Data?
    let name: String?
    var size: CGFloat = 28
    @ViewBuilder let menu: () -> Content

    var body: some View {
        HStack(spacing: 8) {
            ChildAvatar(photoData: photoData, name: name, size: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))

            menu()
                .font(.subheadline.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }
}
