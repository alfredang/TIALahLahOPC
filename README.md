# LahLah OPC — AI Workforce, Planner & Calendar for iOS, macOS, Windows & Android

**OPC = One Person Company.** LahLah OPC lets one person run a company with a team of **AI agents
and people**: build the team, draw the org chart, set up each agent (name, role, instructions,
manager, tools, skills, model, schedules, webhooks) and hand out work in three ways — **Hub and
Spoke**, **Kanban** or **A2A**. The same app keeps your **to-dos, appointments, calendar and
projects**. On iPhone and iPad they sync through your private iCloud.

**This repository (`tialahlahopc`)** holds the iPhone and iPad app and TIA LahLah OPC, our company's own native Mac edition.
**LahLah OPC for Windows and Mac**, the app to download, is in [lahlahopc](https://github.com/alfredang/lahlahopc).

| App | Latest version | Where |
|---|---|---|
| TIA LahLah OPC (native Mac, our company's own) | **4.44** (build 128, 1 Jan 2027) | `tia_lahlahopc/` here; not offered for download |
| LahLah OPC for iPhone and iPad | **4.4** on the App Store; 4.8 (build 64) sent to App Review on 1 Jan 2027 | `PlannerApp/` here |
| LahLah OPC for Windows and Mac | **4.34.0** (1 Jan 2027) | [lahlahopc](https://github.com/alfredang/lahlahopc) |

The two apps are kept in step: a feature added to one is added to the other.

Formerly LahLah OPC and Tertiary Planner. Your tasks, appointments and lists are unchanged.

<a href="https://apps.apple.com/app/id6785397240">
  <img src="https://toolbox.marketingtools.apple.com/api/badges/download-on-the-app-store/black/en-us?releaseDate=1751500800" alt="Download on the App Store" height="54">
</a>
&nbsp;
<a href="https://github.com/alfredang/lahlahopc/releases/latest/download/LahLah-OPC.dmg">
  <img src="https://img.shields.io/badge/%EF%A3%BF%20Download%20for%20Mac-DMG-2C2C2C?style=for-the-badge" alt="Download for Mac (DMG)" height="54">
</a>
&nbsp;
<a href="https://github.com/alfredang/lahlahopc/releases/latest/download/LahLah-OPC-Setup.exe">
  <img src="https://img.shields.io/badge/Download%20for%20Windows-EXE-0078D4?style=for-the-badge" alt="Download for Windows (EXE)" height="54">
</a>
&nbsp;
<a href="https://play.google.com/store/apps/details?id=com.tertiaryinfotech.tertiaryplannerapp">
  <img src="https://img.shields.io/badge/Get%20it%20on-Google%20Play-34A853?style=for-the-badge&logo=googleplay&logoColor=white" alt="Get it on Google Play" height="54">
</a>

| Platform | Get it | Source |
|---|---|---|
| iPhone / iPad | [App Store](https://apps.apple.com/app/id6785397240) (version 4.4; 4.8 is in App Review since 1 Jan 2027) | this repo (`PlannerApp/`) |
| Mac | [LahLah-OPC.dmg](https://github.com/alfredang/lahlahopc/releases/latest/download/LahLah-OPC.dmg), **version 4.34.0** (1 Jan 2027): macOS 13 or newer, Apple silicon and Intel. Open it and drag the app onto **Applications** (signed and notarized). The same app as on Windows | [lahlahopc](https://github.com/alfredang/lahlahopc) |
| Windows | [LahLah-OPC-Setup.exe](https://github.com/alfredang/lahlahopc/releases/latest/download/LahLah-OPC-Setup.exe), **version 4.34.0** (1 Jan 2027) (unsigned: Windows SmartScreen asks you to confirm) | [lahlahopc](https://github.com/alfredang/lahlahopc) |
| Android | [Google Play](https://play.google.com/store/apps/details?id=com.tertiaryinfotech.tertiaryplannerapp) (version 4.0: an earlier planner, without the company, CEO and workflow pages) | [lahlahopc_android](https://github.com/alfredang/lahlahopc_android) |

The links always give the newest release, and the version you have is at the foot of the app's sidebar.

**On a Mac with version 4.2 or older?** Since 4.3 the Mac download is the same app as on Windows. It keeps its
data in a new place and does not sync with iCloud, so export your team from the old app first:
[how to move](https://github.com/alfredang/lahlahopc#moving-from-the-earlier-mac-app).

The iPhone and iPad apps share one private iCloud database. A team moves between devices as a file
(**Settings ▸ Export team file**): all the apps read the same `workforce.json` ([format](docs/WORKFORCE-SPEC.md)).

## Key features (Mac and Windows 4.5)

- **Live team view**: watch the agents work, hand tasks to each other and finish, step by step.
- **Org chart** you build by dragging, with as many layers as you like: add members, draw the lines and
  give out connectors on the chart.
- **People and AI agents, or AI agents only**: start a company with you as the CEO at the top, or
  with an AI Chief of Staff at the top.
- **Projects and tasks**: to-dos, appointments and pages grouped by project, which agents can read
  and add to.
- **Schedules, webhooks and calendar**: run an agent every day, week or hour, or when another
  system calls its webhook; see everything with a date on the calendar.
- **Multi-agent orchestration**: Hub and Spoke, Kanban or A2A.
- **Each agent has its own role, soul and memory**: a role and instructions, a soul (who the agent
  is, imported from or exported to a `soul.md` file) and notes it saves with the `remember` tool
  and reads on its next run.
- **Model choices**: OpenAI GPT-6.2 Sol, GPT-6.3 Astra, GPT-6.1 Terra and GPT-6 Luna; Claude
  Opus 5.6, Sonnet 5.6, Haiku 5.5 and Fable 5.2; DeepSeek Flash (DeepSeek-V4.1-Flash-1214) and
  V4 Pro. You use your own API key, kept in the Mac Keychain or encrypted on Windows.
- **AI models in one minute (4.2)**: Settings ▸ AI models lists Claude, OpenAI and DeepSeek with
  the key status, **Enter key**, **Remove key**, **Test key** and a **Get a key** link; other
  providers are under **More providers**. Pick a **default model for new agents** (kept per
  device) and, if you want, **use this model for all AI agents** after a confirmation.
- **Skills and tools**: attach skills (instructions) and connectors (MCP servers) to an agent.
- **Company**: write the name, mission, vision and business once and every agent reads it.
- **See the flow**: **Work ▸ History** draws who gave which task to whom, and each answer going
  back to the agent that asked, up to you.

### Start a company in five minutes

1. Install the app (Mac DMG or Windows EXE above) and open **Work**.
2. Choose a start: **people and AI agents**, **AI agents only**, or a **sample company**:
   Kopi Kakis, a made-up coffee brand with people and AI agents, or Drama Mama, a made-up micro
   drama studio with 16 AI agents. Planner items are only added when the planner is empty. With a
   team in place, **Settings ▸ Team file ▸ Load a sample company** replaces it.
3. In **Company**, write the name, mission, vision and a few lines about the business. In
   **Settings ▸ AI models**, add an API key
   for Claude, OpenAI or DeepSeek (**Get a key** opens the provider's page), press **Test key**,
   and choose the default model for new agents (Claude Haiku 5.5 unless you change it).
4. Add agents from a role template (Chief of Staff, Strategy, Market Research, Product
   Development, Customer Service, Marketing, Sales, Finance), then edit each one's role, soul and
   model.
5. Give the coordinator a task, or add cards to the board.

![LahLah OPC on iPhone — CEO Update, Agents with their status, and Workflows](docs/workforce.png)

![LahLah OPC for Mac and Windows — the live team at work: one agent writes while the others wait or are done](docs/live-team.png)

## AI Workforce

- 🧭 **Six bottom tabs (iPhone and iPad, from 4.3)** — **Company** (Company Profile, CEO Update, CEO Calendar, CEO Notes),
  **Workforce** (All, Humans, Agents, Teams, Org chart; the chart turns an iPhone on its side), **Project** (Projects, Tasks, Work), **Routines**
  (Scheduled Jobs), **Workflows** (every scheduled workflow with its steps, and Executions) and **Settings**. Archive, Feedback and About are in the ⋯ menu.
- 🏠 **CEO Update (iPhone and iPad)** — the app opens here: three numbers (AI agents, projects, pending tasks), what your
  agents reported after their work, **Key reminders** (overdue items,
  today's appointments, critical and high-priority to-dos and the next seven days, worked out on your device)
  and **Key opportunities** (your team's latest opportunity scan, with a button to ask for a new one).
- 🟢 **Active, Stopped and onboarding** — every agent shows **Active** (green) or **Stopped** (red). You can
  stop an agent, make it active again or terminate it. **Agent onboarding** has the agent read your company
  pages and answer Confirmed; it is the first row of the agentic workflows. **Start onboarding** on an agent's own
  page does the same for that one agent.
- 🧑‍🤝‍🧑 **Team of agents and people** — the **Workforce** tab (Team & Agents on Mac) lists your AI
  agents and your people. On first use you choose how to start: people and AI agents, AI agents
  only, or a sample company.
- ⚙️ **Every agent is configurable** — name, role, system prompt (instructions), manager, tools,
  skills, model, schedules and webhooks, plus which built-in tools (planner, board) it may use.
- 🌳 **Org chart you can edit** — see who reports to whom, tap a member to move them under
  another manager, and pick the coordinator.
- 🤝 **Three ways to work together**
  - **Hub and Spoke** — give one task to the coordinator; it splits the work and hands the parts
    to its direct reports, then puts the answers together.
  - **Kanban** — put cards on a board (Triage, To do, Running, Blocked, Review, Done). The
    coordinator triages new cards and each agent works through the ones assigned to it.
  - **A2A** — agents message each other directly to finish a job, by the open
    [A2A protocol](https://github.com/a2aproject/a2a) 1.0: one conversation per task, and an agent can ask back. On the Mac
    (4.42) an agent made with other software can join a team, and other programs on the same Mac can reach your A2A teams,
    with an access token, when you turn it on.
- 🧠 **Your choice of model** — Claude, OpenAI, DeepSeek, GLM, Kimi, MiniMax or OpenRouter, with **your own
  API key** kept in the Keychain on your device. On the Mac an agent can also run on **Claude
  Code** with no key.
- 🔌 **Tools through MCP** — connect MCP servers (HTTP) and choose which agents may use them.
  Built-in tools let agents read and add your to-dos and appointments, add Kanban cards and hand
  work to each other.
- 📚 **Skills** — write a skill once (instructions for a kind of job) and share it between agents.
- ⏱️ **Schedules and webhooks** — run an agent on an interval, daily, weekly or by cron, and
  call a URL when a run finishes. On Mac and Windows another app can also start an agent through a local webhook.
  Schedules run while the app is open on a device with **Run agents on this device** on.
- 🧾 **Runs you can inspect** — every run is kept on your device with the steps it took, and each
  answer has a **Report a problem** button.
- 🔒 **Nothing is sent before you agree** — the first task shows what goes to which provider and
  asks. Requests go from your device straight to the provider you chose; there is no LahLah
  server in between.
- ☁️ **One team everywhere** — the team syncs between iPhone, iPad and Mac through iCloud, and
  exports to a file for Windows and Android.
- 📥 **Your Claude Code agents, on your phone (Mac)** — the Mac adds its staff agents in
  `~/.claude/agents` to the team and keeps a copy of each one's role, model, tools, skills and
  instructions there, so the iPhone and iPad show the same org chart and each agent's
  configuration. Other agent files are one step to import. If the Mac keeps an HR roster, its
  people join the chart too (name, job title, department and manager only). Switch it off in
  Team & Agents ▸ Settings.

## Planner, calendar and projects

- 📁 **Projects tab (iPhone and iPad)** — every project with its pending tasks and next date.
  Tap a project for its to-dos, appointments and pages; add, rename or delete one from the tab.
  A project is a list under **Projects**, so the Mac shows the same ones in its Projects section.
- 🗓️ **One Tasks page, three tabs** — **Tasks** (All Tasks · Pinned Tasks), **Appointments**
  (Today · Upcoming) and **Updates** sit as top tabs on a single page, so a list never mixes the
  two kinds. The month calendar is **CEO Calendar**, in the Company tab.
- ⏭️ **Upcoming, by date** — everything with a date, broken down into **Today**, **Tomorrow**
  and each day after, with anything overdue gathered on top. On the Mac, **CEO Appointments** has the tabs **Today** and
  **Upcoming**, each with its count, and lists what **CEO Calendar** shows on those days: the appointments by time, then
  the CEO's own tasks that have a date.
- 📅 **Month calendar** — each day's appointments are written right into the grid (with times
  on iPad and Mac), the selected day's agenda sits underneath, and a **List** view shows every
  appointment grouped by day, opened at today. Swipe (iPhone) or use the arrows to change
  month; long-press (iPhone) or double-click (Mac) a day to add an appointment there.
  Past appointments are coloured by outcome: **blue** when completed, **red** when missed.
- 🇸🇬 **Singapore public holidays** — marked on the calendar with their names in purple on a
  yellow day,
  including the observed Monday when a holiday falls on a Sunday. Dates come from the
  [Ministry of Manpower list](https://www.mom.gov.sg/employment-practices/public-holidays)
  (2025–2027), bundled so the calendar works offline. Days you've booked as a holiday (an
  appointment titled "Holiday …") are shaded light green on iPhone, iPad and Mac.
- 🎥 **Meeting links** — paste a Google Meet, Zoom or Teams link into an appointment's
  *Meeting link* field and a **Join meeting** button appears on it (calendar too); links
  already in the notes are picked up automatically. The link is kept in the notes, so it
  syncs everywhere, and it's included in the alerts and WhatsApp digests.
- ⏰ **Today's appointments alert (iPhone)** — a morning summary of the day's appointments
  (8 am by default, adjustable; quiet days stay quiet) plus an alert just before each of your
  own appointments (15 minutes by default, or at start / 5 / 30 / 60 minutes / off).
- 🔔 **Advance reminders** — a heads-up before anything with a date is due: 3 days ahead by
  default, or 1 day / 1 week. All alerts are local notifications, re-armed whenever items
  change (including iCloud edits from another device) and shown even while the app is open.
- 🎨 **Choose your look (iPhone)** — Light, Dark or System appearance, and nine accent
  colours (Ember by default, Indigo, Red, Blue, Green, Orange, Purple, Pink, Teal) in Settings ▸ Appearance.
  The Mac has its own Light/Dark toggle (⇧⌘D) and default in Settings.
- 📸 **Add appointments by chat (iPhone)** — tap **+** on Appointments or the Calendar and
  paste a screenshot of an email or invite, pick one from Photos, or say or type it. The text
  is read on-device (Vision) and Apple Intelligence drafts the title, date and time, end time,
  place and meeting link as a card to check — say *"add this to appointment"* (with the
  screenshot or after it) or tap **Add**. Follow-ups like *"make it 4pm"* change the draft; the
  classic form is one tap away. Added appointments go to your ticked calendars and the Mac.
- 💬 **Capture bar** — a chatbot-style bar at the bottom of the Tasks tab: type or dictate what
  you need and the assistant drafts a nicely worded entry and saves it instantly; the new row
  is the feedback, and the toolbar Undo takes it back.
- 🍎 **Apple Intelligence on-device** — on iOS/macOS 26+ devices with the system model, the
  assistant uses Apple's FoundationModels framework to classify and word entries; everywhere
  else it falls back to the deterministic parser. Both paths are fully local. Dates always
  come from the deterministic parser, and a date on a to-do is a deadline, not a promotion
  to appointment.
- ✍️ **Typo-tolerant titles** — the assistant fixes spelling as it writes an item
  ("sumit ato" → "Submit ATO"), but never adds words you didn't type.
- 🔁 **Change appointments by voice or text** — say or type *"move the Claude exam to 8pm"*
  or *"postpone UOB training to Friday"* and the existing appointment is changed instead of a
  new one being added. A time alone keeps the day; a day alone keeps the time.
- 🎙️ **Voice capture** — tap the mic, speak, and native speech-to-text transcribes it.
- ✏️ **Tap to edit** — tap any item to change its title, notes, type, date, list or assignee
  in the same form used to create it.
- 🔎 **Search** — find anything active by keyword across titles, notes, assignee and list
  name; words match in any order. Archived items are never searched.
- 👯 **Duplicate check** — spots the same title on the same day and offers to archive the
  extra copies, keeping the original. Multi-day courses (same title, different days) are
  left alone.
- 🎯 **Goals and Ideas are researched pages (Mac)** — say or type a goal or an idea in
  **Strategy ▸ Goals** or **Ideas** and the Nova agent reviews it, researches the web and writes it
  up with sources: review, market research, competitor analysis, features, recommendations,
  strategy, steps to implement, caveats. Each one shows in the pane as its rendered page, with a
  tab per goal or idea and a Reply box on every card, not as a to-do row. Goals are kept out of
  To-Do and reminders, and "by 2027" sets the target date. Pages reach the iPhone through Updates, and a list's pages (a client overview, the All
  Client Projects board) are shown first when you open it on iPhone or iPad; tap one to read it.
  Needs the Digital Workforce agents on the Mac.
- 🗂️ **Project boards (Mac)** — open a project folder under **Projects** and it shows an animated
  board instead of a list: where the project stands (health, who it's waiting on, the next date),
  a stage stepper, a Gantt timeline with today marked, a kanban of the work (Next, Waiting on
  others, To confirm, Done), the important client emails with links to the threads, and buttons
  for the project folders and pages. **Items** is one click away. It's built from the folder's own
  to-dos, appointments and pages, plus what the project agent knows; that stays on the Mac.
- 📁 **ATO folders show their status (Mac)** — folders under **ATO PROJECTS** are green for a
  successful application, brown for ongoing and red for rejected. Change one from its menu.
- 🗂 **Your own lists and sub-lists** — create, rename, nest and delete lists ("Clients" ▸
  each client); a parent list shows its own items plus everything in its sub-lists. Move an
  item to another list from its menu (iPhone) or by dragging it onto the sidebar (Mac).
- 🔽 **Collapse & expand** — fold a group shut with its chevron, or collapse/expand every
  list at once from the Mac sidebar or the Manage Lists toolbar on iPhone.
- ↕️ **Drag to rearrange** — hold and drag to-dos, appointments and lists into any order; the
  custom order syncs across devices.
- 🚩 **To-Do priorities** — mark a to-do **Critical, High, Medium or Low** from the flag on
  its row, the edit form or its menu; to-dos sort by priority, and Critical and High are **pinned automatically**
  (lowering them unpins). Each level has its colour — **Critical red, High orange, Medium
  blue, Low green** — on the flag, the badge and every priority menu. The AI assistant can set
  it too.
- 📌 **Pin to top** — tap the pin on a row (or swipe right on iPhone); pinned entries float
  above the rest, and the **Pinned** view collects them.
- 🗑️ **Delete from the Calendar** — on iPhone, swipe an appointment left in the month view or
  the list and tap **Delete**; on Mac, click the trash icon at the top right of the appointment
  (or right-click ▸ Delete…) and confirm. It leaves LahLah OPC on every device; the event in your
  Google or Apple calendar is left as it is.
- 👤 **Delegate with Assign to** — put someone's name on an item and it leaves your queue:
  the smart views show only your own work (unassigned, or assigned to you), while that
  person's list shows theirs. Set who "you" are in Settings ▸ Me.
- 📆 **Two-way Calendar sync** — keep appointments in step with the calendars you tick (for
  example a personal and a work Google account added in iOS Settings): each appointment is
  copied to all of them, and events from any of them come into LahLah OPC. Classes are read-only:
  LahLah OPC shows them but never creates, copies or edits a class event (classes and their Meet
  links come only from the training system). Google Meet links are kept exactly as they are; a
  copy never gets a new Meet. EventKit only, off until enabled.
- ❓ **"Did this happen?"** — an appointment that's over but never ticked asks instead of
  judging, with **Yes, it happened**, **Cancelled**, **Rescheduled** and **Reply / comment**.
  Cancelled crosses it out (with Undo); Rescheduled picks a new date and time, moves the
  appointment and its calendar event, and notes where it moved from. A comment opens right under the
  row, is saved in the appointment's notes and syncs to every device. On the Mac, **Atlas**
  (the Digital Workforce schedule agent) answers each comment on the spot: it checks Gmail,
  Calendar and LahLah OPC, says what to do next and saves any message as an unsent Gmail draft.
  Its answer appears under your comment on the iPhone too.
- ✅ **Follow-up actions** — add follow-up to-dos straight from an appointment; they show
  under it and in your To-Do queue.
- 📥 **Auto-archive** — checking off an item moves it to the Archive; uncheck to restore.
- ↩️ **Undo everywhere** — ⌘Z on the Mac, the Undo toolbar button on iPhone.
- ☁️ **iCloud sync** — SwiftData + CloudKit mirrors your data to your private iCloud database
  across iPhone, iPad and Mac, with a live sync status, last-sync time and **Sync Now** in
  Settings, plus a refresh button on the iPhone Calendar and report pages and pull-to-refresh
  on the Tasks, Schedule and Updates pages. The Schedule tab shows when the phone last synced, so stale data is easy to spot.
- 🖥 **LahLah OPC for Mac and Windows** — one app, the same on both, with the team, the live view of the work, the
  org chart and the planner. Its source and notes are in
  [lahlahopc](https://github.com/alfredang/lahlahopc). `tia_lahlahopc/` here is TIA LahLah OPC,
  our company's own native Mac edition with the same Workforce features. It is not offered for download; the Mac notes
  below are about it. In both, Connectors, Skills and Channels are cards, three in a row, Projects and Agentic Workflows
  have a Cards or List switch, tasks are apart from appointments, and each task shows its executions. In the Mac edition
  the side-panel assistant (Claude Code or Codex) reads the Company Ontology as files, so it looks where a page says
  before it searches mail, calendar or disk, and a Company systems connector lets agents read the company's own
  systems (LMS/TMS, storefront, HRMS) over their APIs: read only, on the paths the owner lists, keys in the Keychain.
- 💚 **WhatsApp digests (Mac)** — today's appointments at 8 am and tomorrow's at 3 pm (times
  adjustable), sent automatically over the app's own WhatsApp link (else Telegram) or opened in WhatsApp
  for you to send. Set the recipient number in Settings — none is built in.
- 🤖 **Agent panel (Mac)** — a collapsible right-hand panel (⌥⌘T), laid out like LahLah Video's,
  with a switch for **Claude Code and Codex**. They are chats: activity ticks as they work,
  **New chat** and earlier chats, **Full access** or **Ask only**, a model menu and a mic. A
  header button switches them to their terminal interface
  ([SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)). Ask in plain language —
  *"add buy milk tomorrow"*, *"move the n8n task to AI-LMS-TMS"*, *"mark it done"* — and the agent
  edits your plan through a local command bridge (a file inbox the open window answers), reading
  live state from an auto-maintained JSON snapshot. **The agent cannot delete your data by
  default:** `delete` archives instead and deleting a list is refused; opt in via
  Settings ▸ Agent safety. Speak with LahLah Voice, or hold right ⌥.
- 📎 **Files and folders in the chat (Mac)** — press **+** in the chat box and choose **Files and photos…** or **Folder…**,
  drop them on the panel, or paste a picture. The agent reads text, code, tables, PDF, Word, PowerPoint, Excel and
  pictures, and saves its results in the attached folder. It sees only what you attach, and asks before it replaces a file.
- 🎬 **A deck, a picture and a video from any agent (Mac)** — with a folder attached, ask an agent for a pitch deck and it
  saves a PowerPoint file; ask for a social post and it draws a PNG; ask for a short video and it saves an MP4 of up to
  90 seconds, with the words of each scene said by the Mac's own voice over music the app makes itself. "Open it" opens
  the file with its own app, and "open LinkedIn" opens an https page in your browser after you say yes. A page an agent
  draws runs no script and loads nothing from the web.
- 🧩 **Skills from skills.sh (iPhone + Mac)** — on the Skills page, **Add from skills.sh…** takes `owner/repo`, a skills.sh
  or GitHub link, or the `npx skills add` line, and lists the skills found. Only text is read: the SKILL.md and the text
  files in the skill's folder; nothing is run. On the Mac you
  can also ask an agent in the chat to add one: it asks you first.
- 👥 **Group chat (Mac)** — **New group chat…** in the AI assistant's menu: tick the agents, pick the lead, and the chat
  shows what each agent answered, with its name and avatar, before the lead's answer.
- 📚 **Prompt Library (4.40 on the Mac)** — the CEO keeps prompt templates with `{{blanks}}`, fills them in a form and sends the
  finished prompt to an agent or a team. Fifteen starter templates, and the Mac can bring in the instructions of its scheduled jobs.
- 🔎 **A Company Ontology that keeps learning (4.44 on the Mac)** — a scan reads email, calendar, documents with meeting minutes
  and transcripts, accounts in QuickBooks, work already done in the app, and files you choose. It uses reading tools only, after the
  CEO authorises it, and can run on a schedule. It proposes pages; nothing enters the ontology until the CEO accepts it.
- 🔁 **Ontology re-training every month (4.44 on the Mac)** — every agent goes through the Company Ontology again on a day of the
  month that you choose. An agent that missed it is flagged in red on its card and its page, with **Re-train now**.
- 🗓️ **CEO Appointments and CEO Calendar (4.40 on the Mac)** — Today and Upcoming in one page, with appointments and the CEO's own tasks.
- 🔔 **Alerts and reminders on the phone (4.40 on the Mac, 4.8 on iPhone)** — each new alert and reminder of CEO Update comes to the
  iPhone as a notification with a number on the app's icon.
- 🧹 **A memory that keeps what matters (4.39 on the Mac, 4.8 on iPhone)** — each agent has its own memory, each project
  and team a shared one, and the company one that every agent reads. On the Mac an agent reads each memory once a day and
  removes or merges what is out of date, repeated or too small to matter; instructions and kept entries are never touched,
  and what went can be put back for 30 days (Company Memory). Agents look back after a task that failed and save what
  to do differently. Each agent has a switch **Use its own memory** and a **Delete all memory** button, and on the Mac its
  memory is also a file of its own, `AGENTS.md`, that you can edit by hand.
- 🧰 **Company defaults and badges (4.39 on the Mac, 4.8 on iPhone)** — **Company Setting ▸ Agents** has the company's
  **default tools and skills**: every agent has them, switched on, and you switch one off for a single agent on its page.
  An agent can leave the connectors of its Claude or ChatGPT account alone and use only what you connected in the app.
  Every agent has a **badge ID** (A0001, A0002, …) that is never given twice; a deleted agent is listed as resigned.
- 🧠 **memory.md (iPhone + Mac)** — **Export memory.md…** and **Import memory.md…** in an agent's editor move its
  memory between agents, devices and the Windows app.
- 🪪 **An agent's page in six groups (iPhone + Mac)** — **Profile** (name, avatar, persona, instructions, a
  conversational style and a voice choice), **AI Model** (model, knowledge, tokens per day and by agent, providers),
  **Memory** (its own memory, what it learnt by itself, its rules, the project memory), **Tools & Skills**, **Channels**
  and **Routines**.
- 🧭 **The Mac's sidebar** — Company ends with **AI Providers** and **Company Setting**; **Archive** is in Work, after
  Tasks; **Routines** holds **Scheduled Jobs**, where a job is made and timed; Workflows holds **Agentic Workflows**.
  The CEO part is **CEO Update**, **CEO Goals**, **CEO Appointments** (tabs Today and Upcoming), **CEO Calendar** and
  **CEO Notes**, in this order.
- 🔌 **Connectors in groups (Mac)** — Ready to connect is sorted into Google, Microsoft, Communication, Productivity,
  Documents and files, Design, Payments, Research and web, Developer and data. LahLah Voice, LahLah Drama and LahLah Video
  are cards that download the app.
- 🌗 **Theme** — Dark, Light or System in Settings, Light at first; on the Mac a switch in the top bar sets it too.
- 📰 **Updates and Logs (iPhone + Mac)** — **Updates** holds only the briefs and weekly updates
  you act on (Morning Brief, Business Brief, and the weekly strategy, project, HR and AI-news
  updates); every other agent report is in **Logs** so it doesn't distract. On iPhone these are the
  Morning Brief | Updates | Logs tabs. Reports are newest first and grouped by day. Reply
  under any card, from either device; on the Mac the agent that wrote the report answers right
  away, and every reply is handed to the agents' next run. Replies synced in from the other
  device appear under their card, and a brief re-published on the Mac reloads on the iPhone;
  pull down (or tap ↻) on a report to fetch the latest from iCloud.
- 🧑‍💼 **Digital Workforce (Mac)** — each agent's profile, an org chart laid out like the Human
  Workforce chart (one column per lead, compact cards that expand to show what the agent owns, its
  schedule and model and a chat button; full-screen window; a who-owns-what table below), a chat with any agent, and an **Agent Jobs** view of every background job on the Mac
  (the Digital Workforce scheduler, Hermes and OpenClaw cron, WhatsApp reminders). Each agent shows
  with its role, e.g. **Atlas CSO**, **Muse CMO**. Reports, item pages and claude.ai artifacts open
  in LahLah OPC's own page window, where report Reply boxes work.
- 👥 **Human Workforce and Trainers (Mac only)** — opening **Human Workforce** shows a horizontal
  staff and intern org chart, and **Trainers** a concise trainer directory (sorted by recent
  classes, with certification and skill tags and search). Every staff member, intern and trainer has
  their own folder, which opens straight to their overview page, the way an agent's folder opens its
  profile. Links open the matching HR record in your browser, and a trainer's evidence folder, CV or
  certificates in Finder and Preview. The pages are built on the Mac by the HR agent from your HRMS
  and LMS/TMS and **stay on the Mac**: they are never synced to iCloud or published, because they
  hold personal details.
- 💬 **Channels (Mac)** — chat with your agents from your phone: a Telegram bot for each agent, or one
  WhatsApp link they share. Only you are answered, and an agent asks there before it sends or changes something.
- 🧠 **Memory and learning** — agents remember what you tell them, share what you want from everyone, and look
  back after a longer task to save a better way of working. A memory has four tabs: Instructions, Facts,
  Preferences and Commitments. You can read, change or lock all of it. Old notes are deleted after the time you
  choose (6 months at first), and what you mark **Keep** stays.
- 🧰 **An allow list for each agent** — choose the tools and skills an agent may use, and switch each one on or off.
- 💬 **Feedback & About** — WhatsApp feedback, developer info and version; in the ⋯ menu on iPhone and iPad.

## Tech Stack

![Swift](https://img.shields.io/badge/Swift-5-FA7343?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-iOS%2017+-0071E3?logo=apple&logoColor=white)
![SwiftData](https://img.shields.io/badge/SwiftData-CloudKit-1B72E8?logo=icloud&logoColor=white)
![Speech](https://img.shields.io/badge/Speech-on--device-5856D6?logo=apple&logoColor=white)
![XcodeGen](https://img.shields.io/badge/XcodeGen-project.yml-2C2C2C)

- **UI:** SwiftUI, Human Interface Guidelines, SF Symbols, Dynamic Type; user-selectable
  Light/Dark/System appearance and accent colour. The Mac app has the
  design, structure and type sizes of LahLah OPC; both apps use the system font.
- **Persistence & sync:** SwiftData with automatic CloudKit mirroring (private database).
- **Voice:** `SFSpeechRecognizer` + `AVAudioEngine` (prefers on-device recognition); the audio
  engine is created lazily so no microphone prompt appears until dictation is actually used.
- **Intelligence:** `IntentAssistant` uses Apple's on-device **FoundationModels** (Apple
  Intelligence, iOS 26+) for intent classification and title wording, falling back to
  `SmartParser` (`NSDataDetector` + `NaturalLanguage`). Dates always come from the
  deterministic parser so clock math never hallucinates. `AppointmentExtractor` does the same
  for pasted invites and screenshots: the model picks the date *phrases*, each must appear
  verbatim in the source, and `SmartParser` turns them into the date (send stamps like
  "5:52 PM (4 hours ago)" are skipped).
- **Notifications:** `UserNotifications` local alerts only — advance reminders, the morning
  summary and per-appointment alerts, kept under iOS's 64-pending-request limit.
- **Project:** generated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen).
  The app icons are drawn by `scripts/icon/make_icon.swift`.

## Architecture

```
PlannerApp/                             — iOS app + code shared with the Mac target
├── CLAUDE.md                           — notes for AI coding agents (build, release, gotchas)
├── App/        PlannerApp.swift        — @main, SwiftData + CloudKit container,
│                                         foreground notification presenter
├── Models/     PlannerItem.swift       — CloudKit-safe model (task | appointment)
│               PlannerList.swift       — user-created list (items kept on delete)
│               PlannerCategory.swift   — smart views (To-Do, Pinned, Today, Upcoming…)
│               DaySections.swift       — Upcoming's by-date grouping (Overdue first)
│               SingaporeHolidays.swift — MOM public-holiday table for the calendars
│               MeetingLink.swift       — find/set an appointment's video-meeting link
│               ManualOrder.swift       — synced drag-rearrange ordering helper
│               AppointmentComments.swift — "Reply / comment" lines + agent answers in notes
│               FollowUpActions.swift   — follow-up to-dos linked to an appointment
│               AgentUpdates.swift      — synced agent reports (AgentReport) + replies
│               ReportPresentation.swift — report titles and ordering
│               ListHierarchy.swift     — nested sub-list outline + drag-to-nest logic
│               ChatMessage.swift       — assistant conversation turn
├── Services/   IntentAssistant.swift   — on-device Apple Intelligence drafting (26+)
│               SmartParser.swift       — deterministic date/time + intent parsing
│               SpeechRecognizer.swift  — native speech-to-text (cross-platform)
│               ReminderScheduler.swift — advance "N days before" alerts; rebuilds all alerts
│               TodayAlerts.swift       — morning summary + alert before each appointment
│               CalendarSync.swift      — mirrors appointments into the system Calendar
│               CloudSyncStatus.swift   — iCloud account + last-sync status, Sync Now
│               PlannerCommand.swift    — assistant command router (15 verbs, on-device)
│               DuplicateAudit.swift    — same-list, same-title, same-day duplicate detection
│               ModelUndoSupport.swift  — system undo/redo for all SwiftData changes
├── Theme/      Theme.swift             — colour tokens, accent themes, appearance choice
├── Workforce/  WorkforceModels.swift   — team file (workforce.json): members, skills, MCP
│                                         servers, schedules, webhooks, board, coordinator rule
│               WorkforceEngine.swift   — runs agents: Hub and Spoke, Kanban, A2A, tool loop
│               WorkforceProviders.swift — Claude, OpenAI, DeepSeek, GLM, Kimi, MiniMax, OpenRouter
│               WorkforceMCP.swift      — MCP client (streamable HTTP)
│               WorkforceStore.swift    — load/save, iCloud key-value sync and merge, export
│               WorkforceSchedule.swift — when a schedule is due
│               WorkforcePlatform.swift — Keychain keys, planner tools, device settings
│               WorkforceRoster.swift   — members mirrored from a Mac's Claude Code agents and
│                                         HR roster (claudeProfile), merged into the team
│               WorkforceHomeView, WorkforceTeamViews, WorkforceSetupViews — the Workforce UI
└── Views/      MainTabView (tabs: Workforce, Projects, Tasks, Schedule; More menu),
                WorkforceHomeDashboard (Home: KPIs, org chart, key reminders, key opportunities),
                ProjectsView, TodoListView (Tasks: Tasks | Appointments | Updates), CalendarView
                (Schedule: month grid + list), ArchiveView, AddItemView, ListsManagerView
                (+ ListDetailView), RemindersSettingsView (Settings), ItemRow,
                FollowUpActionsView, UpdatesView,
                VoiceCaptureView, AssistantChatView (not currently shown), FeedbackView,
                AboutView

tia_lahlahopc/                          — macOS desktop edition (DMG)
├── CLAUDE.md                           — notes for AI coding agents (build, release, gotchas)
├── App/        PlannerMacApp.swift     — @main, same schema + iCloud container
├── Services/   WorkforceMac.swift      — Claude Code runner, local webhook listener,
│                                         import of Claude Code agents
│               WorkforceRosterReader.swift — reads the staff agents and the HR roster for
│                                         the team mirror
│               HermesBridge.swift      — command bridge (file inbox/outbox) + JSON state
│                                         snapshot + the agents' AGENTS.md workspace
│               WhatsAppReminders.swift — daily WhatsApp digests of appointments
│               AppearanceController.swift — Light/Dark/System for the Mac app
│               UpdatesSync.swift       — agent reports → iCloud; replies → the agents
│               AppointmentAgent.swift  — Atlas answers appointment comments
│               ItemResearcher.swift    — Nova researches goals and ideas into pages
│               ATOStatus.swift         — ATO folder status: green, brown or red
│               ProjectBoard.swift      — a project's board file (projects/*.json) and loader
│               MeetingOpener.swift     — Join meeting opens a new browser window
│               AgentRoster.swift       — the agents in ~/.claude/agents and what each owns
│               FollowUpDigest.swift    — Critical and overdue to-dos for the follow-up digest
│               ListNames.swift         — list-name rules for the agent bridge
│               AgentChat.swift         — chat sessions with an agent
│               PowerSettings.swift     — daily wake / power-on schedule
└── Views/      MacRootView.swift       — sidebar: smart views + user lists + sync badge
                MacPlannerPane.swift    — item list (Appointments by day) + capture bar
                MacResearchPagesView.swift — Goals and Ideas shown as their rendered pages
                ProjectBoardView.swift  — project board: stages, Gantt, kanban, emails
                MacCalendarPane.swift   — month grid / list calendar with holidays
                MacTerminalPanel.swift  — agent panel: Claude Code / Codex tabs,
                                          one agent active at a time
                VoiceNote.swift         — voice-note bar under the agent terminal
                MacBrowserPanel.swift   — page window (reports, replies, sign-in popups)
                MacUpdatesPane.swift    — Updates and Logs feeds, grouped by day
                MacSchedulePane.swift   — every scheduled background job on this Mac
                MacAgentProfileView.swift, MacAgentChatView.swift,
                DigitalWorkforceArtifactView.swift — agent profiles, org chart, chat
                HumanWorkforceChartView.swift — Human Workforce and Trainers charts
                LahLahVoiceLink.swift   — mic button: dictate to the agent with LahLah Voice
                MacSettingsPane.swift   — owner, appearance, WhatsApp, agent safety
                WFGoalView.swift        — CEO Goals: each goal as a loop (evaluate, plan, approve, act, review)
                WFGoalPictureView.swift — the moving picture of that loop at the top of CEO Goals

PlannerAppUITests/                      — iOS UI tests (tabs, Home, Projects, More menu, appointment edits,
                                          calendar swipe-to-delete, Workforce team, org chart, Kanban, runs, About links)

tia_lahlahopc/build-dmg.sh              — Release build of the company edition → signed, notarized DMG
scripts/test-*.swift                    — standalone regression tests (capture-bar edits,
                                          follow-up actions, goal and idea research,
                                          project boards, planner backup, the Workforce engine)
scripts/embed-samples.py                — writes the two sample companies into WorkforceSamples.swift
scripts/icon/make_icon.swift            — draws the iOS + Mac app icons
docs/WORKFORCE-SPEC.md                  — the workforce.json format shared by all four apps
                                          (sections 25–29: CEO Notes board, Company Ontology, agentic
                                          workflows, shared chat bots, agent onboarding; 30–35: tasks apart
                                          from appointments, executions per task, a task's own page,
                                          projects assigned to a team, cards and the Cards or List switch)
CLAUDE.md                               — notes for Claude Code: commands, tests and the big picture
```

## Getting Started

```bash
# Requirements: Xcode 16+ (iOS 17 SDK), XcodeGen (brew install xcodegen)
xcodegen generate
open PlannerApp.xcodeproj
```

Build & run on the **iPhone 17 Pro** simulator, or select your device.

### Tests

```bash
# UI tests (iOS simulator)
xcodebuild test -project PlannerApp.xcodeproj -scheme PlannerApp \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

# Standalone regression tests (no simulator) — the run line is at the top of each file
head -6 scripts/test-capture-edits.swift scripts/test-follow-up-actions.swift scripts/test-item-researcher.swift \
  scripts/test-project-board.swift scripts/test-workforce.swift scripts/test-channels.swift
```

### Enabling iCloud sync on a device

The default device build installs with **local storage**. To turn on iCloud sync:

1. In Xcode → **Settings → Accounts**, add your Apple ID (Apple Developer Program team).
2. Select the **PlannerApp** target → **Signing & Capabilities**; Xcode registers the
   **iCloud** + **Push Notifications** capabilities declared in `PlannerApp.entitlements`
   and creates the `iCloud.com.tertiaryinfotech.plannerapp` container.
3. Ensure `CODE_SIGN_ENTITLEMENTS` points at `PlannerApp/PlannerApp.entitlements` in `project.yml`,
   then rebuild.

## Permissions

The app requests **Microphone** and **Speech Recognition** access only when you first use voice
capture (transcription prefers Apple's on-device engine), **Notifications** for the reminders
and today's-appointment alerts, and **Calendar** access only if you turn on calendar mirroring.

## Privacy

Planner data stays on your device and in your private iCloud. Planner intelligence runs on
device. AI agents are different: when you give an agent work, the task and what it needs are sent
from your device to the AI provider you chose, with your own API key, after you agree. Nothing
passes through a LahLah server. [Privacy Policy](https://www.tertiaryinfotech.com/privacy) ·
[Terms of Use](https://www.tertiaryinfotech.com/terms) (both linked from the About page).

## Acknowledgements

- [Lucide](https://lucide.dev) icons (ISC licence, in `tia_lahlahopc/LUCIDE-LICENSE.txt`)

Developed by **Tertiary Infotech Academy Pte Ltd** — [tertiaryinfotech.com](https://www.tertiaryinfotech.com)

---

🤖 Built with [Claude Code](https://claude.com/claude-code)
