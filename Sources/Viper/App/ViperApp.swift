import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) { LaunchMetrics.startIfRequested() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    weak var model: AppModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { AppSettings.load().quitOnClose }
    func applicationWillTerminate(_ notification: Notification) { model?.cancelWork() }
    /// Waiting installs and updates are cancelled and in-flight checks unwind; anything already running finishes
    /// and records its outcome before Viper quits. prepareForQuit replies once every operation settles.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        return model.prepareForQuit { sender.reply(toApplicationShouldTerminate: true) } ? .terminateLater : .terminateNow
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, let window = sender.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Viper" }) {
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

@main
struct ViperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        Window("Viper", id: "main") {
            RootView().environmentObject(model)
                .frame(minWidth: 960, minHeight: 680)
                .onAppear {
                    delegate.model = model
                    #if VIPER_UI_TESTING
                    UITestEnvironment.configureWindow()
                    #endif
                }
        }
        .defaultSize(width: 1180, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.page = .settings; showMainWindow() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .appTermination) {
                Button("Quit Viper") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            }
            CommandMenu("Tools") {
                Button("Quick tools…") { showMainWindow(); model.openQuickTools() }.keyboardShortcut("k")
            }
            CommandMenu("Scan") {
                Button("Smart Care Scan") {
                    model.page = .overview
                    model.setDetails(.overview, expanded: false)
                    if !model.macScan.isRunning { model.startSmartCare() }
                    showMainWindow()
                }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Choose Folder…") { showMainWindow(); model.chooseFolder() }.keyboardShortcut("o").disabled(model.scanning)
                Button("Scan Selected Folder") { model.page = .storage; showMainWindow(); model.startScan() }.keyboardShortcut("r").disabled(model.scanning)
                Button("Find Exact Duplicates") { model.page = .storage; showMainWindow(); model.findDuplicates() }.disabled(model.findingDuplicates || model.scanning)
                Button("Cancel Scan") { model.cancelScan() }.disabled(!model.scanning)
            }
        }
        MenuBarExtra(isInserted: Binding(get: { model.settings.showMenuBar }, set: { value in
            if model.settings.showMenuBar != value { model.settings.showMenuBar = value }
        })) {
            ViperMenu().environmentObject(model)
        } label: {
            Label("Viper", systemImage: "v.circle")
        }
        .menuBarExtraStyle(.window)
    }
    private func showMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSApplication.shared.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Viper" })?.makeKeyAndOrderFront(nil)
    }
}

struct ViperMenu: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 9) {
                ViperMark().frame(width: 18, height: 18)
                Text(model.menuStatusLabel).font(.control).lineLimit(1)
                Spacer(minLength: 4)
                Button { show(.settings) } label: { Image(systemName: "gearshape") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).accessibilityLabel("Settings")
            }
            if let capacity = model.capacity {
                BigFigure(value: bytes(capacity.availableBytes), caption: "free of \(bytes(capacity.totalBytes))", size: 34)
                    .padding(.vertical, 4)
            }
            Button {
                if !model.macScan.isRunning { model.startSmartCare() }
                model.setDetails(.overview, expanded: false)
                show(.overview)
            } label: {
                Label(model.macScan.isRunning ? "View scan progress" : "Smart Care scan", systemImage: "arrow.up")
            }
            .buttonStyle(ViperButtonStyle())
            VStack(spacing: 0) {
                shortcut("Open Viper", .overview)
                GlowDivider()
                shortcut("Free up memory", .memory)
                GlowDivider()
                shortcut(model.openUpdateCount > 0 ? "Updates (\(model.openUpdateCount))" : "Updates", .updates)
            }
            .padding(.horizontal, 14).background(TileSurface(radius: PageMetrics.cardRadius))
            Button("Quit Viper") { NSApplication.shared.terminate(nil) }
                .buttonStyle(ViperButtonStyle(.secondary, compact: true)).keyboardShortcut("q")
        }
        .font(.copy).padding(18).frame(width: 308)
        .background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
        .onAppear { model.refreshCapacity() }
    }

    private func shortcut(_ title: String, _ page: Page) -> some View {
        Button { show(page) } label: {
            HStack(spacing: 10) {
                Image(systemName: page.navigationSymbol).frame(width: 18).foregroundStyle(Palette.muted)
                Text(title).font(.control)
                Spacer()
                RowChevron()
            }
            .frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func show(_ page: Page) {
        model.page = page
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            NavigationRail()
            workspace
                .id(model.page)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Palette.canvas)
                .clipShape(RoundedRectangle(cornerRadius: PageMetrics.windowRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PageMetrics.windowRadius, style: .continuous)
                    .strokeBorder(Palette.edge, lineWidth: 1).allowsHitTesting(false))
                .padding([.top, .bottom, .trailing], PageMetrics.windowInset)
        }
        .font(.copy)
        .background(Palette.paper)
        .ignoresSafeArea(.container, edges: .top)
        .background(QuickLookSupport().frame(width: 0, height: 0))
        // Disk space changes outside Viper, so re-read it at natural moments instead of polling.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshCapacity() }
        .onChange(of: model.page) { model.refreshCapacity() }
        .onChange(of: model.maintenanceBusy) { if !model.maintenanceBusy { model.refreshCapacity() } }
        .onChange(of: model.installing) { if !model.installing { model.refreshCapacity() } }
        .foregroundStyle(Palette.ink)
        .tint(Palette.blue)
        .preferredColorScheme(.dark)
        .alert("Viper", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .sheet(isPresented: $model.showingQuickTools) { QuickToolsSheet().environmentObject(model) }
        .sheet(isPresented: Binding(get: { model.showingChangeConsent }, set: { if !$0 { model.resolveChangeConsent(allowed: false) } })) {
            ChangeConsentSheet().environmentObject(model)
        }
    }

    @ViewBuilder private var workspace: some View {
        switch model.page {
        case .overview: SmartCareView()
        case .leftovers: CleanupHome()
        case .memory: SpeedHome()
        case .uninstaller: PageContainer { UninstallerView() }
        case .updates: UpdatesHome()
        case .discover: PageContainer { DiscoverView() }
        case .storage: FilesHome()
        case .privacy: PrivacyHome()
        case .system: HealthHome()
        case .settings: PageContainer { SettingsView() }
        }
    }
}
