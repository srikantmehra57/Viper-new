import AppKit
import SwiftUI
import ViperCore

struct PrivacyCategory: Identifiable {
    let name: String
    let icon: String
    let detail: String
    let destination: String
    var id: String { name }

    static let all: [Self] = [
        .init(name: "Camera", icon: "camera", detail: "Which apps can use your camera.", destination: "com.apple.preference.security?Privacy_Camera"),
        .init(name: "Microphone", icon: "mic", detail: "Which apps can listen through your microphone.", destination: "com.apple.preference.security?Privacy_Microphone"),
        .init(name: "Location Services", icon: "location", detail: "Which apps can use your location.", destination: "com.apple.preference.security?Privacy_LocationServices"),
        .init(name: "Screen & System Audio Recording", icon: "rectangle.dashed.badge.record", detail: "Access to record your screen and system audio.", destination: "com.apple.preference.security?Privacy_ScreenCapture"),
        .init(name: "Accessibility", icon: "accessibility", detail: "Apps that can control parts of your Mac.", destination: "com.apple.preference.security?Privacy_Accessibility"),
        .init(name: "Input Monitoring", icon: "keyboard", detail: "Apps that can monitor keyboard and other input.", destination: "com.apple.preference.security?Privacy_ListenEvent"),
        .init(name: "Full Disk Access", icon: "internaldrive", detail: "Access to protected files and app data.", destination: "com.apple.preference.security?Privacy_AllFiles"),
        .init(name: "Files & Folders", icon: "folder", detail: "Access to locations such as Documents and Downloads.", destination: "com.apple.preference.security?Privacy_FilesAndFolders"),
        .init(name: "Automation", icon: "gearshape.2", detail: "Apps that can ask other apps to perform actions.", destination: "com.apple.preference.security?Privacy_Automation"),
        .init(name: "Notifications", icon: "bell", detail: "Banners, sounds, and notification previews.", destination: "com.apple.Notifications-Settings.extension"),
        .init(name: "Contacts", icon: "person.crop.rectangle", detail: "Access to your address book.", destination: "com.apple.preference.security?Privacy_Contacts"),
        .init(name: "Calendars", icon: "calendar", detail: "Access to your calendar events.", destination: "com.apple.preference.security?Privacy_Calendars"),
        .init(name: "Reminders", icon: "checklist", detail: "Access to your lists and reminders.", destination: "com.apple.preference.security?Privacy_Reminders"),
        .init(name: "Photos", icon: "photo", detail: "Access to your photo library.", destination: "com.apple.preference.security?Privacy_Photos"),
        .init(name: "Bluetooth", icon: "antenna.radiowaves.left.and.right", detail: "Apps that communicate with Bluetooth devices.", destination: "com.apple.preference.security?Privacy_Bluetooth"),
        .init(name: "All Privacy Settings", icon: "hand.raised", detail: "More categories available on your macOS version.", destination: "com.apple.preference.security")
    ]
}

struct PrivacyView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""

    private var shown: [PrivacyCategory] {
        PrivacyCategory.all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        PageHeading("App permissions", subtitle: "Open a permission in System Settings or clear an app’s previous decisions.")
        PermissionResetCard()
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader("Permissions in System Settings", detail: "\(PrivacyCategory.all.count)") {
                SearchField(placeholder: "Find a permission", text: $search).frame(width: 220)
            }
            if shown.isEmpty {
                EmptyPanel(icon: "magnifyingglass", title: "No matching permission", detail: "Try a different name, or clear your search to see all shortcuts.")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(shown) { category in PrivacyTile(category: category) }
                }
            }
            Footnote(text: "If a shortcut opens the general page, choose the category in Privacy & Security. Names and categories vary by macOS version.")
        }
    }
}

/// One permission shortcut: glyph, name, a line of context, and an arrow that lights on hover.
private struct PrivacyTile: View {
    @EnvironmentObject private var model: AppModel
    let category: PrivacyCategory
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { model.openSettings(category.destination) } label: {
            HStack(spacing: 12) {
                RowGlyph(symbol: category.icon, size: 36, tint: hovering ? Palette.blue : nil)
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.name).font(.rowTitle).lineLimit(2)
                    Text(category.detail).font(.captionText).foregroundStyle(Palette.muted).lineLimit(2)
                }
                Spacer(minLength: 6)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? Palette.ink : Palette.faint)
            }
            .padding(.horizontal, 16).frame(minHeight: 86)
            .background(TileSurface(highlighted: hovering, radius: PageMetrics.cardRadius))
            .contentShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .modifier(FocusHalo(kind: .rounded(PageMetrics.cardRadius)))
        .accessibilityLabel("Open \(category.name) settings")
    }
}

private struct PermissionResetCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var pending: InstalledApplication?
    private var apps: [InstalledApplication] {
        (model.inventory?.applications ?? []).filter { !$0.isSystem && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier
            && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader("Reset an app’s permissions") {
                SearchField(placeholder: "Find an app", text: $search).frame(width: 220)
            }
            if model.resettingPermissions {
                HStack(spacing: 10) {
                    ScanPulse()
                    Text("Resetting permissions… Wait for the result before making another change.").font(.copy).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 4)
                .accessibilityIdentifier("privacy.resetting")
            }
            if model.inventoryLoading {
                HStack(spacing: 10) {
                    ScanPulse()
                    Text("Reading application folders…").font(.copy).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 4).padding(.vertical, 6)
            } else if apps.isEmpty {
                EmptyPanel(icon: "app.dashed", title: search.isEmpty ? "No eligible apps" : "No matching apps",
                           detail: model.inventoryMessage ?? "Only third-party apps with a bundle identifier can be reset.")
            } else {
                ListCard {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(apps) { app in
                                ResetRow {
                                    AppIconView(path: app.url.path, size: 28)
                                    RowText(title: app.name, subtitle: app.bundleIdentifier)
                                    Spacer()
                                    Button("Reset…") { pending = app }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                                        .accessibilityLabel("Reset permissions for \(app.name)")
                                        .disabled(model.operations.blocker(for: .permissionReset) != nil)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }
            }
            Footnote(text: "Resetting clears every privacy decision for the app — camera, microphone, files, screen recording, and more. macOS asks again the next time the app needs access.")
        }
        .task { if model.inventory == nil { model.loadApplications(includeCommandLineTools: false) } }
        .confirmationDialog("Reset \(pending?.name ?? "")’s permissions?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Reset permissions", role: .destructive) { if let app = pending { model.resetPermissions(for: app) }; pending = nil }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("All access \(pending?.name ?? "this app") was given or denied is cleared. Quit the app first; it may need to ask for access again to keep working.")
        }
    }
}

private struct ResetRow<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 12) { content }
            .listRow(hovering: hovering, inset: 56)
            .onHover { hovering = $0 }
    }
}
