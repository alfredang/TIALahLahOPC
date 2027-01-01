import SwiftUI
import SwiftData

/// Which tab is showing and which More page is open. Home reads it to jump to a tab.
@Observable
final class AppNavigator {
    /// The five bottom tabs.
    enum Section: String, CaseIterable, Identifiable {
        case company, workforce, project, schedules, workflows, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .company: return "Company"
            case .workforce: return "Workforce"
            case .project: return "Project"
            case .schedules: return "Routines"
            case .workflows: return "Workflows"
            case .settings: return "Settings"
            }
        }
        var symbol: String {
            switch self {
            case .company: return "building.2.fill"
            case .workforce: return "person.3.fill"
            case .project: return "folder.fill"
            case .schedules: return "calendar"
            case .workflows: return "arrow.triangle.branch"
            case .settings: return "gearshape.fill"
            }
        }
        var pages: [Tab] {
            switch self {
            // The calendar is the CEO's own diary, so it sits with CEO Update, before CEO Notes as on the Mac (spec section 72).
            case .company: return [.profile, .updates, .schedule, .notes]
            case .workforce: return [.everyone, .humans, .agents, .teams, .chart]
            case .project: return [.projects, .tasks, .work]
            case .schedules: return [.jobs]
            case .workflows: return [.workflows, .executions]
            case .settings: return [.settings]
            }
        }
    }

    /// A page. Each belongs to one section and is one choice in that section's bar.
    enum Tab: Hashable, CaseIterable {
        case profile, updates, notes, everyone, humans, agents, teams, chart, projects, tasks, work, jobs, schedule, workflows, executions, settings
        var section: Section { Section.allCases.first { $0.pages.contains(self) } ?? .company }
        var title: String {
            switch self {
            case .profile: return "Company Profile"
            case .updates: return "CEO Update"
            case .notes: return "CEO Notes"
            case .everyone: return "All"
            case .humans: return "Human"
            case .agents: return "Agents"
            case .teams: return "Teams"
            case .chart: return "Org chart"
            case .projects: return "Projects"
            case .tasks: return "Tasks"
            case .work: return "Work"
            case .workflows: return "Workflows"
            case .executions: return "Executions"
            case .jobs: return "Scheduled Jobs"
            case .schedule: return "CEO Calendar"
            case .settings: return "Settings"
            }
        }
    }

    /// The pages that used to be tabs. They open from the More menu on Workforce and Projects.
    enum More: String, Identifiable, CaseIterable {
        case archive, settings, feedback, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .archive: return "Archive"
            case .settings: return "Settings"
            case .feedback: return "Feedback"
            case .about: return "About"
            }
        }
        var symbol: String {
            switch self {
            case .archive: return "archivebox"
            case .settings: return "gearshape"
            case .feedback: return "bubble.left.and.bubble.right"
            case .about: return "info.circle"
            }
        }
    }

    /// The page that is showing. The app opens on CEO Update: the numbers, the reminders and what the agents report.
    var tab = Tab.updates { didSet { remembered[tab.section] = tab } }
    var more: More?
    /// The page each section was last on.
    private var remembered: [Section: Tab] = [.company: .updates]

    func page(of section: Section) -> Tab { tab.section == section ? tab : remembered[section] ?? section.pages[0] }
    var section: Section {
        get { tab.section }
        set { if newValue != tab.section { tab = page(of: newValue) } }
    }
}

/// The top-bar menu that opens Archive, Feedback and About.
struct AppMoreMenu: View {
    @Environment(AppNavigator.self) private var navigator: AppNavigator?

    var body: some View {
        Menu {
            // Settings is a tab of its own.
            ForEach(AppNavigator.More.allCases.filter { $0 != .settings }) { page in
                Button { navigator?.more = page } label: { Label(page.title, systemImage: page.symbol) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("app.more")
    }
}

/// Root navigation: six bottom tabs (Company, Workforce, Project, Schedules, Workflows, Settings), each with its
/// pages in a bar at the top. The app opens on Company ▸ CEO Update.
struct MainTabView: View {
    @State private var navigator = AppNavigator()
    /// The sections opened so far. A section is built when first opened and then kept, so its place is not lost.
    @State private var opened: Set<AppNavigator.Section> = []
    /// True while the keyboard is up: the bar gives its room to the page.
    @State private var typing = false
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) private var scenePhase
    /// The CEO looks at CEO Update: the alerts and reminders from the agents are seen (spec section 73).
    private var seesUpdate: Bool {
        navigator.tab == .updates && navigator.more == nil && scenePhase == .active && !AppLock.shared.locked
    }
    private var short: Bool { heightClass == .compact }

    // Settings ▸ Appearance. Changing the accent rebuilds the tab content (`.id`) so every
    // view re-reads `Theme.accent`; the selected tab survives because it lives out here.
    @AppStorage(AccentTheme.storageKey) private var accentRaw = AccentTheme.ember.rawValue
    @AppStorage(AppearanceChoice.storageKey) private var appearanceRaw = AppearanceChoice.light.rawValue

    @Environment(\.modelContext) private var context

    /// Active dated items — watched so the notification schedule follows every change
    /// (capture bar, edits, iCloud sync from the Mac), not just launch and foreground.
    @Query(filter: #Predicate<PlannerItem> { !$0.isArchived && $0.date != nil })
    private var datedItems: [PlannerItem]

    private var scheduleFingerprint: Int {
        var hasher = Hasher()
        for item in datedItems {
            hasher.combine(item.id)
            hasher.combine(item.date)
            hasher.combine(item.title)
            hasher.combine(item.kindRaw)
            hasher.combine(item.assignedTo)
        }
        return hasher.finalize()
    }

    init() {
        #if DEBUG
        // Screenshot/test helper: `-openTasks` (etc.) jumps straight to a tab or a More page at launch.
        let arguments = CommandLine.arguments
        let navigator = AppNavigator()
        if arguments.contains("-openProjects") {
            navigator.tab = .projects
        } else if ["-openPlanner", "-openTasks", "-openUpdates", "-openAppointments", "-openUpcoming"].contains(where: arguments.contains) {
            navigator.tab = .tasks
        } else if arguments.contains("-openCalendar") || arguments.contains("-openSchedule") {
            navigator.tab = .schedule
        }
        // The older names of the Workforce areas, still used by the tests.
        for (flag, page) in [("-workforceTeam", AppNavigator.Tab.everyone), ("-workforceWork", .work), ("-workforceRuns", .executions), ("-workforceSetup", .settings), ("-workforceHome", .updates)] where arguments.contains(flag) {
            navigator.tab = page
        }
        // `-openPage agents` (or any other page's name) opens that page.
        if let index = arguments.firstIndex(of: "-openPage"), index + 1 < arguments.count,
           let page = AppNavigator.Tab.allCases.first(where: { "\($0)" == arguments[index + 1] }) {
            navigator.tab = page
        }
        if arguments.contains("-openSettings") || arguments.contains("-openAppearance") {
            navigator.more = .settings
        } else if arguments.contains("-openAbout") {
            navigator.more = .about
        } else if arguments.contains("-openArchive") {
            navigator.more = .archive
        } else if arguments.contains("-openFeedback") {
            navigator.more = .feedback
        }
        _navigator = State(initialValue: navigator)
        #endif
    }

    private func turn(landscape: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscape : .portrait))
    }

    var body: some View {
        @Bindable var navigator = navigator
        // Six sections are one more than the system tab bar shows on an iPhone, so the bar is the app's own.
        VStack(spacing: 0) {
            ZStack {
                ForEach(AppNavigator.Section.allCases.filter { opened.contains($0) || $0 == navigator.section }) { section in
                    let showing = section == navigator.section
                    AppSectionView(section: section)
                        .opacity(showing ? 1 : 0)
                        .allowsHitTesting(showing)
                        .accessibilityHidden(!showing)
                }
            }
            if !typing {
                Divider()
                HStack(spacing: 0) {
                    ForEach(AppNavigator.Section.allCases) { section in
                        let showing = section == navigator.section
                        Button { navigator.section = section } label: {
                            // On its side a phone is short: the icon and the name share one line.
                            let layout = short ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 3))
                            layout {
                                Image(systemName: section.symbol).font(.system(size: short ? 14 : 19, weight: .medium)).frame(height: short ? 18 : 24)
                                Text(section.title).font(.system(size: short ? 11 : 10, weight: showing ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(showing ? Theme.accent : Theme.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.top, short ? 6 : 7).padding(.bottom, short ? 2 : 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(section.title)
                        .accessibilityAddTraits(showing ? [.isSelected] : [])
                        .accessibilityIdentifier("tab.\(section.rawValue)")
                    }
                }
                .frame(maxWidth: short ? 760 : 640)
                .frame(maxWidth: .infinity)
                .background(Theme.card)
            }
        }
        .background(Theme.card.ignoresSafeArea())
        .onChange(of: navigator.section, initial: true) { _, section in opened.insert(section) }
        // The org chart is wide, so a phone turns on its side for it and back when the page is left.
        .onChange(of: navigator.tab, initial: true) { old, new in
            if new == .chart { turn(landscape: true) } else if old == .chart { turn(landscape: false) }
        }
        .onChange(of: seesUpdate, initial: true) { _, sees in AgentAlerts.shared.watch(sees) }
        .onReceive(NotificationCenter.default.publisher(for: .agentAlertOpened)) { _ in
            navigator.more = nil
            navigator.tab = .updates
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .id(accentRaw)
        .environment(navigator)
        .sheet(item: $navigator.more) { page in
            Group {
                switch page {
                case .archive: ArchiveView()
                case .settings:
                    NavigationStack {
                        RemindersSettingsView()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done") { navigator.more = nil }
                                }
                            }
                    }
                case .feedback: FeedbackView()
                case .about: AboutView()
                }
            }
            .tint(Theme.accent)
        }
        .tint(Theme.accent)
        .preferredColorScheme((AppearanceChoice(rawValue: appearanceRaw) ?? .light).colorScheme)
        .task(id: scheduleFingerprint) {
            // Debounce: a burst of changes (a sync import) re-arms once, after it settles.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await ReminderScheduler.rescheduleAll(context: context)
        }
    }
}

#Preview {
    MainTabView()
        .modelContainer(for: PlannerItem.self, inMemory: true)
}
