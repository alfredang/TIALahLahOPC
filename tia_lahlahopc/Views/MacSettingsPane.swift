import SwiftUI
import SwiftData
import ServiceManagement

/// App settings, reachable from BOTH the sidebar (at the bottom) and the standard
/// macOS Settings window (Planner ▸ Settings…, ⌘,). One view so they never diverge.
struct MacSettingsPane: View {
    @Environment(\.modelContext) private var context
    /// Count from the last backfill run, so the button reports what it did.
    @State private var backfilled: Int?
    @AppStorage("terminalAgent") private var terminalAgentRaw = TerminalAgent.claude.rawValue
    @AppStorage("hermesPanelVisible") private var hermesVisible = true
    /// Off by default — the agent archives instead of deleting, and cannot delete lists.
    @AppStorage(HermesBridge.allowsAgentDeletionKey) private var allowsAgentDeletion = false
    /// Whose queue the smart views show (shared with the iPhone app's key).
    @AppStorage("ownerName") private var ownerName = "Alfred"

    @AppStorage(AppearanceMode.storageKey) private var appearanceModeRaw = AppearanceMode.light.rawValue
    @AppStorage(WeekStart.storageKey) private var weekStartRaw = WeekStart.defaultValue.rawValue

    @AppStorage(WhatsAppReminders.enabledKey) private var remindersEnabled = false
    @AppStorage(WhatsAppReminders.phoneKey) private var reminderPhone = WhatsAppReminders.defaultPhone
    @AppStorage(WhatsAppReminders.deliveryKey) private var deliveryRaw = WhatsAppDelivery.automatic.rawValue
    @AppStorage(WhatsAppReminders.skipEmptyKey) private var skipEmptyDays = false
    @AppStorage(ReminderSlot.today.timeKey) private var todayMinutes = ReminderSlot.today.defaultMinutes
    @AppStorage(ReminderSlot.tomorrow.timeKey) private var tomorrowMinutes = ReminderSlot.tomorrow.defaultMinutes
    @AppStorage(WhatsAppReminders.followUpEnabledKey) private var followUpEnabled = true
    @AppStorage(WhatsAppReminders.followUpMinutesKey) private var followUpMinutes = WhatsAppReminders.defaultFollowUpMinutes
    @ObservedObject private var reminders = WhatsAppReminders.shared
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?
    /// Read from `pmset` in `.task`, never here: see `PowerSettings`.
    @State private var power = PowerSettings.Status()
    @State private var lidSleepError: String?

    @Environment(Workforce.self) private var workforce
    @State private var showingConsent = false
    @AppStorage(MacCommands.keepRunningKey) private var keepsRunning = true
    @AppStorage(TodayAlerts.leadKey) private var alertLead = TodayAlerts.defaultLead.rawValue
    @State private var alertsRefused = false
    @State private var savingBackup = false
    @State private var openingBackup = false
    @State private var backupFile: WFTeamFile?
    @State private var pendingBackup: (backup: PlannerBackup, adds: PlannerBackup.Restored)?
    @State private var backupNote = ""

    /// The tabs of Company Setting (spec section 65). The one last opened stays open until the app is closed.
    /// What new agents run on has a page of its own, AI Providers.
    enum Tab: String, CaseIterable {
        case agents = "Agents", credentials = "Credentials", general = "General", data = "Data", about = "About"
        #if DEBUG
        /// `-debugSettingsTab General` for pictures.
        static var last = UserDefaults.standard.string(forKey: "debugSettingsTab").flatMap(Tab.init) ?? .agents
        #else
        static var last = Tab.agents
        #endif
    }
    @State private var tab = Tab.last

    var body: some View {
        VStack(spacing: 0) {
            tabs
            Group {
                switch tab {
                case .agents: Form { agentsSection; WFDefaultsSection(); WFResignedSection(); safetySection; webhookSection; WFA2ASection(); terminalSection }
                case .credentials: Form { CompanySystemsSection(); CompanyCredentialsSection(); CredentialPlacesSection() }
                case .general: Form { appearanceSection; meSection; alertSection; whatsAppSection; startupSection }
                case .data: Form { WFTeamFileSection(); backupSection; CalendarSyncSection(); maintenanceSection; morePagesSection }
                case .about: Form { UpdatesSection(); aboutSection }
                }
            }
            .formStyle(.llWide)
        }
        .llPage("Company Setting")
        .task { power = await PowerSettings.status() }
    }

    /// A tab with something to do has a dot: a new version.
    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { item in
                let on = item == tab
                let update = item == .about && SelfUpdate.shared.hasNew
                let todo = update
                Button { tab = item; Tab.last = item } label: {
                    HStack(spacing: 6) {
                        Text(item.rawValue).font(.ll(size: 13.5, weight: .semibold)).foregroundStyle(on ? LL.ink : LL.muted)
                        if todo { Circle().fill(LL.ember).frame(width: 7, height: 7).accessibilityLabel(update ? "a new version is available" : "not connected yet") }
                    }
                    .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 9)
                    .overlay(alignment: .bottom) { if on { Capsule().fill(LL.ember).frame(height: 2.5).padding(.horizontal, 10) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("settings.tab.\(item.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .bottom) { Rectangle().fill(LL.hairline).frame(height: 1) }
        .padding(.bottom, 14)
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            LLRow("Theme") { LLSegmented(options: AppearanceMode.allCases.map { ($0.rawValue, $0.title) }, selection: $appearanceModeRaw) }
            .onChange(of: appearanceModeRaw) { AppearanceController.shared.apply() }
            LLRow("Week starts on") {
                Picker("Week starts on", selection: $weekStartRaw) {
                    ForEach(WeekStart.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }
            note("LahLah OPC starts in this theme; System follows the Mac's appearance. The switch in the top bar, and View ▸ Toggle Light / Dark Mode (⇧⌘D), set it too.")
        }
    }

    private var meSection: some View {
        Section("Me") {
            LLField("My name") { TextField("My name", text: $ownerName, prompt: Text("Your name")) }
            Text("Used by the smart views (All tasks, Pinned tasks, Today): they show only your own work — items assigned to this name, plus anything unassigned. Items assigned to someone else appear in their list instead.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var maintenanceSection: some View {
        Section("Maintenance") {
            // Fetch straight from the context rather than trusting @Query: this pane is
            // presented from two different scenes and a missing container would silently
            // yield an empty list (and a permanently disabled button).
            Button("Fix Assignees from Lists") {
                let items = (try? context.fetch(
                    FetchDescriptor<PlannerItem>(
                        predicate: #Predicate { !$0.isArchived }))) ?? []
                backfilled = AssigneeBackfill.apply(to: items)
            }
            Text(backfilled.map { "Assigned \($0) item\($0 == 1 ? "" : "s") to their list owners." }
                 ?? "Items captured inside someone's list before the assistant filled in “Assign to” have no assignee, so they never show up in that person's queue. This fills the blank ones from the list they're in; names you typed yourself are never overwritten.")
                .font(.ll(.caption))
                .foregroundStyle(backfilled != nil ? .green : Theme.secondaryText)
        }
    }

    private var safetySection: some View {
        Section("Agent safety") {
            Toggle("Allow agent to delete", isOn: $allowsAgentDeletion)
            Text(allowsAgentDeletion
                 ? "The agent can permanently delete items and lists. Deleting a list orphans the items inside it."
                 : "The agent cannot delete anything. “Delete” archives the item instead (restore it from Archive), and deleting a list is refused. Recommended.")
                .font(.ll(.caption))
                .foregroundStyle(allowsAgentDeletion ? .orange : Theme.secondaryText)
        }
    }

    private var terminalSection: some View {
        Section("Agent terminal panel") {
            Toggle("Keep the AI assistant open (off collapses it to a rail at the edge)", isOn: $hermesVisible)
            LLRow("Agent in front at launch") {
                Picker("Agent in front at launch", selection: $terminalAgentRaw) {
                    ForEach(TerminalAgent.allCases) { agent in
                        Text(agent.title).tag(agent.rawValue)
                    }
                }
            }
            // A choice saved when the panel also offered other agents becomes Claude Code.
            .onAppear { terminalAgentRaw = TerminalAgent.saved(terminalAgentRaw).rawValue }
            Text("The agent CLI must be on your PATH (e.g. ~/.local/bin). Only one agent runs at a time: the one in front starts at launch, and selecting another tab stops it and resumes the chosen agent. Each tab has New Session and History buttons. Claude Code runs the latest Sonnet, Codex the latest Terra. Pages open in their own window. Shortcut: ⌥⌘T toggles the panel; drag its divider to resize.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var morePagesSection: some View {
        Section("More pages") {
            pageLink(.pages, "Every document in the planner: trainer profiles, client project pages, staff and agents")
            pageLink(.logs, "Reports the agents write while they work: checks, scans and monitors")
        }
    }

    private func pageLink(_ page: SidebarItem, _ about: String) -> some View {
        Button { MacCommands.shared.page = page } label: {
            HStack(spacing: 10) {
                LLIcon(page.icon).foregroundStyle(LL.ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(page.title).foregroundStyle(LL.ink)
                    Text(about).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                LLIcon("chevron-right", size: 13).foregroundStyle(LL.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.page.\(page.rawValue)")
    }

    private var aboutSection: some View {
        Section("About") {
            Text("TIA LahLah OPC. \(MacRootView.versionLabel). Tertiary Infotech Academy's own edition of LahLah OPC, for this Mac.")
            note("AI answers can be wrong: check anything important.")
            pageLink(.about, "The version, and who made this app")
            pageLink(.feedback, "Tell us what to improve")
        }
    }

    // MARK: - Workforce

    private var agentsSection: some View {
        @Bindable var store = workforce.store
        return Section("Agents on this Mac") {
            Toggle("Run agents on this Mac", isOn: $store.settings.runsAgentsHere)
            note("With this on, this Mac works the board's cards and fires schedules while LahLah OPC is running.")
            Toggle("Keep running when the window is closed", isOn: $keepsRunning)
            Text(keepsRunning
                 ? "Agents, schedules, reminders and webhooks go on, and LahLah OPC stays in the menu bar. Quit it there or with ⌘Q."
                 : "Closing the window quits LahLah OPC: agents, schedules, reminders and webhooks stop until you open it again.")
                .font(.ll(.caption))
                .foregroundStyle(keepsRunning ? Theme.secondaryText : .orange)
            Toggle("Agents on a subscription may use the shell and edit files", isOn: $store.settings.claudeCodeFullAccess)
            note("For agents on Claude Code and Codex. Off, they can read files and the web, delegate and use their connectors. On, they can also run commands and change files on this Mac without asking.")
            Toggle("Agents learn from their work", isOn: $store.settings.agentsLearn)
            note("After a longer task, or when you correct an agent, it looks back once: it saves what you want to its memory, and turns a way of working that will be needed again into a skill. Each look back is one more run of its model, at most \(WorkforceEngine.reviewsPerDay) a day for each agent. You can read, change and lock what it learned on the Skills page.")
            Toggle("Keep agents' instructions in step with their Claude Code files", isOn: $store.settings.mirrorsRoster)
                .onChange(of: store.settings.mirrorsRoster) { if store.settings.mirrorsRoster { WorkforceMacSupport.shared.refreshInstructions() } }
            note("For agents that came from ~/.claude/agents, so your iPhone and iPad have their instructions too. It never adds, moves or removes anyone: only you change the org chart.")
            LLRow("Coordinator") { WFCoordinatorPicker() }
            note("The coordinator gets new work in Hub & Spoke and sorts new cards in Kanban.")
            WFReviewToggle()
            WFConsentRow { showingConsent = true }
            if !store.syncNote.isEmpty { Text(store.syncNote).font(.ll(.caption)).foregroundStyle(.orange) }
        }
        .sheet(isPresented: $showingConsent) { WFConsentSheet() }
    }

    private var webhookSection: some View {
        @Bindable var store = workforce.store
        return Section("Incoming webhooks") {
            Toggle("Let programs on this Mac give agents work", isOn: $store.settings.webhookListenerOn)
            LLField("Port") { TextField("Port", value: $store.settings.webhookPort, format: .number.grouping(.never)).frame(width: 120) }
            switch WorkforceMacSupport.shared.listener {
            case .off: EmptyView()
            case .starting: note("Starting…")
            case .on where !store.settings.webhookListenerOn: EmptyView()
            case .on(let port): Text("Listening on http://127.0.0.1:\(String(port))").font(.ll(.caption)).foregroundStyle(.green).textSelection(.enabled)
            case .failed(let why): Text(why).font(.ll(.caption)).foregroundStyle(.orange)
            }
            note("Listens on this Mac only. Each webhook is set up in an agent's editor and has a secret of its own. To receive calls from the internet, put a tunnel in front of it.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
    }

    // MARK: - Alerts before appointments

    private var alertSection: some View {
        Section("Reminders") {
            LLRow("Before my appointments") {
                Picker("Before my appointments", selection: $alertLead) {
                    ForEach(TodayAlerts.Lead.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }
            .onChange(of: alertLead) {
                Task {
                    let allowed = alertLead == TodayAlerts.Lead.off.rawValue ? true : await ReminderScheduler.requestAuthorization()
                    alertsRefused = !allowed
                    await ReminderScheduler.rescheduleAll(context: context)
                }
            }
            if alertsRefused {
                Text("macOS is not letting LahLah OPC show notifications. Allow them in System Settings ▸ Notifications.").font(.ll(.caption)).foregroundStyle(.orange)
            }
            note("A notification before each of your own appointments. The iPhone has its own setting.")
        }
    }

    // MARK: - Planner backup

    private var backupSection: some View {
        Section("Planner backup") {
            Button("Save a backup…") {
                do {
                    backupFile = WFTeamFile(data: try PlannerBackup(context: context).data())
                    savingBackup = true
                } catch { backupNote = "The backup could not be made: \(error.localizedDescription)" }
            }
            .fileExporter(isPresented: $savingBackup, document: backupFile, contentType: .json,
                          defaultFilename: "LahLah OPC planner \(Date().formatted(.iso8601.year().month().day()))") { result in
                if case .failure(let error) = result { backupNote = error.localizedDescription } else { backupNote = "Backup saved." }
            }
            Button("Restore from a backup…") { openingBackup = true }
                .fileImporter(isPresented: $openingBackup, allowedContentTypes: [.json], onCompletion: readBackup)
                .confirmationDialog("Add what is missing from this backup?", isPresented: Binding(get: { pendingBackup != nil }, set: { if !$0 { pendingBackup = nil } }), titleVisibility: .visible) {
                    Button("Add") { restoreBackup() }
                } message: {
                    if let pending = pendingBackup {
                        Text("From \(pending.backup.savedAt.formatted(date: .long, time: .shortened)): \(pending.adds.items) items and \(pending.adds.lists) lists are not in the planner and are added, on all your Apple devices. That includes any you have deleted since. \(pending.adds.alreadyThere) items are already there and stay as they are.")
                    }
                }
            if !backupNote.isEmpty { note(backupNote) }
            note("Tasks, appointments, pages, goals, CEO notes and lists, archived ones included, in one file. The file is not encrypted. Restoring only adds what is missing: it never changes or deletes anything.")
        }
    }

    private func readBackup(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let backup = try PlannerBackup(data: Data(contentsOf: url)), adds = try backup.missing(in: context)
            if adds.items + adds.lists == 0 { backupNote = "Everything in that backup is already in the planner." } else { pendingBackup = (backup, adds) }
        } catch { backupNote = error.localizedDescription }
    }

    private func restoreBackup() {
        guard let pending = pendingBackup else { return }
        pendingBackup = nil
        do {
            let done = try pending.backup.restore(into: context)
            backupNote = "Added \(done.items) items and \(done.lists) lists."
        } catch { backupNote = "Nothing was added: \(error.localizedDescription)" }
    }

    // MARK: - Startup and power

    private var startupSection: some View {
        Section("Startup and power") {
            Toggle("Open LahLah OPC at login", isOn: $opensAtLogin)
                .onChange(of: opensAtLogin) { setOpensAtLogin(opensAtLogin) }
            if let loginItemError {
                Text(loginItemError).font(.ll(.caption)).foregroundStyle(.orange)
            }
            Toggle("Keep running with the lid closed", isOn: Binding(
                get: { power.sleepDisabled },
                set: { setKeepsAwake($0) }))
            if let lidSleepError, !lidSleepError.isEmpty {
                Text(lidSleepError).font(.ll(.caption)).foregroundStyle(.orange)
            }
            Toggle("Power the Mac on every morning (06:55)", isOn: Binding(
                get: { power.powerOnScheduled },
                set: { on in
                    lidSleepError = PowerSettings.setPowerOnScheduled(on)
                    refreshPower()
                }))
            Text("If the Mac was shut down overnight it starts itself at 06:55, so the 07:03 brief and 07:30 Morning Updates still run (macOS asks for your password). LahLah OPC opens at login and keeps running after its window is closed.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
            Text("Keeps reminders and the agent working when the MacBook lid is shut. This stops the whole Mac from sleeping (macOS asks for your password to change it) — it stays warm and drains the battery when unplugged, so don't leave it on in a bag.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func setKeepsAwake(_ on: Bool) {
        lidSleepError = PowerSettings.setSleepDisabled(on)
        refreshPower()
    }

    /// Shows what actually happened (the password prompt may have been cancelled).
    private func refreshPower() {
        Task { power = await PowerSettings.status() }
    }

    // MARK: - WhatsApp reminders

    private var whatsAppSection: some View {
        Section("WhatsApp reminders") {
            Toggle("Send daily appointment reminders", isOn: $remindersEnabled)
                .onChange(of: remindersEnabled) {
                    reminders.enabledDidChange(justEnabled: remindersEnabled)
                }
            LLField("WhatsApp number") { TextField("WhatsApp number", text: $reminderPhone, prompt: Text("Country code + number, e.g. 6591234567")) }
            LLRow("Today's appointments at") { DatePicker("Today's appointments at", selection: timeBinding($todayMinutes, slot: .today), displayedComponents: .hourAndMinute) }
            LLRow("Tomorrow's appointments at") { DatePicker("Tomorrow's appointments at", selection: timeBinding($tomorrowMinutes, slot: .tomorrow), displayedComponents: .hourAndMinute) }
            Toggle("Alert me about critical and overdue items", isOn: $followUpEnabled)
                .onChange(of: followUpEnabled) { reminders.enabledDidChange() }
            LLRow("First alert each day at") { DatePicker("First alert each day at", selection: minutesBinding($followUpMinutes), displayedComponents: .hourAndMinute) }
            LLRow("Send via") {
                Picker("Send via", selection: $deliveryRaw) {
                    ForEach(WhatsAppDelivery.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }
            Toggle("Skip days with no appointments", isOn: $skipEmptyDays)
            HStack {
                Button("Send Today's Now") { Task { await reminders.send(.today) } }
                Button("Send Tomorrow's Now") { Task { await reminders.send(.tomorrow) } }
                Button("Send Alert Now") { Task { await reminders.sendFollowUps() } }
                if reminders.isSending { ProgressView().controlSize(.small) }
            }
            .disabled(reminders.isSending)
            if !reminders.lastStatus.isEmpty {
                Text(reminders.lastStatus)
                    .font(.ll(.caption))
                    .foregroundStyle(reminders.lastStatus.contains("failed") ? .orange : .green)
                    .textSelection(.enabled)
            }
            Text("The alert lists Critical tasks and overdue tasks and goals at that time each day, then anything new until 10 pm. Sent automatically, it goes to Telegram if WhatsApp is not connected.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
            Text(deliveryRaw == WhatsAppDelivery.automatic.rawValue
                 ? "Sent by LahLah OPC itself, over the link you make on the Channels page. LahLah OPC must be running at the scheduled time (it can sit in the background); a reminder missed while the Mac slept is sent on wake if it's less than 4 hours late."
                 : "Opens WhatsApp with the reminder already typed — press Send. Needs no setup, but someone has to be at the Mac. LahLah OPC must be running at the scheduled time.")
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    /// Bridges a minutes-after-midnight setting to a DatePicker's Date.
    private func timeBinding(_ minutes: Binding<Int>, slot: ReminderSlot) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date())
                    .addingTimeInterval(TimeInterval(minutes.wrappedValue * 60))
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                reminders.timeDidChange(slot)
            })
    }

    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date())
                    .addingTimeInterval(TimeInterval(minutes.wrappedValue * 60))
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemError = nil
        } catch {
            loginItemError = "Couldn't change the login item: \(error.localizedDescription)"
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

#Preview {
    MacSettingsPane()
        .environment(Workforce.shared)
        .frame(width: 420, height: 300)
}

/// Company ▸ AI Providers (spec section 65): what new agents run on, on a page of its own.
struct MacAIProvidersPage: View {
    var body: some View {
        MacAIModels()
            .formStyle(.llWide)
            .llPage("AI Providers")
            .task { await MacSubscriptions.shared.check() }
    }
}
