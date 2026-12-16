import SwiftUI

/// Privacy's face: a short promise and one button into the permission shortcuts.
struct PrivacyHome: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.privacy

    var body: some View {
        SectionPage(page: .privacy) {
            HeroStack(section: section, title: "Manage app access",
                      subtitle: "Review permissions in System Settings or reset access for an individual app.",
                      button: AnyView(BigActionButton(title: "Review permissions") { model.toggleDetails(.privacy) }
                        .accessibilityIdentifier("privacy.review"))) {
                FeatureBullets(bullets: [
                    .init(icon: "camera", title: "Camera & mic", detail: "Check audio and video access."),
                    .init(icon: "location", title: "Location", detail: "See who can use your location."),
                    .init(icon: "arrow.counterclockwise", title: "Reset an app", detail: "Ask again on next use."),
                ])
            } links: {
                EmptyView()
            }
        } details: {
            PrivacyView()
        }
    }
}
