# TIA LahLah OPC for Mac (`tia_lahlahopc/project.yml`, target and scheme `TIALahLahOPC`)

**Two Mac apps since 27 Dec 2026.** This one, **TIA LahLah OPC**, is the company's own app for the owner's Mac.
**Never publish it**: no GitHub release, no download link. Learners get **LahLah OPC**, the training edition: the
same app as on Windows, from `alfredang/lahlahopc_windows` (`npm run dist:mac`, bundle id
`com.tertiaryinfotech.lahlahopc`, its own data). Its DMG is the `LahLah-OPC.dmg` on this repo's latest release, because
learners already have that link. A new Workforce feature in the training edition is added here too.

Renamed from Planner to LahLah Plan, then to LahLah OPC (One Person Company), Dec 2026. Only display names changed: the bundle id (LahLah Voice and
iCloud key on it), the `planner://` scheme, the `Application Support/Planner` workspace, the
`planner` helper script and the `Planner id:` calendar marker stay, or agents and sync break.

Desktop edition, a Developer ID–signed, notarized DMG that is only installed locally. Same data as the iPhone app via SwiftData + CloudKit. The iPhone app's
notes are in `../PlannerApp/CLAUDE.md`.

## What this app is for

Planner is the owner's business operating system, not just a to-do list. It should help them
**set goals and strategise the business to reach higher revenue and ROI, and manage all their
projects (in-house and client) and their clients**, in one place, with visuals and HTML content,
and with agents doing the legwork. Judge every feature by whether it makes one of those easier, and
make the app as useful to the owner as possible.

- **Revenue and ROI are the point.** Goals, strategy and advice should say what they do for revenue
  or return, so the owner can weigh them.
- **Show it, don't just list it.** Status, progress and plans should be visuals and rendered HTML
  pages wherever those read better than a list.
- **Goals lead.** Goals say what matters. Work, advice and agent proposals should say which goal
  they serve, and it should be easy to see whether a goal is moving.
- **Strategy lives here.** Goals and Ideas get researched pages; reports, reviews and decisions
  should end in something the owner can act on or file, not just read.
- **Clients and projects come first, in-house ones included.** The owner should see at a glance, for any client or project:
  where it stands, who it's waiting on, the next date, what's missing and what happened so far.
- **Chase what slips.** Tell the owner on their phone when something is critical or overdue, so
  they can follow up without opening the app.
- **Tell the truth about status.** Never show an unconfirmed outcome as a result. "Not on file" is
  a valid state, and a blank colour beats a guessed one.
- **The sidebar should match how the owner thinks.** One client can be in several project types
  (WSQ, IBF, SWDA ATO, IBF ATO, TPQA, PEI), and the owner's folders on disk are the reference.
- **Agents do the work; the owner decides.** Agents never delete, send or submit on their own
  judgement. Anything an agent can do should be possible through the bridge, not by editing data.

Direction, in rough priority. These are proposals, so confirm scope with the owner first, and
remember that a SwiftData change needs the CloudKit steps under Gotchas:

1. A client as one record across project types. Today agents fake this with copied lists named
   `<CLIENT> (<TYPE>)`, which duplicates pages and splits to-dos.
2. Native project boards and timelines per project type (agents currently render these as HTML
   pages), with status, waiting-on and next date as real fields.
3. A home view that answers "what needs me today?" across goals, clients and deadlines.
4. Links from goals to the clients and projects that serve them, with visible progress.

Keep client names and other private business facts out of this repo: it's public. They belong in
the workspace `memory/` folder.

## Project layout and code sharing

- XcodeGen: `project.yml` is the source of truth; `PlannerApp.xcodeproj/` is generated and
  gitignored. Run `xcodegen generate` after adding/removing files or changing settings.
- The Mac target compiles `tia_lahlahopc/` **plus** all of `PlannerApp/Models`,
  `PlannerApp/Services`, `PlannerApp/Theme`, `PlannerApp/Workforce`, `PlannerApp/Assets.xcassets`, and eight
  hand-listed iOS views (`ItemRow`, `FollowUpActionsView`, `AddItemView`, `ListsManagerView`,
  `ArchiveView`, `FeedbackView`, `AboutView`, `RemindersSettingsView`).
  - Any new file in those shared folders must build on macOS too (guard with `#if os(iOS)`).
  - Sharing another iOS view means adding it to the sources in `tia_lahlahopc/project.yml`.
- `PRODUCT_NAME: TIA LahLah OPC` → the app is `TIA LahLah OPC.app`, binary `Contents/MacOS/TIA LahLah OPC`
  (`PRODUCT_MODULE_NAME` stays `Planner`).
- Look: LahLah family tokens in `Views/LahLahStyle.swift` (`LL`, matching LahLah Video's
  `tokens.css`); accent is ember.
  Type is Inter (`tia_lahlahopc/Fonts`, OFL) through `Font.ll` in `PlannerApp/Theme/AppFont.swift`;
  use it, not `.font(.caption)`, in views the Mac compiles (it is the system font on iPhone).
  Buttons and switches: `llButton()`, `LLSegmented`. Icons: `swift scripts/icon/make_icon.swift`.
- Bundle id `com.tertiaryinfotech.plannerapp` (same as iOS), team `GU9WTSTX9M`, macOS 14+.
- Mac overrides `CURRENT_PROJECT_VERSION` (currently "82") and `MARKETING_VERSION` ("4.7")
  separately from the iOS base values.
- SwiftTerm is pinned `exactVersion: 1.11.2` — 1.12+ needs the Xcode Metal toolchain. Don't bump.

## Architecture

- `App/PlannerMacApp.swift` — `@main`; schema `[PlannerItem, PlannerList, AgentReport,
  ReportReply]`, `cloudKitDatabase: .automatic`, local/in-memory fallback. Starts
  `UpdatesSync` + `AppointmentAgent`; app delegate applies appearance and calls
  `HermesBridge.prepareWorkspace()`. Closing the window does not quit.
- **The interface is LahLah OPC's** (owner's request, 27 Dec 2026): same sidebar order, names, icons and colours. Change both apps
  together. `Views/LahLahNav.swift` holds the rows, buttons and Lucide icons (`LLIcon("bot")` = `Assets.xcassets/Icons/ll-bot`;
  licence in `LUCIDE-LICENSE.txt`). The sidebar is a `List` for its keyboard and drag support, with the system highlight off
  (`PlainListSelection`); each `LLNavRow` draws its own. A grouped `Form` ignores `listRowBackground` on the Mac.
- `Views/MacRootView.swift` — `NavigationSplitView`; sidebar sections in this order: Company (Company profile, Updates, Goals,
  Ideas), Workforce (Human with the Human Workforce and Trainers list trees and the team's human groups; Agent with the staff
  agents and the agent groups; both fold, `sidebar.humanFolded`/`agentFolded`; Org chart; Work), Plugins (Connectors, Skills), Schedules (`SidebarItem.schedules`:
  Scheduled jobs, Appointments, Today, To-Do, Calendar, Pinned, Archive), Projects (the Projects list's sub-lists one level up;
  the folder itself has no row, its own items show in To-Do/Pages), My Lists (every other list tree), More (Pages, Logs,
  Hermes Agent = `HermesDesktop.open`, Feedback, About), then Settings and the version, fixed at the bottom. The app opens on
  Calendar. Roots with their own place: `projectsRoot` / `workforceRoots` (matched by name; data unchanged).
  The "Digital Workforce" list (`agentsRoot`) has no row, its sub-lists show under Agent; keep the list, scripts use its name. Each section's
  drag-to-reorder maps its indices back onto the full outline (`moveRows`). `SidebarItem` keeps `.scheduled`/`.todos` for
  `-debugSidebar` only.
- `Views/WFMembersView.swift` (Human and Agent pages, groups) and `Views/WFJobsView.swift` (every agent's jobs; the other tab is
  `MacSchedulePane`) follow the shared spec, `docs/WORKFORCE-SPEC.md` section 15.
- Updates vs Logs: `ReportPresentation.isUpdate` (shared) keeps only the briefs and weekly updates in
  Updates (Morning Brief, Business Brief, Weekly Business Strategy Summary, Weekly Project Update,
  Weekly HR Brief, Weekly AI News Update, matched by file name then title); everything else is Logs.
  `MacUpdatesPane(feed:)` draws both. The Mac also lists Mac-only pages from
  `<workspace>/people/updates/index.json` (Weekly HR Brief; personal data), which `UpdatesSync` never
  reads, so they never reach iCloud or the iPhone.
- Panes: `MacPlannerPane` (items + capture bar; on Goals and Ideas the items area is
  `MacResearchPagesView`: one tab per item, the selected one's page rendered in the pane through an
  embedded `AgentBrowser`, so Reply boxes work and links open in the page window), `MacCalendarPane`, `MacUpdatesPane`,
  `MacSchedulePane` (workforce LaunchAgents `com.alfred.workforce.*`, Hermes/OpenClaw cron),
  `MacSettingsPane` (Settings scene, ⌘,: AI subscriptions, AI models with keys and the default model, appearance, agents on this Mac,
  webhooks, team file, reminders, planner backup, then what only this Mac has; the shared sections are in `WorkforceSetupViews.swift`), `MacAgentProfileView`/`MacAgentChatView`/
  `DigitalWorkforceArtifactView`.
- `Views/MacTerminalPanel.swift` — right-hand agent panel (⌥⌘T, `hermesPanelVisible`):
  styled like LahLah Video's AI panel, a segmented switch over `TerminalAgent` = claude / codex (front one in
  `terminalAgent` AppStorage, default Claude Code; Hermes and OpenClaw left the panel in 4.2, and
  a saved `hermes`/`openclaw` choice reads as Claude Code through `TerminalAgent.saved`). **One agent runs at a time:** `startSelected()` at launch starts
  the front one; `selectTerminal` stops the active agent and starts the chosen one. Claude Code and Codex are chats
  (`PanelChatView`, `Services/PanelChat` runs `claude -p` / `codex exec --json` once per message
  and resumes by session id; parsing and arguments in `PanelChatStream`, tested by
  `scripts/test-panel-chat.swift`; chats saved in `<workspace>/chats/`; access Full / Ask only,
  default Full). A header button gives them their terminal view instead
  (`panelChatTerminalView`). Each agent's first start
  after Planner launches is a new session (no `--continue`/`resume`); returning to it later in the same run resumes it. Default models:
  Claude Code `sonnet`, Codex `gpt-6.1-terra` (`TerminalAgent.claudeModel` / `codexModel`); the chat's
  model menu can change them, the terminal view always uses them. The panel has no browser: `MacBrowserPanel.swift`
  is the separate page window (`PageWindow`, `AgentBrowser.shared`) where reports
  (`<workspace>/reports/`), item pages and `planner://browse` open, with working Reply boxes;
  web links clicked in a terminal open in the default browser.
- Workforce (Work, Org chart, Connectors, Skills and Company profile are the shared `WorkforceHomeView(area)`; module notes in `../PlannerApp/CLAUDE.md`). Mac-only screens, ported from the training edition:
  `Views/WFLiveTeamView.swift` (Work ▸ Live team: figures from `WFRobotView.swift`, flying notes, answer, activity),
  `Views/WFFlowView.swift` (who gave which task to whom, and each answer going back to the one who asked),
  `Views/WFHistoryView.swift` (Work ▸ History: the runs, with their flow), `Views/WFCompanyViews.swift` (Company, Connectors, Skills) and
  `Views/WFOrgBuilderView.swift` (drag to build the chart, + to add or draw a line, connector chips). Their rules are in the
  shared, tested `PlannerApp/Workforce/WorkforceLive.swift`. The chart must fill its scroll area (`minWidth`/`minHeight`):
  SwiftUI centres a smaller one by shifting the scroll view, and clicks and drops then miss the boxes. People from the staff
  list cannot be dragged while the roster mirror is on, because the mirror sets their manager again.
  `Services/WorkforceMac.swift`
  adds the Mac-only parts, started from the WindowGroup `.task` (so only once the main window
  shows, like the other services): `WFClaudeCodeRunner` (runner `claude-code`: `claude -p` with a
  per-run MCP endpoint on loopback for the agent's tools; read-only unless the agent has full
  access), `WFCodexRunner` (runner `codex`: `codex exec --json` on the ChatGPT subscription; read-only runs use
  `--ignore-user-config`, so the owner's Codex plugins, some of which click and type, stay out; tokens go in the environment,
  never in the arguments), `WFLoopbackServer` + incoming webhooks (`POST /hooks/<id>` on 127.0.0.1 with a Bearer
  secret → 202, anything else 404), and `WFClaudeAgentImportView` (import `~/.claude/agents`).
  **Roster mirror** (`WorkforceMacSupport.mirrorRoster`, at start and every 15 min, switch
  `mirrorsRoster` in Settings ▸ Agents on this Mac, default on; loading a sample company over a team switches it off): `Services/WorkforceRosterReader.swift` reads
  the staff agents (`AgentRoster.staffIDs`, reporting lines from COMPANY.md) and the HR roster
  `<workspace>/human-workforce.json`, and the shared `WorkforceDoc.mirror`
  (`../PlannerApp/Workforce/WorkforceRoster.swift`) adds them to the team, which iCloud carries to the
  iPhone and iPad. This is the one place staff data leaves the Mac: only name, job title, department,
  kind of employment and manager, into the owner's own iCloud key-value store. Agents carry a copy of
  their file (`claudeProfile`: instructions, tools, skills, model) so other devices can show it. What
  was added is remembered in UserDefaults `workforce.mirrorSeen`, so a removed member stays removed.
  Never runs on demo data, except `-seedSampleData -workforceMirror` (DEBUG), which mirrors the real
  roster into the in-memory team for a look and sends nothing. A summary with no names:
  compile `AgentRoster.swift` + `WorkforceRosterReader.swift` with the shared Workforce files and a
  `HermesBridge.workspaceURL` stub.
- **Hermes Agent's connectors** (owner's request, 27 Dec 2026): `Services/HermesConnectors.swift` lends the connectors Hermes has
  switched on (Google Workspace and its MCP servers) to every AI agent, in team runs on any runner and in the staff agents'
  chats (`~/DigitalWorkforce/bin/chat-agent.py` reads `TIA_MCP_CONFIG`). Logins stay in Hermes: `Resources/hermes-connectors.py`
  runs on Hermes' own Python (`hermes --print-runtime-command`) and speaks JSON lines. Never print or copy Hermes' secrets.
  In the team file such a connector is only `hermes://<name>`; each run gets its own loopback address and token. What Hermes
  asks approval for, and any MCP tool not marked read-only, waits up to 10 minutes for the owner in `Views/HermesAskView.swift`; no answer
  means no. A server with more than 60 tools is offered as `find_tools` and `use_tool`. The helper stops after 10 idle minutes; the
  list is read once a day or with Connectors ▸ Read again. UserDefaults `hermes.connectorsSeen` keeps removed ones removed.
  Checks: `-debugHermesAsk YES` (the window), `-seedSampleData -workforceSelfTest <file> -hermesTest YES` (live, refuses every write).
- `Services/HermesBridge.swift` — agent ⇄ SwiftData bridge in the workspace
  `~/Library/Application Support/Planner/Hermes/`: `planner-state.json` snapshot (rewritten
  on every data change), `AGENTS.md` (+ `CLAUDE.md` = `@AGENTS.md`), `planner-log.txt`,
  `memory/`, and the Hermes skill `~/.hermes/skills/productivity/planner-app/SKILL.md`
  (panel runs `hermes chat -s planner-app`). Verbs: add, done/undone, delete, move, rename,
  reschedule, setkind, note, link, priority, assign, newlist, renamelist, browse, orderlists,
  deletelist. `add …&kind=page` upserts by title within the list; `done` refuses pages. At
  launch `PlannerKind.migrateContentToPages` turns "… Overview" to-dos with a page link into
  pages and restores pages checked off on old iPhone builds. `delete` archives and `deletelist` is refused unless
  `hermes.allowsAgentDeletion` is on (Settings ▸ Agent safety).
- `Services/MacCommands.swift`: what menus, the menu bar item and links between pages ask of the main window (⌘N, ⌘F,
  open a page); `keepRunningInBackground` (Settings ▸ Agents on this Mac, default on) keeps the app in the menu bar.
- `Services/PlannerBackup.swift` (Settings ▸ Planner backup): one JSON file; a restore only adds what is missing and never
  changes or deletes a live item. Tests: `scripts/test-planner-backup.swift`.
- `Services/MacAppointmentAlerts.swift`: notifications before the owner's appointments (`TodayAlerts`, off by default on the
  Mac; the advance reminders and the morning summary stay iPhone-only).
- `Services/UpdatesSync.swift` — every 60 s: `reports/index.json` pages → `AgentReport`
  (re-saved on hash change; off the main thread in its own `ModelContext`, since it reads every
  report file and stored HTML); each `ReportReply` appended once to
  `~/DigitalWorkforce/replies/replies.jsonl`.
- `Services/AppointmentAgent.swift` — answers appointment comments via
  `~/DigitalWorkforce/bin/answer-appointment-comment.sh` (Atlas); the answer is appended to
  the item's notes so it syncs to the iPhone.
- `Services/ItemResearcher.swift` — goals and ideas without a page get researched (right after
  adding, and every 60 s for ones from agents or the iPhone; max 2 at once; once each, a failed
  run waits for "Research Again"; a page linked during a run stays unless Research Again asked for
  a new one). Runs `~/DigitalWorkforce/bin/research-item.sh` (not in this
  repo): Nova, with web + a few read-only files only since web pages are untrusted, prints
  markdown with the same sections for both kinds (Review, Market research, Competitor analysis,
  Features, Recommendations, Strategy, Steps to implement, Caveats and risks, Sources); `research-clean.py` rejects incomplete pages and neutralises raw HTML;
  `publish-reports.py` renders it as `reports/<date>-nova-<kind>-<id8>.html`, so it gets the house
  style, Reply on each card and reaches the iPhone through Updates. The link goes on the item's
  `Page:` notes line. Log: `~/DigitalWorkforce/logs/<date>-nova-research.log`. The capture bar on
  Goals and Ideas files through `ItemResearcher.add`, not `PlannerCommand`. **A launch on live
  data starts real research on any goal without a page:** for UI checks pass
  `-researchScript /nonexistent` (DEBUG), which turns it off.
- `Views/ProjectBoardView.swift` + `Services/ProjectBoard.swift` — a project folder (a list under Projects with
  no sub-folders, `PlannerList.isProjectFolder`) opens on an animated **Board** (Board | Items switch,
  `projectPaneShowsItems`): KPI tiles, stage stepper, Gantt, kanban, important emails, folders and pages. Drawn as
  HTML in a `WKWebView` from the folder's items (archived done to-dos fill Done) plus the agent's board file
  `<workspace>/projects/*.json` (matched by `list` + optional `parent`, re-read every 15 s; schema in
  `HermesBridge.agentsInstructions` ▸ Project boards). Client facts and emails stay in the workspace, never in
  iCloud or this repo. Helm's `~/DigitalWorkforce/bin/project-boards.py` writes one per client project from the
  Client Overview data; a file without `"generated"` is hand-made and wins. Clicks post `projectBoard` messages:
  item ids open the item, folder paths open in Finder, `reports/` pages in the panel; web links go to the browser.
  Test and preview: run line at the top of `scripts/test-project-board.swift`.
- `Services/ATOStatus.swift` — folders under the `ATO PROJECTS` list are coloured by application
  status: successful green, ongoing brown, rejected red, none plain. Kept per Mac in UserDefaults by
  list id (no schema change, no client names in this public repo). Set from the folder's ATO Status
  menu or `planner://atostatus?list=…&status=…`; the snapshot carries `atoStatus`.
- `Services/MeetingOpener.swift` — "Join meeting" opens Chromium browsers with `--new-window`:
  a plain URL open lands in the browser's last window, possibly on another Space, and looks
  like nothing happened.
- Also: `WhatsAppReminders` (daily digests, plus the critical and overdue alert from
  `FollowUpDigest`: Telegram through Hermes if WhatsApp fails), `PowerSettings` (pmset wake schedule),
  `AppearanceController` (`appearanceMode`; ⇧⌘D toggle), `AgentRoster` (`~/.claude/agents`),
  `AgentChat` (`~/DigitalWorkforce/bin/chat-agent.py`).
- Staff agents show as "Name ROLE" (Atlas CSO, Oracle CST, Nova CGO, Mercury SBD, Muse CMO, Sage CLO,
  Sentinel QCD, Forge CTO, Ledger CFO, Helm PMO, Vesta CHRO): `AgentProfile.fullName` from
  `AgentRoster.roleCodes`, display only. Lists stay named "Atlas" etc., because lists are matched to agents by
  `displayName`; don't rename them.

## Build / run / test

```bash
xcodegen generate
# Debug build
xcodebuild -project TIALahLahOPC.xcodeproj -scheme TIALahLahOPC -configuration Debug \
  -derivedDataPath build/mac-dev -allowProvisioningUpdates build
open "build/mac-dev/Build/Products/Debug/TIA LahLah OPC.app" --args -debugSidebar calendar -appearanceMode light
```

- DEBUG launch args: `-debugSidebar <SidebarItem rawValue>` (e.g. `calendar`, `jobs`,
  `updates`, `settings`, `human`, `agent`), `-debugList <list name>`; `-appearanceMode light|dark|system` sets
  the AppStorage default via the argument domain.
- More DEBUG args: `-debugSnapshot <file.png>` saves the main window after 10 s and quits (window
  capture without screen-recording permission; the sidebar material comes out blank);
  `-seedSampleData -workforceDemo -workforceTeam` shows the demo team; `-seedSampleData
  -workforceSelfTest <file>` runs a real hub task, an MCP listing and a webhook through the Claude
  Code and Codex CLIs on a throwaway team and writes the result (uses a little of both subscriptions).
- **Launch-argument order:** AppKit reads arguments as `-key value` pairs. An odd number of
  valueless flags before a valued pair makes a bare word look like a file to open, and the main
  window (and every service started from it) never appears. Put valued pairs first and valueless
  flags last: `-debugSidebar human -researchScript /nonexistent -appearanceMode light -seedSampleData
  -workforceDemo`.
- UI checks: `-debugWindowSize 1440,900`; `-debugSidebarEnd YES` scrolls the sidebar to its end; `-debugDrags "x,y;x,y,x,y;x,y,x,y,hold;x,y,300,scroll"` replays clicks, drags and scrolls in
  the window without moving the pointer or coming to the front (not system drags such as a Kanban card);
  `-workforceLiveDemo` plays a three-layer task, `-workforceKanban` opens on the board. The Live team view does not draw in
  `-debugSnapshot`; use `screencapture -l<window id>`.
- Standalone tests (no simulator): run line is at the top of `scripts/test-capture-edits.swift`
  and `scripts/test-follow-up-actions.swift`; `scripts/test-project-board.swift` (also writes the rendered boards for a
  look); `scripts/test-item-researcher.swift` covers research
  with an in-memory store and a fake script. UI tests are iOS-only.
- Store: non-sandboxed (sandbox removed so the panel can spawn agent CLIs), so SwiftData lives
  at `~/Library/Application Support/default.store`.

## Install and release

- `./tia_lahlahopc/build-dmg.sh` → `tia_lahlahopc/dist/TIA LahLah OPC-<MARKETING_VERSION>.dmg`: Release build signed
  with Developer ID (profile "LahLah OPC Developer ID", `PlannerAppMacDevID.entitlements`),
  DMG signed, notarized with the ASC API key, stapled. Timestamp errors → just rerun.
- Plain `xcodebuild build` injects `get-task-allow` and notarization fails; the script passes
  `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`. Use the script for anything distributed.
- Signing identity: the Developer ID Application certificate in
  `~/Library/Keychains/tia-signing.keychain-db` (the script unlocks it from
  `~/.config/tertiary/ios-signing/keychain.pass` and signs by SHA-1; override with `DEVID_SHA1` /
  `SIGNING_KEYCHAIN`). The profile must include that certificate: "LahLah OPC Developer ID" was
  made through the ASC API for it. The older login-keychain key fails with `errSecInternalComponent`.
- Install locally: `ditto "build/mac-dmg/Build/Products/Release/TIA LahLah OPC.app" "/Applications/TIA LahLah OPC.app"`
  (quit it first). Opening it always launches `/Applications/TIA LahLah OPC.app`, so a new
  build does nothing until copied there. Afterwards `pgrep -fl 'MacOS/TIA LahLah OPC'` must show only
  `/Applications`. Stray registered copies (DerivedData, `build/`) make LaunchServices open
  the wrong one — trash them.
- GitHub releases of this repo carry only the training edition's `LahLah-OPC.dmg` (exact name; learners' links use
  `releases/latest/download/LahLah-OPC.dmg`). Never attach this app.

## Gotchas

- **Never wait for a process on the main thread, least of all in a view's initial `@State`.**
  `Process.waitUntilExit()` spins the run loop, so SwiftUI draws in the middle of drawing and
  AttributeGraph aborts. 4.2 (75) died this way when Settings opened. Load such values in `.task`
  (see `PowerSettings.status()`).
- **Every `WKWebView` delegate must handle `webViewWebContentProcessDidTerminate`** through
  `WebContentRecovery`. WebKit's own retry reloads a file or web address once, but a page loaded from a
  string or data (boards, org chart, reports with no charset) stays blank.
- **UI checks beside the installed app:** build with another `PRODUCT_BUNDLE_IDENTIFIER` and no entitlements,
  run with `-seedSampleData` (in-memory store) and `HOME` + `CFFIXED_USER_HOME` set to a folder outside `/tmp`
  (WebKit refuses files there). Drive it by pid with the Accessibility API: System Events finds processes by
  name and will type into the live app.
- **Sample runs stay apart.** `-seedSampleData` (DEBUG) uses an in-memory store and its own temporary workspace. Before 4.5 it wrote an
  empty `planner-state.json` over the live one the agents read; the installed app writes it again when it opens.
- **Live data in dev.** All entitlements except `PlannerAppMacDev.entitlements` pin
  `icloud-container-environment = Production`; every Debug build reads/writes the LIVE
  CloudKit data shared with the App Store iPhone app.
- **SwiftData model change ⇒ CloudKit schema first.** Every new/renamed field must exist in
  Production before any build that writes it ships; otherwise exports hit CKError
  partialFailure (2) and the export queue wedges permanently (iPhone↔Mac stop syncing).
  1. Init the Development schema (the iOS simulator can't — no iCloud account):
     ```bash
     xcodebuild -project TIALahLahOPC.xcodeproj -scheme TIALahLahOPC -configuration Debug \
       -derivedDataPath build/mac-schema -allowProvisioningUpdates \
       CODE_SIGN_ENTITLEMENTS=tia_lahlahopc/PlannerAppMacDev.entitlements build
     script -q /dev/null "build/mac-schema/Build/Products/Debug/TIA LahLah OPC.app/Contents/MacOS/TIA LahLah OPC" -initCloudKitSchema
     ```
     (PTY needed or stdout is lost; look for `CK-SCHEMA: SUCCESS`; the run uses an in-memory
     store and exits. If it times out, `killall cloudd` and retry.)
  2. CloudKit Console → Deploy Schema Changes Dev → Production, before shipping. Adding the
     `CD_<field>` by hand in the Console also works.
  - Fields must have defaults / be optional (CloudKit rule). Small data can live in `notes`
    instead (see `MeetingLink`, `AppointmentComments`) to avoid a schema change.
- **Diagnose sync:**
  `sqlite3 ~/Library/Application\ Support/default.store "SELECT ZCLOUDKITEVENTTYPE, ZSUCCEEDED, ZERRORCODE FROM ANSCKEVENT ORDER BY ZSTARTEDAT DESC LIMIT 10;"`
  (type 0 setup, 1 import, 2 export). Cloud is the source of truth: fix a wedged mirror by
  quitting Planner and moving `default.store*` aside; it re-imports on launch.
- **Agents change data only through the file inbox:** `"<workspace>/planner" 'add?title=…&date=yyyy-MM-dd HH:mm'`
  (drops into `inbox/`, answer in `outbox/`). Not `open planner://` — LaunchServices may
  route it to a stale copy, and bursts drop events. `HermesBridge.agentsInstructions` is the
  doc agents see; keep it in sync with the verbs.
- Ordering: `ManualOrder` over `sortOrder` (0 = never placed, sorts last); pinned first via
  `isPinned`; to-do priority is `priorityRaw` (`PlannerPriority`, High/Critical auto-pin).
  Sidebar expand state is device-local and stores the *expanded* lists (`expandedLists`;
  everything else is collapsed, so newly synced lists start shut; launch clears it). Chevrons
  and row clicks are an accordion — opening a list folds its open siblings. Build the rows passed to
  `ListHierarchy.applyMove` with the same `collapsed:` set the sidebar shows, or indices misalign.
