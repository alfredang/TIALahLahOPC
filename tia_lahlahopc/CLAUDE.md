# TIA LahLah OPC for Mac (`tia_lahlahopc/project.yml`, target and scheme `TIALahLahOPC`)

**Two Mac apps since 27 Dec 2026.** This one, **TIA LahLah OPC**, is the company's own app for the owner's Mac.
**Never publish it**: no GitHub release, no download link. Learners get **LahLah OPC**, the training edition: the
same app as on Windows, from `alfredang/lahlahopc` (`npm run dist:mac`, bundle id
`com.tertiaryinfotech.lahlahopc`, its own data). Its `LahLah-OPC.dmg` is attached to that repository's release, beside the
Windows installer. On 30 Dec 2026 the repositories were renamed: this one from `lahlahopc` to `tialahlahopc`, that one from
`lahlahopc_windows` to `lahlahopc`, so learners' links did not change. A new Workforce feature in the training edition is added here too.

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
  Type is the system font in LahLah OPC's sizes, through `Font.ll` in `PlannerApp/Theme/AppFont.swift`;
  use it, not `.font(.caption)`, in views the Mac compiles (it is the system font on iPhone).
  Buttons and switches: `llButton()`, `LLSegmented`. Icons: `swift scripts/icon/make_icon.swift`.
- Bundle id `com.tertiaryinfotech.plannerapp` (same as iOS), team `GU9WTSTX9M`, macOS 14+.
- Mac overrides `CURRENT_PROJECT_VERSION` (currently "111") and `MARKETING_VERSION` ("4.29")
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
  agents and the agent groups; both fold, `sidebar.humanFolded`/`agentFolded`; Org chart; Work), Plugins (Connectors, Skills, Channels), Schedules (`SidebarItem.schedules`:
  Scheduled jobs, Appointments, Today, To-Do, Calendar, Pinned, Archive), Projects (the Projects list's sub-lists one level up;
  the folder itself has no row, its own items show in To-Do/Pages), then Settings and the version, fixed at the bottom. Every section folds (`sidebar.folded`).
  The owner's other lists are a menu in the Calendar's header (`calendar.list`); All documents, Logs, Feedback and About are in
  Settings ▸ More pages. The app opens on Calendar. Roots with their own place: `projectsRoot` / `workforceRoots` (matched by name; data unchanged).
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
  `MacSettingsPane` (Settings scene, ⌘,, in five tabs, spec section 50: AI models, Agents, General, Data, About), `MacAgentProfileView`/`MacAgentChatView`/
  `DigitalWorkforceArtifactView`.
- `Views/MacTerminalPanel.swift` — right-hand agent panel (⌥⌘T, `hermesPanelVisible`):
  styled like LahLah Video's AI panel; since 4.25 a dropdown (`whoMenu`) lists Codex, Claude Code and the company's
  active agents (see "## 4.25"). `TerminalAgent` = claude / codex (front one in
  `terminalAgent` AppStorage, default Claude Code; Hermes and OpenClaw left the panel in 4.2, and
  a saved `hermes`/`openclaw` choice reads as Claude Code through `TerminalAgent.saved`). **One agent runs at a time:** `startSelected()` at launch starts
  the front one; `selectTerminal` stops the active agent and starts the chosen one. Claude Code and Codex are chats
  (`PanelChatView`, `Services/PanelChat` runs `claude -p` / `codex exec --json` once per message
  and resumes by session id; parsing and arguments in `PanelChatStream`, tested by
  `scripts/test-panel-chat.swift`; chats saved in `<workspace>/chats/`; access Full / Ask only,
  default Full). A header button gives them their terminal view instead
  (`panelChatTerminalView`). Each agent's first start
  after Planner launches is a new session (no `--continue`/`resume`); returning to it later in the same run resumes it. Default models:
  Claude Code `opus` (Opus 5.6), Codex `gpt-6.3-astra` (`TerminalAgent.claudeModel` / `codexModel`, since 4.25); the chat's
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
  **Staff list** (Human ▸ Read staff list…, `WorkforceMacSupport.readStaffList`, only when the owner presses it): reads the HR roster
  `<workspace>/human-workforce.json` (`Services/WorkforceRosterReader.swift`) and brings the people into the team with the shared
  `WorkforceDoc.mirror`. This is the one place staff data leaves the Mac: only name, job title, department, kind of employment and
  manager, into the owner's own iCloud key-value store. Agents that came from `~/.claude/agents` carry a copy of their file
  (`claudeProfile`) so other devices can show it; `refreshInstructions` renews it at start and every 15 min (switch `mirrorsRoster`).
  Never runs on demo data. A summary with no names:
  compile `AgentRoster.swift` + `WorkforceRosterReader.swift` with the shared Workforce files and a
  `HermesBridge.workspaceURL` stub.
- **No Hermes Agent** (owner's request, 27 Dec 2026): the app has its own connectors, phone chats, memory and learning.
  - `Services/MacConnectors.swift`: connectors that run here, `mac://<name>` in the team file. `GoogleWorkspace.swift` signs in to
    Google (PKCE, loopback) and holds the token; `Resources/google-workspace/google-helper.py` runs on `python3 -I -B` and only
    ever sees answers, not the token. Programs (`MacProgram`) are stdio MCP servers. Each run gets its own loopback address and
    token. More than 60 tools are offered as `find_tools` and `use_tool`. A helper stops after 10 idle minutes.
  - `OwnerAsks.swift` + `Views/OwnerAskView.swift`: a write waits up to 10 minutes for the owner, here or in the phone chat the task
    came from; no answer means no. The window takes no keys, and Allow stays off for 2 seconds: it opens where a click may land.
  - `AgentChannels.swift` (Channels page): a Telegram bot per agent (`TelegramBot.swift`, long polling, pairing code) and one WhatsApp
    link that agents share (`WhatsAppLink.swift`, `Resources/whatsapp-bridge`, Baileys at a locked version, installed into
    Application Support with `npm ci --ignore-scripts`). Only the paired owner is answered. `AgentChannels.chat` (task local) says
    which chat a run came from.
  - `HermesImport.swift`: once, copies logins and notes from `~/.hermes` (flag `hermes.imported`). It changes nothing there and
    never prints a value. Jobs that still run in Hermes are listed in Scheduled jobs; never run one in both places.
  - Staff chats: `~/DigitalWorkforce/bin/chat-agent.py` reads `TIA_MCP_CONFIG` (servers, and `memory` as system text).
  - Checks: `-debugOwnerAsk YES`, `-debugChannels YES`, `-debugAttach <file>`, and `-seedSampleData -workforceSelfTest <file>
    -connectorTest YES` (live: real logins, only reads reach Google, every question is answered with no). **Never put a real
    write behind a window in a test**: on 27 Dec 2026 a click on it sent two test emails.
- `Views/ChatAttachments.swift`: images and files in the assistant panel and staff chats (button, drag, paste), copied into the
  workspace's `attachments/`; Codex also gets pictures with `-i`.
- **The org chart is the owner's**: the CEO is a person (spec section 16) and nothing adds or moves members by itself. The 15-minute
  loop only refreshes instructions (`refreshInstructions`); staff are read with Human ▸ Read staff list….
- `Services/HermesBridge.swift` — agent ⇄ SwiftData bridge in the workspace
  `~/Library/Application Support/Planner/Hermes/`: `planner-state.json` snapshot (rewritten
  on every data change), `AGENTS.md` (+ `CLAUDE.md` = `@AGENTS.md`), `planner-log.txt`,
  `memory/`, and the Hermes skill `~/.hermes/skills/productivity/planner-app/SKILL.md`
  (for the jobs that still run in Hermes). Verbs: add, done/undone, delete, move, rename,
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
  `FollowUpDigest`: Telegram if WhatsApp is not connected), `PowerSettings` (pmset wake schedule),
  `AppearanceController` (`appearanceMode`; ⇧⌘D toggle), `AgentRoster` (`~/.claude/agents`),
  `AgentChat` (`~/DigitalWorkforce/bin/chat-agent.py`).
- Staff agents show as "Name ROLE" ("承宇 Chengyu CSO"): `AgentProfile.fullName` (end of `WorkforceMac.swift`) is the name of
  the team member linked by `claudeAgent`, plus `AgentRoster.roleCodes`; display only. The agent files, `COMPANY.md`, report
  file names and the planner lists keep the English names ("Atlas"), because lists are matched to agents by `displayName`
  (the file's name); don't rename those.
- **Chinese names (31 Dec 2026, owner's choice)**: the 17 agents of the live team have a name in Chinese characters and pinyin,
  and their English name in `formerly` (spec section 51). To find an agent in code use `doc.resolve(_:among:)`, never `name ==`;
  to show an agent named in an older text use `doc.shownName(_:)`. The starter teams, templates and samples keep English names.

## 4.8 to 4.10: independent of Hermes Agent, with its own jobs, teams and executions

- **Scheduled jobs** (`Services/MacJobs.swift`, Schedules ▸ Scheduled jobs). Files in `~/Library/Application Support/Planner/Jobs/`:
  `jobs.json`, `records.json`, and per job `<id>.md` (instructions), `.last.md`, `.notes.md`. A job has an agent (`memberId`) or a
  `command`, a `cron`, a `folder`, `allow` rules or `fullAccess`, `minutes` (its time limit) and `lateMinutes`. An answer of
  `[SILENT]` tells nobody. A member the job hands work to gets the job's folder and rules, and a tool call may take as long as
  the job (`MacJobAccess.toolSeconds`, never under 15 minutes).
- **Tasks** (`Views/WFTasksView.swift`): To-do, Live team, Board, Execution, History. "Assign to" in the composer
  (`PlannerApp/Workforce/WorkforceComposer.swift`) takes a team, one agent or one person. Execution and History show who got
  each task with start, end and duration; `Services/ExecutionLog.swift` writes each run as a text file.
- **Teams** (`Views/WFTeamsView.swift`, `PlannerApp/Workforce/WorkforceTeams.swift`): spec section 18.
- **Members**: `responsibilities` for people and agents; `knowledge` for agents, with `knowledge_read` and `knowledge_search`
  (spec section 19).
- **Skill library** (`Services/SkillLibrary.swift`): reads `~/Library/Application Support/Planner/Skills/**/SKILL.md`. That
  folder is the owner's private copy; nothing from it belongs in this repo.
- **Connectors** run in the app (`Services/MacConnectors.swift`, `GoogleWorkspace.swift`, `GitHubTools.swift`); a connector URL
  is `mac://…`.
- **Quit with a sheet open**: AppKit refuses to end the app while a SwiftUI sheet is up, so `PlannerMacAppDelegate.quit` takes
  the Quit event, asks to terminate, and leaves after two seconds if that was refused. Test: `-debugConsentSheet YES`, then
  `NSRunningApplication.terminate()` on that process (an AppleScript `quit` by bundle id can reach the installed app instead).
- **Install**: never copy a new build over the old app (leftover files break the seal). Move the old app away, `ditto` the new
  one, then `codesign --verify --deep --strict` and `spctl -a -vv`.
- **Checks**: `scripts/test-workforce.swift` (493 checks) compiles with the `PlannerApp/Workforce` engine files and runs without
  the app; the list of files is at the top of the script.

## 4.11: connectors that ask first, and the owner's Claude account connectors

- **Remote connectors go through this Mac.** `MacConnectors.proxies` is true for every https connector, so a run reaches it
  at a 127.0.0.1 door like the programs (`RemoteTools`). A tool the server does not mark read-only, and whose name has no
  reading word (`RemoteTools.reads`), waits for the owner's yes; a job on the timetable is refused it. Before 4.11 a remote
  connector's calls ran unasked.
- **Ready-made remote connectors** (`WFReadyConnector.all`, "Add ready-made" on Connectors): Firecrawl, LahLah Post, LahLah Card, Neon,
  Supabase, Exa, Context7, Hugging Face, Stripe, Apify. Each takes a key as the bearer token; there is no browser sign-in
  for remote servers in this app. Firecrawl is added once for every agent, with the key of the earlier setup.
- **LahLah Card** (spec 77): the CEO pastes a signature, a card or an email into the chat and an agent adds the lead to
  LahLah Card (contact, lead, opportunity) with `add_lead`, after the owner's yes. The server is the website's own
  `/api/mcp`; its key is made at LahLah Card ▸ Settings ▸ API keys (`WFReadyConnector.keyPage` links there).
- **Claude account connectors** (`mac://claude/<server>`, `WFConnector.isClaude`): what `claude mcp list` shows as
  connected (Microsoft 365, Google Sheets and Slides, Higgsfield, Neon, and servers added in Claude Code such as LahLah
  Post). Only an agent on the Claude plan can use one. Its run drops `--strict-mcp-config`, switches tool search on
  (without it every connector's tools are sent at once and the request is too long), leaves out the servers the agent was
  not given (`--disallowedTools`), and sends every other call to the team bridge's `approve` tool
  (`--permission-prompt-tool`), which lets reads through and asks the owner for the rest. Full-access runs skip all of this,
  as before. Test: `-seedSampleData -workforceSelfTest <file> -connectorTest YES -claudeAccountTest YES`.
- **Each agent has its own tools, and its own account** (spec section 54, not released yet): the rules are in
  `PlannerApp/Workforce/WorkforceOwnAccounts.swift` (`WFOwnAccounts`; `WFReadyConnector` moved there from `MacConnectors.swift`),
  the member editor's parts in `PlannerApp/Workforce/WorkforceAccountViews.swift`, test vectors in `scripts/test-workforce.swift`.
  `member.accounts` holds only the name. The sign-in or key is in the Keychain under `WFSecretKey.account(member, connector)`;
  `WorkforceStore.update` removes it when the entry goes. `MacConnectors` keeps one source for each connector and account
  (`sourceKey`), and throws `WFNeedsSignIn` when the account that is to be used has no sign-in here: the company's is never
  used in its place. Google: `GoogleAccount.own(_:connector:)` is a second instance with the company's client, its own refresh
  token and `login_hint`; `GoogleAccount.shared` and its Keychain keys are unchanged. Microsoft Outlook and SharePoint
  (`WFReadyConnector.programs`, `MacProgram.signsIn`): each account has a folder in `Application Support/Planner/Accounts/<program>/<company or member id>/`
  for `MS365_MCP_TOKEN_CACHE_PATH` and `MS365_MCP_SELECTED_ACCOUNT_PATH`, and `MS365_MCP_USE_KEYTAR=0`: with the system
  keychain every copy of the program would read one shared sign-in. Never set `MS365_MCP_EXPECTED_USERNAME`: the program
  then refuses to start before the first sign-in. A ready-made program is not handed to every agent by `link()`.
  Not in this app: a browser sign-in for a remote server (a key only), and an own account for GitHub, Company systems and
  a connector of Claude Code (`mac://claude/…`).

- **A report in points, and a link that opens the email** (spec section 53, after 4.32): the rule the agents get is `WFLinks.rule` in
  `PlannerApp/Workforce/WorkforceLive.swift`, added to a job's task in `MacJobs.runAgent` after the rule for the `CEO:` lines. `WFLinks.rich`
  shows a report: `Word (https://…)` becomes a link on the word, any other `https` address a link named by its site, and no other kind
  of link opens. `MacUpdatesPane.rich` and the phone's `WFCEOLineView` use it. Company-only: the Google helper
  (`Resources/google-workspace/workspace/services.py`, `mail_url`) gives each email's `webUrl` with `authuser=<the signed-in mailbox>`,
  never `/mail/u/0/`, which opens whichever account the browser has first. The live job instructions (`Application Support/Planner/Jobs/*.md`)
  say the same shape in their "Your answer" part; they are the owner's files and are not in this repository.
- **The agent's own AI account first** (spec section 52, after 4.32): the rules are in `PlannerApp/Workforce/WorkforceAccounts.swift`
  (`WFAccounts`: which door a connector uses, which tool names only read), with test vectors in `scripts/test-workforce.swift`.
  `MacConnectors.account(_:for:)` decides per run: the app's own connection first (`ownConnected`: a program, the Google
  sign-in, a stored key, a ready-made one that needs no key), else the account of the agent's plan. The engine asks it before
  `reach` and passes entries `claude:<server>` or `chatgpt:<app id>` to the runner. The ChatGPT list comes from
  `codex app-server` (`WFCommandLine.codexApps`, `app/list`), kept in memory; the first run that needs it waits for it.
  Codex gets `apps._default.enabled=false` plus the given apps with `default_tools_approval_mode="writes"`: with
  `approval_policy="never"` a read runs and a change is refused, which the step says (`Not done: Gmail, …`). So through
  ChatGPT an agent only reads. A connector that only an account has is saved as `account:<name>` (`isAccountOnly` also
  covers the earlier `mac://claude/<server>`). **The owner's Claude Code hooks stay on here** (the guards are hooks), unlike
  LahLah OPC. Before this, a Codex run without full access could reach every app of the ChatGPT account; now only the given
  ones. Live check, reads only: `-workforceSelfTest <file> -connectorTest YES -accountDoorTest YES -seedSampleData`.
  The phone has no command line apps, so none of this runs there; it shows such a connector's card text only.
- Blender is no longer a built-in program, and DeepWiki is in no sample or hint.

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
- This repo gets no new GitHub releases; its old ones hold earlier training-edition DMGs. The training edition's
  `LahLah-OPC.dmg` (exact name; learners' links use `releases/latest/download/LahLah-OPC.dmg`) goes on the release of
  `alfredang/lahlahopc`, with `gh release upload <tag> release/LahLah-OPC.dmg -R alfredang/lahlahopc`. Never attach this app anywhere.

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

## 4.12: projects, memory in four levels, CEO Update, avatars, steps and the team in motion
Built from spec sections 20 to 24 (`docs/WORKFORCE-SPEC.md`), the same text LahLah OPC is built from.
- **Sidebar.** Company {Company profile, CEO Update, Memory, CEO Notes}; Work {Projects, Tasks}; Workforce {Org chart, Teams,
  Human, Agent}. Goals are a part of the Company page (`WFGoalsSection`); "CEO Notes" is the planner's ideas under a new name.
- **Memory** (`WFMemoryView.swift`): company, project, team and agent. Keeper strings: a member id, `team:<id>`, `project:<id>`.
  Instructions are always in the prompt; of the notes only the newest five per level, the rest through `memory_read` and `recall`.
- **Projects**: `WFProject` in the team file; a task, a card and a job (`MacJob.projectId`) belong to at most one. A job's run
  gets the project through `engine.run(..., project:)`. The job editor and `planner://jobadd|jobset?project=` set it.
- **CEO Update** (`MacUpdatesPane`): agents' answers (`WFUpdate.all`) merged with the report pages.
- **Avatars** (`PlannerApp/Workforce/WorkforceFaces.swift`, shared with the phone): `WFFace`, `doc.face(of:)`, `WFFaceView`,
  `WFAvatar`, `WFAvatarPicker`, `WFPhoto` (160 by 160 JPEG, at most 30 000 bytes, a data URL in `member.photo`). A photo is never
  in a prompt.
- **Executions** (`WFExecutionView`): the table and the step boxes come from `WFLive.steps` and `WFLive.standing`.
- **Live team** (`WFLiveFloor`): `WFLive.shape` picks the org chart (everyone), a ring (hub), a circle (A2A) or the board
  (Kanban); `WFRun.mode` records how the task was run.
- **Chat panel**: a message typed while Claude Code works is written to its open input at once (`PanelChatTurn.owed`); Codex
  gets it as the next turn.
- **Jobs from the chat panel**: `planner://jobs|jobadd|jobset|jobrun`. A job with full access, a program or its own allow list
  cannot be changed that way.
- Pictures of the pages on sample data: `-seedSampleData -workforceStarterTeam YES` (adds three sample tasks),
  `-debugExecOpen YES`, `-debugMode a2a`.

## 4.13: CEO Notes board, Company Ontology, agentic workflows, more channels

Spec sections 25 to 28. Checks: `scripts/test-workforce.swift` (551) and the new `scripts/test-channels.swift` (17).

- **Company sidebar**, in this order: Company Profile, Company Ontology, Company Memory, CEO Update, CEO Notes, with
  LahLah OPC's icons (`book-open`, `megaphone`, `sticky-note`).
- **CEO Notes** (`Views/WFNotesBoard.swift`): sticky notes in the team file (`ceoNotes`), dragged by the strip on top,
  six colours, delete with Undo, "Make it a task" (leaves the text in `workforce.composer.draft`, which `WFComposer`
  takes). The planner's researched ideas are the page's second look ("Researched ideas"). No agent reads the notes.
- **Company Ontology** (`Views/WFOntologyView.swift`): Markdown pages in the team file (`ontology`). Agents get the list
  in their prompt and the tools `ontology_read` and `ontology_search`; only the CEO writes it. Imports and exports `.md` files.
- **Agentic workflows** (`Views/WFWorkflowView.swift`; the Schedules row is now named so): a job opens to Workflow
  (boxes from `WFWorkflow.boxes`, marks after the last run) and Execution (`WFExecutionView(scope:)`, that job's runs).
  A run records its job (`WFRun.job`); a run started with Run now has the origin `jobnow` (`MacJobs.handOrigin`).
  `-debugWorkflow <job id>` opens one for a picture.
- **More channels** (`Services/ChannelParse.swift`, pure and tested; `Services/ChannelLinks.swift`, the network):
  Discord, Slack, Matrix, Mattermost and Signal as one shared bot each, paired with a code, handled by `AgentChannels`
  beside Telegram and WhatsApp. **Not tried against the live services yet**: only what they send was tested, from
  their documented shapes. Services that need a public webhook (LINE, Teams, Google Chat…) are listed as not possible.

## Not released yet: rules for the memory, and an allow list with switches

Spec section 56. Pure logic in `PlannerApp/Workforce/WorkforceMemoryRules.swift`; checks: `scripts/test-workforce.swift` (`memoryRules()`).

- `doc.memoryRules` (months, 6 when left out, 0 is never; the CEO's text) and `member.memoryRules` for one agent's own memory. Facts,
  preferences and commitments go by age. Instructions, kept entries (`WFMemoryNote.keep`) and unreadable dates never do.
- `WorkforceStore.pruneMemory` runs at the start, after an iCloud pull and once an hour. It changes neither `updatedAt` nor `metaAt`
  on purpose: every device prunes for itself, and a prune must never win over an edit made on another device.
- The allow list is what is on (`connectorIds`, `skillIds`) plus `member.switchedOff`. The engine reads only what is on, so it needs no check
  of its own. Deleting a connector or a skill must clear both (`takeOffLists`).
- `WorkforceStore.save(member)` keeps the stored memory rules: they are changed with `setMemoryRules` only, never by an open editor.
- Pictures: `-debugSidebar memory`, with `-debugMemoryPart fact` for another part. A replayed click cannot press the segmented control: it waits for a
  real mouse and the app hangs.

## 4.36: a deck, a picture and a video with a voice and music; a page on the web; skills from skills.sh; group chat; memory.md

Spec sections 58, 59, 60 and 48 ("The memory as a file"), as LahLah OPC 4.26.0 and 4.27.0 have them (the spec file is the one of
`lahlahopc` commit 33ec2ca, byte for byte). Checks: `scripts/test-workforce.swift` (1180) and `scripts/test-chat-files.swift` (the real
disk, a page really drawn, a film really encoded with its sound read back, this Mac's voice tried, 86).

- **The four tools** (`slides_write`, `picture_write`, `video_write`, `file_open`): the arguments, limits, messages and frame maths
  are in `PlannerApp/Workforce/WorkforceOutputs.swift` (pure). `WorkforceSlides.swift` writes the `.pptx` by hand, with its own zip
  writer (`WFZipWriter`): no new dependency. `Services/PageRenderer.swift` draws a page in a `WKWebView` nobody sees (a session of
  its own that keeps nothing, JavaScript off, a content rule list that blocks every load, a CSP in front of the page, every
  navigation but the page itself cancelled) and `VideoMaker` encodes H.264 with `AVAssetWriter`. `ChatFiles.make` and `open` are the
  only place that saves or opens. A page's `<img src>` from an attached folder is put into the page as `data:`.
- **A deck must open in PowerPoint without Repair.** Kept on purpose: the notes master has a theme of its own, `notesMasterIdLst`
  comes right after `sldMasterIdLst`, the transition comes after `clrMapOvr`, and only a slide with notes has a notes slide.
  Checked on sample decks with the house repair check and in real PowerPoint.
- **Not as in the spec:** there is no WebM. H.264 is always there on a Mac, so the video is always an `.mp4`, and the sentence
  about `.webm` is never said. `file_open` on a run on sample data only notes the file (`ChatFiles.noted`), where the Electron app
  has `LAHLAH_OPC_QUIET=1`.
- **The sound of a video (4.27.0):** `PlannerApp/Workforce/WorkforceSound.swift` is a port of the Electron app's `sound.ts`, with
  the same notes, levels and timings (pure, tested). `Speaker.say` gets the words from this Mac's own voice with
  `AVSpeechSynthesizer.write` (no cloud voice, nothing on a command line); `ChatFiles.make` mixes and `VideoMaker` writes one AAC
  track, two channels, 48,000 samples a second. **The sound is written beside the pictures and its track is ended as soon as it
  is all there**: a writer with two tracks otherwise holds the pictures back for ever (found the hard way). A full 90 second
  film of 1080 × 1920 with sound took 12 seconds here.
- **`page_open` (4.27.0):** `WFOutputs.readLink` (https only; refuses a name and password, a name without a dot, a number address
  in any spelling, more than 2,000 characters) and the engine's `pageAsk` and `openLink`, set in `WorkforceMac`. The ask box has
  **Open page** and **No**. A run on sample data opens nothing. Stricter than the Electron app in two places: a name with
  letters outside a to z, digits, `.` and `-` is refused (no international names), and so is `https://@example.com`.
- **The files of a skill (4.27.0):** `WFSkill.files` is kept in the team file as `files: [{path, text}]`, the key the Electron app
  uses, so a team moves between the apps with them. `skill_read` reads the team as it is now, so a skill added in a task can be
  opened in the same task. The skill editor does not show the files.
- **Skills from skills.sh:** `WorkforceSkillShop.swift` (pure: the source, the zip, `SKILL.md`) and `WFSkillFetcher` (one zip from
  `codeload.github.com`, 30 MB, 20 seconds, no redirect to another host). The dialog `WFSkillShopSheet` is shared with the iPhone.
  `skill_install` asks through `OwnerAsks` with the buttons **Add skill** and **No** (`OwnerAsk.title/yes/no`); the engine has it
  only where `skillFinder` and `skillAsk` are set (`WorkforceMac`), so the iPhone has the page button and not the tool.
- **Group chat:** `WFGroupChatSheet` (the menu's **New group chat…**) saves a team with `store.save`, as Create team does.
  `WFAssistant.answerTurns` and `workingLine` (shared, tested) give the bubbles and the line; a `Turn` has `memberId`, `name`
  and `part`, and a `part` is not sent again with the next message. A saved `.png` is shown under the answer, at most 96 high.
- **memory.md:** `WorkforceMemoryFile.swift` and `WFMember.importMemory`; the buttons are in the shared member editor, with the
  system's own file dialogs on both platforms.
- The iPhone has no + button, so it has none of the four tools and no chat panel for a group chat; it has no ask box, so no
  `page_open` and no `skill_install`. It does keep a skill's files and reads them with `skill_read`.
- **Not tried in the running app or with a real model.** The Debug build was made without signing: this Mac's provisioning
  profile does not hold the present development certificate.

## 4.35: files and folders in the chat

Spec section 57, and the wait for the team's tools in section 15. Checks: `scripts/test-workforce.swift` (928) and
`scripts/test-chat-files.swift` (the real disk, 37).

- `PlannerApp/Workforce/WorkforceFiles.swift` has the names, the parts, the tools and the prompt; `WorkforceReadable.swift` reads Word,
  PowerPoint and Excel. Both are pure. `Services/ChatFiles.swift` is the only place that opens or saves the files, reads PDF and
  pictures, and asks the owner before a file is replaced (`OwnerAsks`). The paths are in the app's defaults (`assistant.files`) only.
- The engine gets a `WFFileSpace` with a chat (`start(files:shell:)`), and hands it to every agent under that run. A run of
  anything else has none, and the iPhone app has no + button: it cannot reach a folder on the Mac.
- `AttachMenu` is the + of every chat box. In the Claude Code and Codex chats a folder goes along by its path, uncopied:
  `ChatAttachments.remove` deletes only copies inside its own `attachments` folder.
- **Claude Code before 2.1.221 did not wait for the team's tools** and the agent had none: `alwaysLoad` on the server and
  `MCP_CONNECTION_NONBLOCKING=0`. Keep both.
- Live check on both subscriptions: `-seedSampleData -workforceSelfTest <file> -filesTest <a folder with notes.md>`. Picture:
  `-debugAttach <folder> -debugAssistantAgent YES`.

## 4.34: the chat box is one card, with a model menu

Spec section 44 ("The box", "Model menu"). `WFAssistantChatView` draws the card; `WFAssistant.modelChoices` and `picking`
are in `PlannerApp/Workforce/WorkforceAssistant.swift` and tested in `scripts/test-workforce.swift`. A pick changes the
agent's model everywhere, as on its profile.

## 4.33: a memory is in four parts

Spec section 48. Checks: `scripts/test-workforce.swift` (866).

- `WFMemoryNote.section` is `preference` or `commitment`, and empty for a fact. An instruction stays `kind: instruction`. No migration: the
  notes of before are the facts, and an older app keeps the field.
- `WFMemoryNote.Part` is the four parts with their words. `PlannerApp/Workforce/WorkforceMemoryTabs.swift` draws the tabs on the Mac and the
  phone; `WFMemoryList` takes only the keeper. `WorkforceStore.move` moves an entry in place, so its date and who saved it stay.

## 4.32: Settings in tabs, ontology in plain text, agents' former names, the goal picture, CEO Update for the iPhone

Checks: `scripts/test-workforce.swift` (859), `scripts/test-self-update.swift`. A version that waits is announced as "New version …
is available. Restart to update." (spec 45), and Settings ▸ About then has a dot. Agents' former names: spec 51. The picture of the
loop on CEO Goals: `Views/WFGoalPictureView.swift`, spec 36.

### Settings in tabs and choosing the AI (spec section 50)

- `Views/MacAIModels.swift` is the page: what new agents run on, eight choices, connect, choose a model. The rules are pure and tested in
  `WorkforceProviders.swift` (`WFAIChoice`, `WFAISetup`); `Views/SubscriptionStatus.swift` asks `claude` and `codex` whether they are signed in.
  The phone keeps `WFModelSections` in its Settings list.
- A subscription of another provider than the default model starts on its app's own model, so `modelInUse` is empty there.
- `LLFormStyle` has no width limit since this version; `.llWide` puts the parts in two columns when the page is wider than 980 points.
- `codex` is now called "OpenAI subscription" (it was "ChatGPT subscription").
- Pictures: `-debugSidebar settings -debugSettingsTab General` (AI models, Agents, General, Data, About). For the connected state, set `HOME` to a
  test folder with a stand-in `.local/bin/claude` that prints `{"loggedIn":true,"subscriptionType":"max"}`.

### Ontology in plain text, default pages, onboarding as a built-in workflow

Spec sections 26, 29, 39 and 47. Checks: `scripts/test-workforce.swift` (814).

- **Pages are plain text**: the first line says what the page holds, a line in capitals is a heading (`WFOntology.isHeading`).
  Files for assistants are `INDEX.txt` and one `.txt` a page; `HermesBridge.writeOntology` removes the `.md` files of before.
- **Onboarding gives every page whole** (`WFOnboarding.pagesLimit`: only above 400 000 characters in all, each gets an equal share).
- **Default pages** (`WFOntology.defaults`, `defaultsLeft`): ten, listed under the real pages of `WFOntologyView`. A default is
  not in the team file until it is saved (`draft`), so agents are never told about a page with only headings.
- **Agent onboarding** has the tag Built in, its status and last executions in the list, and its runs in Execution of all
  workflows. The badge says Onboarded; the state in code is still `.confirmed`.
- The phone app has the same badge, the status of the last onboarding in Workflows and the executions on the onboarding page.
  It has no Company Ontology page.

### What the agents told the CEO goes to the iPhone

- `UpdatesSync.publishCEOPage` keeps one `AgentReport` row, `ceo-update.html`, with the lines of the last three days
  (`WFCEOPage` in `WorkforceLive.swift`, spec section 49). No schema change. Only the Mac with `runsAgentsHere` writes it, and only
  when a line changed. The iPhone's CEO Update shows it as Opportunities, Reminders and Alerts.

## 4.31: the app updates itself from this Mac

Spec section 45 (Native Mac app). Checks: `scripts/test-self-update.swift` (23; give it the installed app as its argument).

- `build-dmg.sh` ends by putting the notarised app in `~/Library/Application Support/TIA LahLah OPC Updates/`. The installed app looks there
  10 seconds after it starts and every 10 minutes, and installs what it finds when it is quit, or with **Restart to update**. So run
  `build-dmg.sh` only for a build that is tested: it reaches the owner at the next quit. Nothing is published.
- `Services/SelfUpdateFiles.swift` (pure, tested): which build is newer, the signature (the new app must meet the running app's own designated
  requirement) and the swap of the two apps in one step. `Services/SelfUpdate.swift`: when to look and when to install. `Views/UpdatesSection.swift`: Settings ▸ Updates
  and the button at the foot of the sidebar.
- The app never restarts by itself, and the button asks first while a workflow runs. A new version needs a higher version, or the same version and a higher build.
- Picture: `-debugUpdate 4.99`.

## 4.30: every workflow shows its status, its last executions and its times; related jobs are one workflow

Spec section 47. Checks: `scripts/test-workforce.swift` (803). Seen on sample data only.

- **Status** (`WFWorkflowStatus` in `WorkforceFlow.swift`): on every card and row the state of the newest execution, when it started, how long it
  took and up to 7 marks; a press opens the tab Execution. The line above the list counts them. It reads the runs, not
  `MacJobRecord.failed`, which does not know that a run ended without its last step.
- **Times in words**: `WFWorkflow.words(cron:)` also says a list of hours. Never show the five fields when they can be said.
- **A workflow with parts** (this app only): `MacJob.partOf` is the id of the workflow's first job, `part` is what that first job is called
  among the parts. `MacJobs.workflows`, `parts(_:)` and `title(_:)` are the way to read them. Each part keeps its own times, agent, permissions,
  instructions, notes and records: merge jobs this way when their times or agents differ.
  Messages, the log and the task text say `<workflow>: <part>`. Hub hand-overs reach only direct reports: agents of different managers are parts, not a hand-over.
- **Merged jobs**: when one job takes over the work of others, put their ids and names in `formerly`, so that their executions stay with it.
- `jobs.json` is changed by hand only while the app is closed. Leave the records of the ids that stay, or a job fires at once.
- Pictures: `-debugSidebar jobs -workflows.layout list -debugWindowSize 980,900` for the narrow window.

## 4.29.1: an agent reports every step

Spec section 40. The step prompt (`WFWorkflow.prompt`) asks for every step, also one that needs no tool or goes together with another, and for
what is still open before the final answer. Tried on Sonnet 5.5 with a made-up mailbox: all five steps reported in 6 of 6 runs, before in 0 of 6.
The app still fills in nothing itself. Name a job's steps in a numbered list above its other sections: the first numbered list is the workflow.

## 4.29: chat with one agent or a team, cards with avatars, the AI assistant in the top bar

Spec sections 44 and 38. Checks: `scripts/test-workforce.swift` (791). Seen on sample data only (the check copy);
**no chat was sent to a model, no Chat button was pressed in the running app, and LahLah Voice was not started**.

- **Human and Agent are cards** (`Views/WFMembersView.swift`): `WFLayoutSwitch`, Cards first, kept in `members.layout` (one
  choice for both pages; `-members.layout list` for a picture). A card has the avatar at 56 points, the name, the marks, the
  role, what an agent runs on, then the controls of a row. A list row starts with the avatar at 32 points. The cards are a
  `Grid` in rows of three, not `WFLayoutSwitch.threeCards`: a `LazyVGrid` leaves the cards of one row at different heights
  when the pills wrap (they do with the panel open).
- **Chat** on an agent's card and row, and on each team with a lead on the Teams page, calls `WFAssistantPanel.open`
  (`Views/WFAssistantChatView.swift`): it opens the panel and sets `assistant.member` to the agent's id or `team:<team id>`
  (Everyone is `team:`). With someone else in the panel the saved turns are dropped, so it is a new chat. A stopped agent's
  button is off. While a company agent's answer is being made (`WFAssistantPanel.busy`) the press only opens the panel; a
  running Codex or Claude Code chat does not hold it back, as in the menu.
- **The panel's menu** (`whoMenu`) lists, after the agents, the section Teams with `Team: <name>` for every team with a
  lead. A message to a team is `WorkforceEngine.chat(_:with:)`: one run of the lead with the origin `chat`, the team and
  its structure; a Kanban team is asked as hub and makes no card. The rules are `WFAssistant.Who`, `WorkforceDoc.assistant(_:)`
  and `assistantTeams` in `PlannerApp/Workforce/WorkforceAssistant.swift`, pure and tested.
- **Changed:** a remembered `assistant.member` that is gone now reads as the coordinator (the spec). Before, it read as
  Codex or Claude Code. Empty still means a general assistant.
- **Speaking:** `WFVoiceButton` (the LahLah Voice microphone) is in the box of the company agent's chat and of the staff
  chat (`Views/MacAgentChatView.swift`); `PanelChatView` had its own. It puts the keyboard in the box and calls
  `LahLahVoiceLink.toggleDictation()`; without LahLah Voice that opens its page. Checked only that a focused SwiftUI
  `TextField` has an editable field editor that answers `paste:` and passes inserted text to its binding.
- **The top bar has an "AI assistant" button at its right** (`AssistantBarButton` in `Views/LahLahStyle.swift`, commit
  0bd78c7). It opens and closes the side panel, as the strip at the window's edge and ⌥⌘T do.
- Pictures: `-hermesPanelVisible YES -assistant.member team:` shows the panel with Everyone chosen.

## 4.28.3: CEO Update without repeats across jobs, and the right weekday

- `WFUpdate.toldBefore` takes what CEO Update shows (`MacJobs.updates`), so a job knows what the other jobs told the CEO in the last two days.
  The key of a repeated sentence is the sentence alone. Two jobs that run at the same minute cannot know of each other.
- `WFWeekday` (spec section 39) puts a weekday right that does not fit the date beside it, when a report is shown or sent
  (`WFTopic.read(_:at:)`); the stored run keeps what the agent wrote. `WFWeekday.rule` gives every agent job today and the next ten Mondays.

## 4.28.2: the company profile file, and a connected connector card that can be pressed

Owner's request, 30 Dec 2026. Spec section 43. LahLah OPC 4.17.0 has the same file. Checks: `scripts/test-workforce.swift` (749).

- **Company Profile ▸ Company profile file** (`WFCompanyFileSection` in `PlannerApp/Workforce/WorkforceSetupViews.swift`, shared with the
  phone): Export company profile… and Import company profile…. The file is JSON, schema `lahlah.company/1`, with the name, mission,
  vision, revenue model and about the business, and nothing else. Import asks before it replaces. Rules: `WFCompanyFile` in `WorkforceModels.swift`.
- **A connected card under Ready to connect** has Change… and Disconnect (`ready(…, manage:)` in `Views/WFCompanyViews.swift`), for the
  ready-made remote connectors. Before, it showed only "Connected" and could not be pressed (LahLah OPC 4.17.1 has the same fix).
- **Not here: several companies** (spec section 42, LahLah OPC 4.17.0). This app's planner is one iCloud store, its jobs are one
  folder and its team file is one iCloud key, so a second company would need each of them split. Ask the owner before building it.

## 4.28.1: role names, the CEO's diary, the revenue model

Owner's requests, 30 Dec 2026. Spec sections 11 (Role templates), 36 and 41. LahLah OPC 4.16.1 has the same three changes.
Checks: `scripts/test-workforce.swift` (732). Seen on sample data only (the check copy).

- **A ready-made role is named by its role only.** The three lists of role templates (Org Chart ▸ + ▸ Ready-made role…, Agent ▸
  Add from a template, and the phone's Add from a template) say "Finance", not "Finance (Ledger)": the name in brackets read as
  an agent already in the team. The new agent still starts with the template's name.
- **Appointments, Today and Calendar are in the CEO section** of the sidebar, after CEO Notes (`SidebarItem.diary`). Schedules
  keeps Archive. On the phone the Calendar page moved from the Schedules tab to the Company tab.
- **Revenue model** (`WorkforceDoc.revenueModel`, `company.revenueModel` in the team file): a field of Company Profile after
  Vision, and the prompt part `Company revenue model: …` after the vision. Kept and cut like the vision.
- Not here: LahLah OPC's sample companies on Company Profile and its delete button in the member editor's footer (this app has no
  sample companies; its editor already deletes), and its retry when Windows holds the team file.

## 4.28: a workflow is a flowchart, and its executions show the workflow's own steps

Owner's request, 30 Dec 2026 (as in the TMS). Spec section 40. The logic is `PlannerApp/Workforce/WorkforceFlow.swift`, with no views.

- **Workflow tab** (`Views/WFFlowChart.swift`, drawn from `WFWorkflow.chart`): decisions are diamonds, the other ways are cards at the
  right, alerts are red and numbered. A sentence `If …, …` in a numbered step becomes a decision. Under a narrow page the cards go below.
- **Execution tab** (`Views/WFExecutionView.swift`, `Views/WFStepBoxes.swift`): agent runs and program runs in one table.
- **How the app knows the step**: the agent calls the tool `workflow_step`, and the run keeps it in `WFRun.flow`. A step it did not report
  shows "Not reported", never as done. Runs from before 4.28 have no `flow` and show one step.
- **Not tried with a real model yet**: how faithfully each model reports its steps. The checks use a scripted agent.
- Pictures: `-debugWorkflow sample-1`, with `-debugWorkflowTab execution`, `-debugExecOpen YES` or `-debugFlow running`.

## 4.27.1: each thing for the CEO is its own row, titled with the thing itself

Owner's request, 30 Dec 2026 ("clean up the CEO updates": every row was titled "Email and calendar alerts"). Spec section 39.

- The label line of 4.27 became up to five lines `CEO: risk: <one sentence>` (`WFTopic.rule`, `WFTopic.read`). Each is an entry
  (`WFUpdate.isPoint`; id `<run>`, `<run>#2`, …; use `runId` to find the run). `source` is the job's name, under the title.
- Older reports, and reports without the lines, are titled with their first finding (`WFHeadline`).
- Not twice: `WFUpdate.toldBefore` gives the next run what the CEO already has, and `WFUpdate.all` hides an exact repeat within two
  days. Tried with claude-sonnet-5-5 on real reports: it keeps the format, but now and then copies an old line word for word, hence the second.

## 4.27: CEO Update by topic, and one Execution list for all workflows

Owner's request, 30 Dec 2026. Spec section 39. Checks: `scripts/test-workforce.swift` (668); pages seen on sample data and in the installed app.

- **Topics** (`WFTopic` in `WorkforceLive.swift`): opportunity, risk, schedule. The filters of CEO Update are All, Opportunities, Risks,
  Schedules and Tasks. `MacJobs.runAgent` asks the agent for a first line `CEO: risk, schedule` or `CEO: none`; the line is
  taken off for the page and the phone and stays in the run's record. Older reports go by the job's name. **4.27.1 changed the
  line.** Schedules kept in the team file are not asked for the line and go by their name.
- **`tells: execution`** is new: the job never shows in CEO Update, not even a failure (that still goes to the phone).
- **Report pages** on CEO Update are the briefs with a topic (`MacUpdatesPane.isForCEO`); the Weekly HR Brief and the AI News are
  under Logs. The phone still goes by `ReportPresentation.isUpdate`.
- **Agentic workflows ▸ Execution** is `Views/WFAllRunsView.swift`: every job's runs, agents and programs together.
- Pictures: `-debugSidebar updates`, and `-debugSidebar jobs -debugWorkflows execution`.

## 4.26: CEO Update holds only what a CEO reads

Owner's request, 30 Dec 2026. Spec sections 23 and 27. Checks: `scripts/test-workforce.swift` (653); pages seen on sample data.

- **`MacJob.tells`** (`WFTelling` in `WorkforceLive.swift`): `everything`, `act`, `phone` or `problems`. nil is everything for an
  agent's job and `problems` for a program's. The owner picks it in the job's Edit form (What it tells me). It also hides
  earlier reports from CEO Update; nothing is deleted. `MacJobs.updates(_:)` is the one list for the page and the badge.
- **A program's Execution tab** is `Views/WFProgramRunsView.swift`, from `log.json`, which now keeps quiet runs too
  (100 for each job, beside the 200 newest that said something). Quiet runs stay out of the Execution log.
- A program gets `PLANNER_JOB_LOG=1`: it may print every small problem, as that stays on its Execution tab.
- Pictures: `-debugSidebar jobs -debugWorkflow sample-2 -debugWorkflowTab execution`.

## 4.25: the side panel is LahLah OPC's assistant, with every agent in its menu

Owner's request, 29 Dec 2026. Spec section 38. Checks: `scripts/test-workforce.swift` (646). Seen on sample data only
(the check copy); **no chat was run against a real model, and the `opus` and `gpt-6.3-astra` defaults were not tried**.

- **Who answers** is a dropdown at the top of the panel (`whoMenu` in `Views/MacTerminalPanel.swift`): Codex, Claude
  Code, a line, then every active company agent as "Name, role" (`WorkforceDoc.assistants`, coordinator first). The
  choice is `assistant.member` (empty = a general assistant, which one is `terminalAgent`).
- **A company agent** gets `Views/WFAssistantChatView.swift`: the nine starters, the owner's turns at the right, the
  answer as Markdown, the run's newest step with Stop, New chat. Each message is one engine run with the origin `chat`
  (`WFAssistant` in `PlannerApp/Workforce/WorkforceAssistant.swift`, pure and tested); the last 50 turns are kept on
  this Mac (UserDefaults `assistant.turns`), the last 24 go with a message. Nothing is sent before the AI data notice
  is accepted.
- **The panel sits outside the pages' environment**: use `Workforce.shared` there, and pass it on with
  `.environment(Workforce.shared)`; `@Environment(Workforce.self)` crashes ("No Observable object of type Workforce").
- **General assistants**: Codex defaults to Astra 6.3 (`gpt-6.3-astra`), Claude Code to Opus 5.6 (the `opus` alias).
  The Codex runner for company agents keeps `TerminalAgent.codexRunnerModel` (`gpt-6.1-terra`). The terminal view is
  still behind its header button, for Codex and Claude Code only; a one-time step (`assistant.look425`) switches it off
  and drops the saved model choices, so the new look and defaults show after the update.
- Pictures: `-hermesPanelVisible YES`, with `-debugAssistantAgent YES` for the first company agent.
- LahLah OPC's panel has the company's agents only: it starts no command-line assistants.

## 4.24: the same skills and connectors as LahLah OPC

Owner's request, 29 Dec 2026: both apps offer as many Channels, Connectors and Skills as each other.

- **Built-in skills**: the twenty skills of LahLah OPC's library (`shared/workforce/library.json` there) are in
  `Resources/skill-library/<id>/SKILL.md` and listed first in "Add from library…", group "Built in"
  (`SkillLibrary.entries()`), before the skills of this Mac's own folder. Change both apps together.
- **Ready-made connectors**: Tavily, Linear and Airtable, each with a key as the bearer token (LahLah OPC signs in to
  them in the browser; this app has no browser sign-in for remote servers). Each address answered 401 to a wrong token;
  **not tried with a real key**. Canva is not here: it has no key, only browser sign-in.
- **Channels**: LahLah OPC 4.13.0 got Matrix, Mattermost, Signal and shared Discord and Slack bots from here. WhatsApp
  stays only here (an unofficial library; not put into the training edition).

## 4.23: the CEO section, and a goal that runs as a loop

Spec section 36. Checks: `scripts/test-workforce.swift` (637). Seen on sample data only (the check copy); **the loop was
not run against a real model yet**.

- **Sidebar order**: Company (Company Profile, Settings, Company Ontology, Company Memory), CEO (CEO Update, CEO Goal,
  CEO Notes), Workforce, Work, Schedules, Workflows, Plugins. Settings has no button at the foot any more; the version
  line stays there.
- **CEO Goal** (`Views/WFGoalView.swift`): the goals left Company Profile. A goal is still the planner's goal item; its
  loop is in the team file (`goalLoops`, keyed by the item's id in lower case), so no CloudKit change. The second look,
  "Researched pages", is the old Goals pane.
- **The loop picture** (`Views/WFGoalPictureView.swift`; words and rounds in `WFGoalPicture`, `WorkforceGoals.swift`, tested):
  plays an example, or follows the open goal's loop. The clear box under the drawing is what is measured, because a drawing of
  fixed size widens the page and never turns narrow. Look with `-debugSidebar goals -debugGoalOpen YES`.
- **The loop** (`PlannerApp/Workforce/WorkforceGoals.swift`, pure and tested; `WorkforceEngine.goal`): the CEO sets the
  goal, the agent evaluates it and recommends a plan, the CEO approves or asks for changes, the agent acts and reports,
  the CEO comments and the agent goes on, until the CEO says the goal is reached or stops it. Each agent turn is one run
  with the origin `goal`, shown in CEO Update as `Goal: <name>`. A loop whose run was lost (the app quit) becomes
  `problem` at the next start (`recoverGoalLoops`). The sidebar count is the loops that wait for the CEO.
- Pictures: `-debugSidebar goals -debugGoalOpen YES` with `-seedSampleData -workforceStarterTeam YES` (three sample
  goals, two with a loop).
- Not here: the sample companies with "Clear sample data" (spec 37) are for the training edition, because this app holds
  the owner's live company; the AI assistant panel (spec 38) is this app's side panel, which it already had.

## 4.22: the top bar is black

- The main window's top bar is black (#1c1c1e) with the title in light grey, in light and dark, the same as LahLah OPC's
  (4.11.1) and the company's other desktop apps. `BlackTopBar` in `Views/LahLahStyle.swift`: the bar is see-through over a
  black window background, and the title bar's own view draws dark so the title stays light in the light theme.
- The Settings window and the page window keep the system's bar.
- **The theme switch** (spec section 55, after 4.34) is left of AI assistant: `ThemeBarLabel` in the same accessory. A press sets the setting
  (`appearanceMode`), so Settings and the View menu's Toggle Light / Dark Mode always agree with the window; there is no choice for one
  session any more. `-appearanceMode` as a launch argument wins over the setting, so test the switch without it.
- Seen on sample data in light and dark (the check copy).

## 4.21: CEO Update lists the newest day first again, and the phone gets the pages again

- **Cause:** some entries of `reports/index.json` had `modified` with a fraction. `Int?` did not decode, the whole index
  was rejected, and the page fell back to the bare files: every page "Undated", oldest first, above today's updates.
  `UpdatesSync` read the index the same way, so no new page reached iCloud or the iPhone.
- The index is now read entry by entry (`ReportIndexList`, a bad entry is left out) and a time may have a fraction
  (`ReportPresentation.seconds`). A page's day is its date, else the date its file name starts with
  (`ReportPresentation.day`). Pages with no day come last (`MacUpdatesPane.newerDay`).
- Checked against the live index (929 entries read, 2 without a day); the page itself was not looked at on live data.

## 4.20: a copied picture pastes into the chats

- **Cause:** a plain-text `NSTextView` reads only text types, so with a screenshot on the clipboard AppKit switched Paste
  off and ⌘V never reached `paste(_:)` (side panel) or `onPasteCommand` (staff chat). Dropping and the paper-clip worked.
- Side panel: `PromptTextView` adds `.png`, `.tiff` and `.fileURL` to `readablePasteboardTypes` and validates Paste for them.
  Staff chat (a SwiftUI `TextEditor`): `PicturePaste` in `Views/ChatAttachments.swift` takes ⌘V while the box has the keyboard.
- `AgentTerminalView.holdsPicture`: image data with no text, or with only a web address (a browser's Copy Image), is a
  picture; text that also carries a picture (spreadsheet cells) stays text.
- Checked: the rule on a private pasteboard, and that a plain box does not read PNG. **⌘V itself was not pressed in a test**
  (it would have replaced the owner's clipboard).

## 4.19: Company systems (this edition only): the LMS/TMS, storefront and HRMS APIs for the agents

- `Services/CompanySystems.swift`. Settings ▸ Company systems (and the pencil on the connector's card) holds, for each of
  the three systems, an address, an API key and the paths agents may read. Address and paths are per Mac (UserDefaults
  `system.<id>.address` / `.paths`); the key is in the Keychain (`system.<id>.key`), never in the team file, a log or a
  tool answer (an answer that echoes the key has it replaced).
- The connector is `mac://company_systems` ("Company systems"), a `MacToolSource` like GitHub: it joins the team once one
  system has a key (`MacConnectors.link`), and gives two read-only tools, `company_systems_list` and
  `company_system_get {system, path}`.
- **It can only read.** `CompanySystems.get` sends GET and nothing else, to the system's own https host only, and
  `CompanySystems.refusal` allows a path only when it is on that system's list and none of its words does something
  (run, cron, send, sync, update, delete, import… as whole words, so `approved-trainer-ranking` passes). Before adding a
  path to a default list, read the route: a GET that writes (a backfill, a job) must stay off it. Checked with 14
  path cases; **not yet tried from the installed app with real keys**.
- Not in the training edition and not in the spec: it is a customization of this app.

## 4.18: the side-panel assistant reads the Company Ontology

- `HermesBridge.writeOntology()` writes the ontology pages as Markdown files into the assistant workspace, folder
  `ontology/` (`INDEX.md` and one file a page), at launch (`prepareWorkspace`) and before each side-panel run
  (`PanelChat.start`). The files come from the pure `WFOntology.files` (spec section 26, "As files"; tested in
  `scripts/test-workforce.swift`). A file that is no longer a page is removed. The folder is the app's: do not edit it.
- `AGENTS.md` (from `agentsInstructions`) has a "Company ontology" section: read `ontology/INDEX.md` before answering a
  question about the company, and look where a page says before searching the whole mailbox, calendar or disk.
- Why: the assistant (Claude Code or Codex in the side panel) had no `ontology_read` tool, so it could not use the pages
  the workforce agents read. Company-specific lookups belong in ontology pages, never in `agentsInstructions`
  (this repository is public).

## 4.17: cards, three in a row, and a Cards/List switch

Spec section 35. Display only, so no new engine checks (593). Seen on sample data only (the check copy).

- **Connectors, Skills, Channels** are always cards in a three-column grid (`WFLayoutSwitch.threeCards` in
  `Views/WFCompanyViews.swift`). A channel card has **Details**, which opens "Agents connected" and the channel's setup
  under the grid (`Views/WFChannelsView.swift`; `-debugChannel telegram` opens one for a picture).
- **Projects** (`Views/WFMemoryView.swift`) and **Agentic workflows** (`Views/WFJobsView.swift`) have `WFLayoutSwitch`
  (Cards or List), remembered in `projects.layout` and `workflows.layout` (UserDefaults, not the team file). A project
  opens under the cards (`-debugProjectOpen YES` opens the first one). A job's switch and buttons are one function
  (`controls(_:spread:)`) used by the row and the card.
- Fixed: a project's Name and About fields were empty when its section appeared (state set in `onAppear` of an
  `EmptyView`, which never ran); `ProjectFields` now takes them in `init`.
- The starter-team sample (`-workforceStarterTeam YES`) also seeds two skills and two projects.

## 4.16: the Tasks list in time order, a task's own page, and projects assigned to a team or a member

Spec sections 33 and 34. Checks: `scripts/test-workforce.swift` (593). Seen on sample data only (the check copy).

- **Two structures** (section 34): CEO → Human → Agent → Team, and Company → Project → Task → Execution. They meet at
  the project: a project is assigned to one team, or one agent, or one person (`WFProject.teamId` or `memberId`, never
  both), and a task of that project goes only to that team or its members (`WorkforceDoc.members(of:)`,
  `project(_:takes:)`, `outsideProject`). A person is named on the task and no execution starts.
- **Tasks list** (`Views/MacPlannerPane.swift`): newest first by creation time (`WFLive.tasksInOrder`); each row shows
  status (To do, In progress, Failed, To review, Done), assignee and project or "No project" (`WFTaskMarks`).
- **A task's page** (`Views/WFTaskPage.swift`): a click on a task opens it: the task as the CEO gave it, who works on
  it drawn as the team (`WFLiveTeamView(show:only:)`), then the execution history. Edit is a button there.
- **Projects page** (`Views/WFMemoryView.swift`): "Assigned to" picker on a project (`WFProjectAssigneePicker`); a
  project folder shows its assignee and is assigned from its context menu. A folder's project is the `WFProject` with
  the same name (case ignored); no planner data changes.
- **Give menu** (`WFGiveTask`): for a task of an assigned project it lists only that project's team or members.

## 4.15: tasks apart from appointments, executions per task, CEO Update side panel, Connectors and Projects as in LahLah OPC

Spec sections 30 to 32. Checks: `scripts/test-workforce.swift` (565). Seen on sample data only (the check copy).

- **Task, not to-do**: the wording is "Task" across the Mac and iPhone pages. Agent-facing tool wording is unchanged.
  The capture bar on Tasks always files a task (`PlannerCommand.handle(addAs:)`; the iPhone passes the open tab).
- **Executions of a task** (`Views/MacPlannerPane.swift`): each task row has an "Executions N" pill that opens the
  workflow executions table for that task (`WFExecutionView` with a `WFRunScope` on `itemId`).
- **CEO Update** (`Views/MacUpdatesPane.swift`): an entry or a report page opens in a panel docked at the right of
  the list (`ceoupdate.panel`), not in a window.
- **Company Profile**: that title; Goals sit in the one card between Vision and About. Sidebar says "Org Chart".
- **Connectors** (`WFConnectorsView`): what is connected, then a "Ready to connect" grid (Google Workspace, GitHub,
  Notion, the ready-made servers, Claude account, a program, your own), the layout of LahLah OPC. From build 92 a
  connected connector is one compact row (name and tags, small lines, then switch, Test, pencil, Delete), not a card.
- **Projects**: the planner's project folders are under the Projects row of the sidebar (it folds them, + adds one)
  and listed on the Projects page. No planner data was changed; the separate "Project folders" part is gone.
- `scripts/test-capture-edits.swift` has one failing check ("Sam" overlap) that also fails on 4.14.

## 4.14: agent onboarding, Active and Stopped, Terminate, Notion

Spec section 29. Checks: `scripts/test-workforce.swift` (565).

- **Status**: an agent is Active (green) or Stopped (red), from `WFMember.enabled`. A stopped agent's run fails with a
  sentence that says how to make it active. `WFStatusPill` (`Views/WFOnboardingView.swift`) draws both pills.
- **Terminate** (`Views/WFMembersView.swift`): deleting an agent asks first and offers "Stop it instead".
- **Agent onboarding** (`WFOnboarding` in `WorkforceLive.swift`, `WorkforceEngine.onboard`): one run with the origin
  `onboarding` whose task holds every ontology page; the answer must start with `CONFIRMED`. The member then gets
  `onboardedAt` and `onboardingNote`. States: Not onboarded, Onboarding, Onboarded, Pages changed (a page is newer
  than `onboardedAt`). It is the first row of Agentic workflows (`WFOnboardingView`; `-debugWorkflow onboarding`).
  An onboarding run is not a CEO Update. Run with real models on 31 Dec 2026.
- **About the CEO**: "What your agents know about you" moved from Company Profile to the first row of Company Ontology.
- **Notion** is a ready-made program under Connectors (Add program ▸ Notion). **Not tried against Notion yet.**
- The sidebar has a **Workflows** part after Schedules; it holds Agentic workflows (the list of scheduled workflows; each
  opens to Workflow and Execution). Schedules keeps Appointments, Today, Calendar and Archive.
- The phone app (4.3) has six tabs (Workflows after Schedules) and the same status and onboarding: see `PlannerApp/CLAUDE.md`.

## 4.37: an agent's page in five groups, connectors in groups, Light theme first; with the work of four other branches

Spec sections 61 to 63, on top of 52 to 56 (accounts of the AI plan, a report in points, own accounts, one theme, memory rules and the
allow list) and 57 to 60 (4.36). Checks: `scripts/test-workforce.swift` (1395).

- **Agent editor** (`WFMemberEditor` in `PlannerApp/Workforce/WorkforceTeamViews.swift`, parts in `WorkforceAgentPage.swift`): tabs
  Who am I, How I think, My capabilities, My channels, My routines (`WFAgentGroup`). New on a member: `style` (`WFStyle`, a
  `## How you talk` block in the prompt after the soul) and `voice` (`WFVoice`, saved only: nothing speaks yet). A run keeps
  `tokensIn`/`tokensOut` (`WFUsageCount`; API providers, Claude Code and Codex), drawn by `WFUsage` as 14 days of bars and a pie by agent.
  What only this Mac knows (channels, scheduled jobs, subscriptions) comes through `WFLocalFacts`, supplied by
  `Services/MacAgentFacts.swift`; the phone has none and says so.
- **My capabilities** is the allow list of section 56 (switches, Add to the list). There is no separate Add tool menu.
- **Connectors** (`WFConnectorGroup`, `WFCatalog` in `WorkforceMCP.swift`; `readyCards` in `Views/WFCompanyViews.swift`): Ready to connect
  is in groups. The key cards are `WFReadyConnector.all` and the Microsoft programs `WFReadyConnector.programs` (section 54); `WFCatalog.added`
  holds only the cards section 63 adds. A connector that only an AI account has goes to the group of its name, else to Other. This app
  has no browser sign-in, so a `browser` card reads the owner's Claude connectors. LahLah Voice, Drama and Video are Download cards
  (Installed and Open when the bundle id is found).
- **Theme**: Dark, Light, System in this order; Light until the owner chooses. The top bar switch of section 55 sets the same setting.
- Pictures: `-debugSidebar agent -debugAgentEdit YES -debugAgentGroup <who|think|capabilities|channels|routines>`;
  `-debugSidebar teams -hermesPanelVisible YES -debugAssistantAgent YES -debugGroupTurns YES`; `-debugGroupChat YES`; `-debugSidebar connectors`.
  Run them with `CFFIXED_USER_HOME=<empty folder>` so the app's own settings are not touched.

## 4.38: Providers, signing in to a subscription from the app, MiniMax

Spec section 64. The Settings page is called **Providers** on the Mac (`WFPlace.settings` in shared text; the phone keeps
"Settings"). The ChatGPT and Claude cards have a sign-in button: `MacSignIn` in `Views/SubscriptionStatus.swift` runs the
program's own sign-in (`codex login --device-auth`, `claude auth login`) and `WFSignInSheet` shows the link and code; the
parsing is `WFSignIn` in `WorkforceProviders.swift`. New provider `.minimax`. **Not tried with a real account sign-in.**
Removing a company (the rest of section 64) is LahLah OPC only: this app has one company.

## 4.44: the ontology learns from every source, and agents are re-trained every month (1 Jan 2027, build 128)

- **Ontology scan from six sources** (spec 78): email, calendar, documents (Google Drive, where meeting minutes and transcripts are),
  accounts (QuickBooks with the team's own account), work already done in the app, and files. The table `WFOntologyScan.tools` holds every tool a scan
  may use; a tool that is not in it cannot be called. One connector is opened for each source, with that source's tools only.
  Nothing enters the ontology until the CEO accepts it. An authorisation from before 4.44 covers only the email and files it named.
  QuickBooks through the CEO's Claude account cannot be read by a scan: only an account that the team added itself. Stripe is not a source.
- **Ontology re-training** (spec 79): `PlannerApp/Workforce/WorkforceTraining.swift`. Every active agent reads the ontology again on a day
  of each month (day 1 by default, settings in the team file as `ontologyTraining`). `MacJobs.fireDue` calls `engine.trainDue()`, not in
  sample data. `engine.retraining` stops a second start of the same agent while the first is being prepared. An agent that missed it has a red mark on its
  card and row and a banner on its page, on the Mac and the phone. The phone only shows the settings.
- **LahLah Card** (spec 77): the built-in connector for leads and contacts.
- Pictures: `-debugTraining YES` with `-debugSidebar jobs`, `-debugSidebar agents` or `-debugSidebar agent -debugAgentEdit YES`; a picture build is made with
  `CODE_SIGNING_ALLOWED=NO`. **Not tried**: a scan of a real calendar, Drive or QuickBooks account with a real model.

## 4.43: every quotation is an opportunity (1 Jan 2027, build 127)

- `WFTopic.rule` and `WFTelling.rule` (`WorkforceLive.swift`, spec sections 23 and 39): an opportunity is a chance to grow revenue, and every
  quotation to send, re-send or follow up, also for a sale already agreed (owner's decision). Small things that staff can settle get no
  line. `LINES_RULE` in LahLah OPC's `telling.ts` has the same words: change both.
- **Start onboarding** on an agent's own page, in Identity (`WFMemberEditor.onboardingRow`, spec section 29). It works on the saved agent, not
  on the draft that is open.

## 4.42: A2A teams speak the A2A protocol 1.0 (1 Jan 2027, build 126)

- Spec section 76, code in `PlannerApp/Workforce/WorkforceA2A.swift` (pure logic, client and answers), tests `testA2A`.
- **In a team**: `send_message` between two agents is an A2A message. `WFRun.a2a` holds its conversation (the top-level
  run), task and message ids, and an answer that starts with "Input required:" asks back, so the next message goes on
  with the same task. The Execution page shows `WFA2A.line`.
- **Outside agent (A2A)**: Edit agent ▸ Powered by. `WFMember.outsideURL` is `a2a.url` in the team file, and the token is in
  the Keychain under `WFSecretKey.a2a(member id)`. It gets the text of the message and nothing else, its answer is marked
  as coming from outside, and it is left out of onboarding, ontology scan, tidy and "Use for all agents".
- **Reached from outside**: Company Setting ▸ Agents ▸ A2A (`WFA2ASection`), off at first. `WFLoopbackServer` listens on
  127.0.0.1 when the webhooks or A2A is on, and `WorkforceMacSupport.receive` answers each only when its own switch is
  on. Cards need no token; every call does (`WFSecretKey.a2a("server")`). No streaming and no files.
- **Checked with the official SDK** (`a2a-sdk` 1.4.1 for Python) on both sides: its client calling the app, and its server as
  the outside agent. Sample data for that and for pictures: `-seedSampleData YES -workforceStarterTeam YES -debugA2A YES
  [-debugA2AOutside <address>] [-debugA2AModel <base URL>]` (`showA2ASample`). Not tried with an agent on the internet.

## 4.41: Prompt Library is the last row of the CEO part, after CEO Notes (1 Jan 2027, build 125)

## 4.40: Prompt Library, the ontology scan, CEO Appointments, Credentials, alerts on the phone (1 Jan 2027, build 124)

Built on 4.39 the same day; the notes of each part are the bullets at the end of the 4.39 section below.

- **Prompt Library** (spec 75) in the CEO part, last, after CEO Notes (4.41).
- **Company Ontology scan** (spec 74): an agent reads email and chosen files, read only, after the CEO authorises it, and proposes pages.
- **CEO Goals, CEO Appointments (Today and Upcoming), CEO Calendar, CEO Notes, Prompt Library** (spec 72).
- **Company Setting ▸ Credentials** (company only, not in LahLah OPC): Company systems and named slots kept in the Keychain. The slots
  other than Company systems are stored only; nothing reads them yet.
- **Alerts and reminders on the CEO's iPhone** (spec 73), with iPhone 4.7.
- **A person's Employee ID** from the HRMS, **a skill from the chat box** and **the Kopi Kaki sample with Labs 2 to 4** (spec 71).
- A default connector nobody connected is left out of a run quietly (spec 69).

## 4.39: Routines, AI Providers and Company Setting; an agent's page in six groups; the daily memory tidy

Spec sections 65, 66 and 67.

- **Sidebar** (`Views/MacRootView.swift`): Company = Company Profile, Company Ontology, Company Memory, **AI Providers**
  (`SidebarItem.aiProviders`, page `MacAIProvidersPage`, a dot while the choice in use does not work), **Company Setting**
  (was Providers; tabs Agents, General, Data, About). Work = Projects, Tasks, **Archive**. **Routines** (was Schedules) =
  **Scheduled Jobs** (`SidebarItem.scheduledJobs`, `WFJobsView(flows: false)`: the timetable of team jobs and this Mac's
  jobs, where a job is made and timed). Workflows = **Agentic Workflows**, with a button to Scheduled Jobs. The words that
  point to a page are in `WFPlace` (`WorkforceProviders.swift`); the phone keeps "Settings".
- **An agent's page** (`WFAgentGroup` in `WorkforceLive.swift`): Profile, AI Model, Memory, Tools & Skills, Channels,
  Routines. Memory holds Learns from its work (with the count of what it learnt by itself), Agent memory, Rules for this
  memory and Project memory. The company's memory is only on Company ▸ Company Memory.
- **Daily tidy** (`WorkforceMemoryTidy.swift`, pure; the run is `WorkforceEngine.tidyMemories`): once a day from 04:00,
  on a desktop that runs agents, each memory (company, open projects, teams, agents) with 8 or more entries that may go
  and a new entry since the last tidy is read by its agent, which answers what to remove or merge. Kept entries never go,
  and not more than half in one tidy. What went is in `memory-tidy.json` on this Mac for 30 days, with **Put back**
  (`WFTidyLogSection` on the Company Memory page, next to the switch and **Tidy now**). A tidy is one model call per
  memory read. An agent also looks back after a task that failed with 3 or more tool steps.
- **Section 68.** `WFMember.memoryOff` (the switch **Use its own memory**; off, the prompt, `remember`, `forget`,
  `memory_read`, `recall` and the tidy leave the agent's own memory alone), **Delete all memory**, and each agent's own
  **AGENTS.md**: `Services/MacAgentsFiles.swift` keeps `Application Support/Workforce/agents/<agent id>/AGENTS.md` the same
  as the team file in both directions (rules in `WFAgentsFile`, `WorkforceMemoryFile.swift`; `written.json` there is what
  this Mac wrote last). The team file still carries the memory between devices. A file changed by hand is taken in at
  launch, after a change of the team file and when the app comes to the front. **Not tried**: a hand edit in the signed app
  (the rules are tested; a `-seedSampleData` run has a new folder each time).
- **Section 69.** `WorkforceDoc.defaults` (the company's default tools and skills, the shape of `switchedOff`; nil until
  the first set-up) and `applyDefaults()` in `WorkforceDefaults.swift`, run in every `store.update`: a default that an
  agent has neither on its list nor switched off is put on its list. The first set-up here is `MacConnectors.setUpDefaults`:
  every `mac://` connector (Google Workspace, GitHub, the programs, Company systems), Firecrawl, and every skill no agent
  learnt. `link()` still gives a new Mac connector to every agent once. The screens are `WFDefaultsSection` (Company Setting
  ▸ Agents) and the tag "Company default" in the editor. `WFMember.accountConnectorsOff`: `MacConnectors.account` then
  treats the agent as one with an API key.
- **Section 70.** `WFMember.badge`, `WorkforceDoc.lastBadge` and `resigned`; `giveBadges()` runs in every `store.update`,
  and `removeMember` notes who resigned. `WFResignedSection` lists them.
- **CEO Appointments and CEO Calendar** (spec section 72). The CEO part of the sidebar is CEO Update, CEO Goals,
  **CEO Appointments**, **CEO Calendar**, CEO Notes. Today has no row: it is the first of the two tabs of CEO Appointments,
  **Today** and **Upcoming**, each with its count (`Views/MacDiaryList.swift`, inside `MacPlannerPane`, which keeps the
  capture bar, the search and the row). `SidebarItem.today` stays for `-debugSidebar today` and for anything that opens the
  old page: `MacRootView` turns it into `.appointments` on the Today tab. Both pages list what `WFCEODiary`
  (`WorkforceLive.swift`, pure, tested) says a day holds, through `Services/MacDiary.swift`: every appointment with a date
  (everyone's; an archived one only when it was done and Show completed is on), then the CEO's own open tasks with a date.
  CEO Calendar showed appointments only before; a task there has an outlined chip with a small circle. CEO Appointments
  follows the calendar's list (`calendar.list`) and Show completed (`calendar.showCompleted`). The badge of CEO
  Appointments is what is still to follow today. Names only changed on screen: the raw values `appointments`, `today` and
  `calendar`, and the `planner://` commands, are as before. Pictures: `-debugSidebar appointments`, with
  `-debugAppointmentsTab upcoming` for the other tab; `-debugSidebar calendar`. On the phone the page Company ▸ Calendar
  is named **CEO Calendar** (bar and title), before CEO Notes; it still shows appointments only, and the phone has no
  CEO Appointments page (Today and Upcoming are under Project ▸ Tasks ▸ Appointments there).

- **Section 73: alerts and reminders go to the CEO's iPhone** (owner's rule, 1 Jan 2027; this edition and the phone app only,
  LahLah OPC has no phone app on its iCloud). `UpdatesSync.publishPhoneAlerts`, once a minute on the Mac with `runsAgentsHere`,
  no switch: each new CEO Update line in Alerts (`risk`) or Reminders (`schedule`) becomes one small `ReportReply` row
  (`page` `ceo-alerts`, `source` `ceo-alert` or `ceo-reminder`, `item` the workflow, `text` the sentence, a fixed `id` made of the
  line's id). The rows are the list of what was sent, so a line is sent once across restarts; a row goes four days after its
  line. `exportReplies` leaves these rows out of `replies.jsonl`. **No CloudKit schema change**: the record type and its fields
  are there already. The phone keeps two `CKQuerySubscription`s on `CD_ReportReply` (`CD_source` equal to the kind), and Apple
  sends the banner and the badge. That needs `CD_source` to be Queryable in Production, which is usual for a field Core Data
  made; the phone's Settings says "iCloud is not ready on this phone" when iCloud refused. The rules are pure in
  `PlannerApp/Workforce/WorkforcePhoneAlerts.swift`, tested by `scripts/test-phone-alerts.swift` (42 checks).
  `phoneAlerts.since` in UserDefaults is when this Mac began: older lines are not sent. **Not tried**: a real iPhone
  (Apple's delivery, the badge it counts, the 100-character cut) and a signed Mac writing the rows to the live iCloud.
- **Prompt Library (spec section 75).** CEO ▸ Prompt Library (`SidebarItem.prompts`, last in the CEO part, after CEO Notes; icon `ll-library`) is
  `Views/WFPromptsView.swift`: the page of cards, `WFPromptEditor`, `WFPromptUseSheet` and the chat box's `WFPromptChatButton` (in
  `WFAssistantChatView`, beside the attach button). All rules are in the shared, tested `PlannerApp/Workforce/WorkforcePrompts.swift`: blanks
  `{{name}}` and `{{name|ready answer}}`, the app's own `today`, `weekday`, `company`, `ceo`, `agent`, and the 15 starter templates. The
  templates are `prompts` in the team file, with `promptStarters: true` once the starters were added. Starters are added the first time the
  page opens, not at launch. Send uses the task box's route (`engine.submit`). More ▸ Bring In From Scheduled Jobs reads `MacJobs` at run
  time (id `job-<job id>`) and never changes a job; it asks first, because the instructions then go into the team file and sync through
  the owner's iCloud. The starters in code are generic: this repository is public. The phone has no page yet. Pictures:
  `-debugSidebar prompts`, with `-debugPromptUse <template id>`, `-debugPromptEdit <template id>` or `-debugPromptJobs YES`.
- **Ontology intake (spec section 26).** The Mac app answers `lahlahopc://ontology/add` too (scheme in `Info.plist`, beside
  `planner`; `.ontologyIntake` on `MacRootView`, shared code in `PlannerApp/Workforce/WorkforceOntologyIntake*.swift`). It keeps
  no token and has no `keychain-access-groups` entitlement, so it verifies no key and **always asks** before it saves; after
  Add it opens Company ▸ Company Ontology. LahLah OPC (Electron) claims the same scheme: with both installed on one Mac, macOS
  gives the address to one of them.
- **Company Ontology scan (spec section 74).** The CEO lets one agent read email and chosen files, read only, and the agent proposes pages;
  nothing enters the ontology until the CEO accepts. The pure logic, the system prompts, the output format and the team-file fields
  (`ontologyScans`, `ontologyScanStanding`, kept in `extra`) are in `PlannerApp/Workforce/WorkforceOntologyScan.swift`.
  `WorkforceEngine.scan(...)` is the only way into a scan: it sets `WFRunContext.scan`, and the engine then gives the run a fixed list of
  reading tools and routes every call through `callScan`. On the Mac, `Services/OntologyScanner.swift` keeps the standing authorisation,
  makes the job and runs scans; the pages are `WFOntologyScanView.swift` and `WFOntologyView.swift`. `MacConnectors.openReading` opens the
  email connector with only the listed reading tools. Claude Code is started with no tools of its own; Codex cannot be held, so an agent
  on it scans on the API key or not at all. The job **Ontology scan** (id `ontology-scan`) is run by the app itself in `MacJobs.runAgent`.
  The paths of the chosen folders stay on this Mac (`ontologyScan.places` in UserDefaults). Pictures: `-debugScanSheet YES`,
  `-debugScanProposals YES`, `-debugScanPane scans`. **Not tried**: a scan of a real mailbox or real files with a real model.
- Pictures: `-debugSidebar scheduledJobs`, `-debugSidebar aiProviders`, `-debugSidebar archive -debugSidebarEnd YES`.
- **Not tried**: a tidy with a real model (the tests use a scripted one), and the signed build's first daily tidy.
- **Section 71, a skill from the chat box.** One line typed in the AI assistant's box that is `npx skills add …` or
  `/skill …` is added by the app itself: `WFSkillShop.chatSkillLine` (pure, `WorkforceSkillShop.swift`) decides,
  `WorkforceEngine.chatSkill` (`WorkforceAssistant.swift`) starts `addSkillFromChat`, a run with the origin `chat` and no
  model call, so `WFAssistantChatView.send` does it before the AI data notice and on the typed line alone, not on the
  line with the chat's earlier turns under it. The agent's `skill_install` and the chat share `WorkforceEngine.addSkill`;
  after the CEO's yes the skill is switched on also when the agent had it switched off
  (`store.saveLearned(…, switchOn: true)`). The box's grey text ends with `WFSkillShop.chatHint`, and
  `WFSkillShop.chatBoxLine` is the line above the buttons. A phone channel's message still goes to the agent, and the
  iPhone app has no such box (`WFAskView` is unchanged). In a chat answer only an https link opens (`WFLinks.answer`).
  Picture: `-hermesPanelVisible YES -debugAssistantAgent YES -debugAssistantText "npx skills add anthropics/skills --skill frontend-design"`.
  **Not tried**: a real fetch from GitHub through the chat box, and the yes in the ask box of the signed app (the tests
  use a scripted finder and answer).
- **Section 71, the Kopi Kaki sample for Labs 2 to 4.** `WorkforceSamples.swift` and `WorkforceSampleFiles.swift` are
  generated, never edited: `python3 scripts/embed-samples.py <lahlahopc>/shared/workforce/samples.json` and
  `python3 scripts/embed-sample-files.py <lahlahopc>/shared/workforce/sampleFiles.json` (last made from LahLah OPC commit
  65a8b43). `WFSample` reads every key of a sample and `WorkforceDoc.sampleCompany` loads them: projects, ontology, the
  CEO's handbook, team memory, teams and departments, CEO notes, cards with their project, task and team, goal loops, the
  switched-off skills and connectors of an agent, and `doc.sample` (which sample is loaded; left out of the file when
  empty). `doc.sampleRuns` makes the finished work, recorded only into an empty history. The planner part is
  `WFSample.plan`: a goal is a planner goal, a project is a folder under Projects with its tasks, all with fixed ids
  (`WFSample.uuid`) so a card, a run and a loop can name them; they are added only to an empty planner, and the loops are
  dropped when they are not (`store.clearGoalLoops`). Not carried: the mark on a sample's planner items and "Clear sample
  data" (spec 37), because that needs a new field in the SwiftData model and the CloudKit steps.
  The folder: `WFSampleFolder` (shared, pure) holds the 20 files, a picture as base64 like in LahLah OPC; `SampleFolders`
  (Mac) writes them to `Documents/TIA LahLah OPC/kopi-kaki` when the sample loads, never over a file that is there, and
  the chat's + menu gets the row "Sample folder: kopi-kaki" (`AttachMenu`). In a `-seedSampleData` run the folder goes
  to a temporary folder or to `-debugSampleFolderHome <folder>`, never to the real Documents. New group chat opens a
  group chat that is there already (`WFAssistant.sameGroupChat`). The iPhone app loads the same sample and writes no
  folder. Pictures: `-debugLoadSample kopi-kakis -debugSidebar projects`; for the + menu add
  `-hermesPanelVisible YES -debugAssistantAgent YES -debugDrags "944,854"` and take the window with `screencapture -l`.
