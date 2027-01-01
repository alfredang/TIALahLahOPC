# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What is in this repository

Two Swift apps that share one codebase, built with XcodeGen (the `.xcodeproj` folders are generated and gitignored):

| App | Project file | Scheme | Notes |
|---|---|---|---|
| LahLah OPC for iPhone and iPad | `project.yml` (root) | `PlannerApp` | App Store app. Notes: `PlannerApp/CLAUDE.md` |
| TIA LahLah OPC for Mac | `tia_lahlahopc/project.yml` | `TIALahLahOPC` | The company's own Mac app. Notes: `tia_lahlahopc/CLAUDE.md` |

**TIA LahLah OPC is never published**: no GitHub release and no download link. It is installed on the owner's Mac
only. Learners get a different app, **LahLah OPC** (Electron, for Windows and Mac), from the repository
`alfredang/lahlahopc` (named `lahlahopc_windows` until 30 Dec 2026; this repository is `alfredang/tialahlahopc`, before that
`lahlahopc`). A Workforce feature added to one of the two is added to the other, and both follow
`docs/WORKFORCE-SPEC.md` word for word.

This repository is public. Keep client names, staff names and private business facts out of it.

Read `tia_lahlahopc/CLAUDE.md` before changing the Mac app, and `PlannerApp/CLAUDE.md` before changing the iPhone
app. They hold the gotchas (CloudKit, signing, notarising, names that must not change).

## The two apps must stay in sync (owner's rule, 30 Dec 2026)

`tialahlahopc` (this repository) and `lahlahopc` (`alfredang/lahlahopc`, local `~/projects/tertiary/mobile/Windows/lahlahopc`)
are one product in two codebases. **Every new feature and every fix is shared across the two apps.**

- Write the feature once in `docs/WORKFORCE-SPEC.md`, then build it in both. The spec file is byte-identical in the two
  repositories: check with `cmp`.
- Before calling a change done, look at the same place in the other app and make the change there too. If the other app
  does not have that part, say so plainly in the notes and to the owner.
- Release both together, and update the versions in both READMEs, both repository descriptions and the TMS software entry
  (LahLah OPC only; TIA LahLah OPC is never on the TMS).
- Only company-only customizations of TIA LahLah OPC stay here (for example the Company systems connector), and the notes say so.

## Commands

```bash
# After adding or removing a Swift file, or changing project.yml: regenerate both projects
xcodegen generate && (cd tia_lahlahopc && xcodegen generate)

# iPhone app, simulator build
xcodebuild -project PlannerApp.xcodeproj -scheme PlannerApp -configuration Debug \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO

# Mac app, Debug build
cd tia_lahlahopc && xcodebuild -project TIALahLahOPC.xcodeproj -scheme TIALahLahOPC -configuration Debug build

# Mac app, signed and notarised DMG (takes over 10 minutes; output in tia_lahlahopc/dist/)
./tia_lahlahopc/build-dmg.sh
```

### Tests

The regression tests are single Swift files in `scripts/`. Each compiles a few source files with its test file into
a command-line program, with no simulator. **The exact run line is the comment at the top of each file.** The main one:

```bash
# Workforce engine: prints "OK: N checks passed"
xcrun swiftc -D DEBUG -parse-as-library \
  PlannerApp/Workforce/Workforce{JSON,Models,Schedule,Providers,MCP,Store,Engine,Roster,Live,Flow,Samples,Teams,Goals,Assistant,Files,Readable,Outputs,Slides,SkillShop,MemoryFile,Sound,Accounts,OwnAccounts,MemoryRules,MemoryTidy,Defaults,SampleFolder,SampleFiles,Prompts,OntologyScan,Training,A2A}.swift \
  scripts/test-workforce.swift -o /tmp/lahlah-workforce-tests && /tmp/lahlah-workforce-tests
```

Because a test names its source files, the files in that list must compile without SwiftUI views or app singletons.
Put pure logic there and views elsewhere. A new spec section gets its test vectors in `scripts/test-workforce.swift`.

UI tests for the iPhone app: `xcodebuild test -project PlannerApp.xcodeproj -scheme PlannerApp -destination 'platform=iOS Simulator,name=<device>'`.

## Architecture

### Code sharing

The Mac target compiles `tia_lahlahopc/` plus the shared folders of `PlannerApp/` (`Models`, `Services`, `Theme`,
`Workforce`). Anything in `PlannerApp/Workforce/` runs on the phone and the Mac, so it cannot use AppKit. Mac-only
pages are in `tia_lahlahopc/Views/` (files named `WF…` are Workforce pages) and Mac-only services in
`tia_lahlahopc/Services/`.

### Two data stores

- **Planner data** (to-dos, lists, appointments, pages): SwiftData synced with CloudKit. A model change needs the
  CloudKit steps in `tia_lahlahopc/CLAUDE.md`. A Debug build without `-seedSampleData` reads and writes live data.
- **Workforce data** (the company, people, agents, teams, projects, tasks, memory): one JSON document, the team
  file `Application Support/Workforce/workforce-state.json`, handled by `WorkforceStore` and merged across devices
  by `metaAt`. `WorkforceDoc` in `WorkforceModels.swift` is its shape. Unknown fields are kept (`extra`), and a
  field that is empty is left out of the file, so older and newer apps can share one file.

### The Workforce (one-person company)

The model, from `docs/WORKFORCE-SPEC.md`:

- Company (profile, goals, ontology, memory) → Projects → Tasks (the smallest unit of work).
- Org chart → Teams → Humans and Agents. The CEO is a human, and only a human makes the org chart.
- A team has a type that decides how it works on a task: hub and spoke, Kanban or A2A.

The main parts:

- `WorkforceEngine` runs an agent: it builds the system prompt (company, CEO, ontology, memory, skills), calls the
  model through `WorkforceProviders` (several wire formats), runs tools (built in, and MCP through `WorkforceMCP`),
  hands over to other members, and records a `WFRun`. Runs are the Executions pages.
- Memory has four levels (company, project, team, agent). Agents read it through tools when they need it, not all
  at once in the prompt.
- `WorkforceLive.swift` holds pure functions that turn runs into what the pages draw (steps, standing, team shape,
  workflow boxes). Views only draw.
- `tia_lahlahopc/Services/MacJobs.swift` is the scheduler for jobs (agentic workflows). Jobs are in
  `Application Support/Planner/Jobs/` (`jobs.json` plus one instruction file per job). The app rewrites these files,
  so edit them only while the app is closed.
- Channels (`AgentChannels.swift`, `TelegramBot.swift`, `WhatsAppLink.swift`) carry messages between the owner's
  phone and an agent. Connectors (`MacConnectors.swift`, `GoogleWorkspace.swift`, `GitHubTools.swift`) give agents
  tools.
- `HermesBridge.swift` handles the `planner://` commands that outside agents and scripts use to read and change
  planner data and jobs.

### Names that must not change

The app was renamed from Planner to LahLah OPC, but only display names changed. The bundle id, the `planner://`
scheme, the `Application Support/Planner` folder and the `Planner id:` calendar marker stay, or sync and agents break.

## Working rules for this repository

- Write the spec section in `docs/WORKFORCE-SPEC.md` first, with test vectors, then the code, then the checks.
- Debug pictures use sample data only: launch arguments such as `-seedSampleData YES`, `-workforceStarterTeam YES`
  and `-debugSidebar <page>` (see `tia_lahlahopc/CLAUDE.md`).
- Release of the Mac app: bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `tia_lahlahopc/project.yml`,
  add the version's line to `tia_lahlahopc/CLAUDE.md`, then run `build-dmg.sh`.
- API keys and tokens are in the Keychain, never in the team file, an export, a log or this repository.
