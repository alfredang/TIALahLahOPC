import CoreImage.CIFilterBuiltins
import SwiftUI

/// The Channels page: chatting with the agents from the CEO's phone. A Telegram bot for each agent, and
/// one WhatsApp link that several agents share.
struct WFChannelsView: View {
    @Environment(Workforce.self) private var workforce
    @State private var connecting: WFMember?
    @State private var disconnecting: WFMember?
    @State private var endingWhatsApp = false
    @State private var number = ""
    @State private var sharedValues: [String: String] = [:]
    @State private var endingShared: SharedChannelKind?
    /// The channel whose details are open under the cards: "telegram", "whatsapp" or a shared kind's raw value.
    @State private var open: String? = UserDefaults.standard.string(forKey: "debugChannel")

    private var channels: AgentChannels { .shared }
    private var agents: [WFMember] { workforce.store.doc.members.filter { $0.isAgent && $0.enabled } }

    var body: some View {
        WFPage(intro: "Chat with your agents from your phone. They answer only you, use the same memory and tools as here, and ask in the chat before they send, change or delete something. This Mac must be on and awake.") {
            // A channel is a card, three in a row, like a connector. Details opens it under the cards, with every agent connected there.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 180), spacing: 10, alignment: .top), count: 3), alignment: .leading, spacing: 10) {
                channelCard("telegram", "Telegram", about: "Every agent gets its own bot, so each one is a separate chat.",
                            tag: telegramMembers.isEmpty ? nil : "\(telegramMembers.count) connected", members: telegramMembers)
                channelCard("whatsapp", "WhatsApp", about: "One linked number that the agents you choose share.",
                            tag: channels.settings.whatsApp.isOn ? "Connected" : nil, members: members(channels.settings.whatsApp.memberIds, on: channels.settings.whatsApp.isOn))
                ForEach(SharedChannelKind.allCases) { kind in
                    let own = channels.shared(kind)
                    channelCard(kind.rawValue, kind.title, about: "One bot that the agents you choose share. Text only.",
                                tag: own.map { _ in sharedTag(kind) }, members: members(own?.memberIds ?? [], on: own != nil))
                }
            }
            .accessibilityIdentifier("channels.cards")
            if let open {
                let connected = open == "telegram" ? telegramMembers : open == "whatsapp" ? members(channels.settings.whatsApp.memberIds, on: channels.settings.whatsApp.isOn)
                    : members(SharedChannelKind(rawValue: open).flatMap { channels.shared($0) }?.memberIds ?? [], on: true)
                WFPageHeader(open == "telegram" ? "Telegram" : open == "whatsapp" ? "WhatsApp" : SharedChannelKind(rawValue: open)?.title ?? "")
                WFPageCard {
                    Text("Agents connected").font(.ll(.callout, .semibold))
                    if connected.isEmpty { Text("No agent is connected here yet.").font(.ll(.callout)).foregroundStyle(LL.muted) }
                    WFFlow(spacing: 12) {
                        ForEach(connected) { member in
                            HStack(spacing: 6) {
                                WFAvatar(member: member, size: 22)
                                Text(member.displayName).font(.ll(.callout))
                            }
                        }
                    }
                }
                .accessibilityIdentifier("channels.connectedAgents")
                if open == "telegram" {
                    Text("You can send text, photos and files.").font(.ll(.callout)).foregroundStyle(LL.muted)
                    if agents.isEmpty { WFPageCard { Text("No agents yet. Add one on the Agent page first.").foregroundStyle(LL.muted) } }
                    ForEach(agents) { telegram($0) }
                } else if open == "whatsapp" {
                    whatsApp
                } else if let kind = SharedChannelKind(rawValue: open) {
                    Text("Start a message with a name to choose the agent.").font(.ll(.callout)).foregroundStyle(LL.muted)
                    shared(kind)
                }
            }
            WFPageCard {
                Text("Not possible from a desk computer").font(.ll(.body, .semibold))
                Text("\(WebhookOnlyChannels.names.joined(separator: ", ")) deliver messages only to a public web address, which this Mac does not have. They would need a server of your own on the internet.")
                    .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .llPage("Channels")
        .sheet(item: $connecting) { TelegramConnector(member: $0) }
        .confirmationDialog("Disconnect \(disconnecting?.displayName ?? "this agent") from Telegram?", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }), titleVisibility: .visible, presenting: disconnecting) { member in
            Button("Disconnect", role: .destructive) { channels.disconnect(member.id) }
        } message: { _ in Text("The bot stops answering. The bot itself stays in your Telegram account; you can delete it with BotFather.") }
        .confirmationDialog("Disconnect \(endingShared?.title ?? "")?", isPresented: Binding(get: { endingShared != nil }, set: { if !$0 { endingShared = nil } }), titleVisibility: .visible, presenting: endingShared) { kind in
            Button("Disconnect", role: .destructive) { channels.disconnect(kind) }
        } message: { _ in Text("The bot stops answering and its token is removed from this Mac. The bot itself stays in the service.") }
        .confirmationDialog("Disconnect WhatsApp?", isPresented: $endingWhatsApp, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await channels.stopWhatsApp() } }
        } message: { Text("This Mac is removed from the linked devices of your WhatsApp account.") }
    }

    // MARK: Cards

    private var telegramMembers: [WFMember] { agents.filter { channels.settings.telegram[$0.id] != nil } }
    private func members(_ ids: [String], on: Bool) -> [WFMember] { on ? agents.filter { ids.contains($0.id) } : [] }
    private func sharedTag(_ kind: SharedChannelKind) -> String {
        switch channels.sharedStates[kind] {
        case .on: channels.shared(kind)?.owner == nil ? "Waiting for you" : "Connected"
        case .failed: "Not working"
        default: "Connecting…"
        }
    }

    /// One channel: icon and name, whether it is connected, who is on it, and Details.
    private func channelCard(_ id: String, _ title: String, about: String, tag: String?, members: [WFMember]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LLIcon("message-square", size: 18).foregroundStyle(LL.emberInk)
                Text(title).font(.ll(.body, .semibold)).foregroundStyle(LL.ink).lineLimit(1)
                Spacer(minLength: 0)
                WFTag(tag ?? "Not connected").fixedSize()
            }
            Text(about).font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            Text(members.isEmpty ? "No agent connected." : members.count > 3 ? "\(members.count) agents connected." : "Connected: \(members.map(\.displayName).joined(separator: ", ")).")
                .font(.ll(size: 12.5)).foregroundStyle(LL.muted).lineLimit(2)
            Spacer(minLength: 4)
            HStack {
                Spacer(minLength: 0)
                Button(open == id ? "Hide details" : "Details") { open = open == id ? nil : id }.llButton(prominent: open == id)
                    .accessibilityLabel("\(open == id ? "Hide details of" : "Details of") \(title)")
                    .accessibilityIdentifier("channels.details.\(id)")
            }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(open == id ? LL.ember : LL.hairline, lineWidth: open == id ? 1.5 : 1))
    }

    // MARK: Telegram

    @ViewBuilder
    private func telegram(_ member: WFMember) -> some View {
        let link = channels.settings.telegram[member.id]
        WFPageCard {
            HStack(spacing: 10) {
                WFAvatar(member: member, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(member.displayName).font(.ll(.body, .semibold))
                    Text(link.map { "@\($0.bot)" } ?? (member.role.isEmpty ? "Not connected" : member.role)).font(.ll(.caption)).foregroundStyle(LL.muted).textSelection(.enabled)
                }
                Spacer()
                if link != nil { state(member) } else {
                    Button("Connect") { connecting = member }.llButton().accessibilityIdentifier("channels.telegram.\(member.displayName)")
                }
            }
            if let link {
                if case .failed(let problem) = channels.bots[member.id] { Text(problem).font(.ll(.callout)).foregroundStyle(LL.danger) }
                if link.chatId == nil { pairing(member) } else {
                    Toggle("Send the results of its scheduled jobs here", isOn: Binding(get: { link.sendsScheduled }, set: { channels.setSendsScheduled($0, telegram: member.id) }))
                        .toggleStyle(.checkbox)
                }
                HStack(spacing: 8) {
                    if link.chatId != nil { Button("Pair another phone account") { channels.newCode(member.id) }.llButton() }
                    Button("Disconnect") { disconnecting = member }.llButton()
                }
                if link.chatId != nil, channels.codes[member.id] != nil { pairing(member) }
            }
        }
    }

    @ViewBuilder
    private func state(_ member: WFMember) -> some View {
        switch channels.bots[member.id] {
        case .on: WFTag(channels.settings.telegram[member.id]?.chatId == nil ? "Waiting for you" : "Connected")
        case .failed: WFTag("Not working")
        default: WFTag("Connecting…")
        }
    }

    /// The code that proves the phone is the CEO's.
    private func pairing(_ member: WFMember) -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            if let link = channels.pairingLink(member.id) {
                HStack(alignment: .top, spacing: 14) {
                    QRCode(text: link.absoluteString).frame(width: 128, height: 128)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Scan this with your phone and press Start.").font(.ll(.callout, .semibold))
                        Text("This tells \(member.displayName) that the chat is yours. Everyone else who writes to the bot gets no answer. Don't share the code: it works once, for 15 minutes.")
                            .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                        Link("Open in Telegram on this Mac", destination: link).font(.ll(.callout))
                    }
                }
            } else {
                HStack {
                    Text("The code has run out.").font(.ll(.callout)).foregroundStyle(LL.muted)
                    Button("New code") { channels.newCode(member.id) }.llButton()
                }
            }
        }
    }

    // MARK: Shared bots (spec section 28)

    @ViewBuilder
    private func shared(_ kind: SharedChannelKind) -> some View {
        let own = channels.shared(kind)
        WFPageCard {
            HStack(spacing: 10) {
                Text(kind.title).font(.ll(.body, .semibold))
                Spacer()
                if let own {
                    switch channels.sharedStates[kind] {
                    case .on: WFTag(own.owner == nil ? "Waiting for you" : "Connected")
                    case .failed: WFTag("Not working")
                    default: WFTag("Connecting…")
                    }
                    Button("Disconnect") { endingShared = kind }.llButton()
                }
            }
            if let own {
                if case .failed(let problem) = channels.sharedStates[kind] {
                    Text(problem).font(.ll(.callout)).foregroundStyle(LL.danger).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { channels.retry(kind) }.llButton()
                }
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    if let code = channels.sharedCodes[kind], code.until > Date() {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Send this code to the bot in a direct message:").font(.ll(.callout, .semibold))
                            Text(code.code).font(.system(size: 22, weight: .bold, design: .monospaced)).textSelection(.enabled).accessibilityIdentifier("channels.\(kind.rawValue).code")
                            Text("This tells the bot that the chat is yours. Everyone else who writes to it gets no answer. The code works once, for 15 minutes.")
                                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack {
                            if own.owner == nil { Text("The code has run out.").font(.ll(.callout)).foregroundStyle(LL.muted) }
                            Button(own.owner == nil ? "New code" : "Pair another account") { channels.newCode(kind) }.llButton()
                        }
                    }
                }
                Text("Who can be reached there").font(.ll(.callout, .semibold))
                WFFlow(spacing: 10) {
                    ForEach(agents) { member in
                        Toggle(member.displayName, isOn: Binding(get: { own.memberIds.contains(member.id) }, set: { on in
                            channels.change(kind) { link in
                                link.memberIds.removeAll { $0 == member.id }
                                if on { link.memberIds.append(member.id) }
                            }
                        }))
                        .toggleStyle(.checkbox)
                    }
                }
                Toggle("Send the results of their scheduled jobs here", isOn: Binding(get: { own.sendsScheduled }, set: { value in channels.change(kind) { $0.sendsScheduled = value } })).toggleStyle(.checkbox)
            } else {
                Text(kind.setup).font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(kind.fields) { field in
                    let text = Binding(get: { sharedValues["\(kind.rawValue).\(field.id)"] ?? "" }, set: { sharedValues["\(kind.rawValue).\(field.id)"] = $0 })
                    LabeledContent(field.label) {
                        if field.isSecret { SecureField(field.label, text: text, prompt: Text(field.hint)).labelsHidden().textFieldStyle(LLFieldStyle()) }
                        else { TextField(field.label, text: text, prompt: Text(field.hint)).labelsHidden().textFieldStyle(LLFieldStyle()) }
                    }
                }
                Button("Connect") {
                    channels.connect(kind, values: Dictionary(uniqueKeysWithValues: kind.fields.map { ($0.id, sharedValues["\(kind.rawValue).\(field($0))"] ?? "") }))
                    for field in kind.fields { sharedValues["\(kind.rawValue).\(field.id)"] = nil }
                }
                .llButton()
                .disabled(agents.isEmpty || kind.fields.contains { (sharedValues["\(kind.rawValue).\($0.id)"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty })
                .accessibilityIdentifier("channels.\(kind.rawValue)")
            }
        }
    }

    private func field(_ field: SharedChannelKind.Field) -> String { field.id }

    // MARK: WhatsApp

    private var whatsApp: some View {
        let own = channels.settings.whatsApp
        return WFPageCard {
            HStack(spacing: 10) {
                Text(whatsAppState).font(.ll(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if own.isOn { Button("Disconnect") { endingWhatsApp = true }.llButton() } else {
                    Button("Connect") { channels.startWhatsApp() }.llButton().disabled(own.memberIds.isEmpty || (!own.usesOwnChat && own.numbers.isEmpty)).accessibilityIdentifier("channels.whatsapp")
                }
            }
            if own.isOn, case .failed = channels.whatsApp.state { Button("Try again") { channels.startWhatsApp() }.llButton() }
            if case .scan(let code) = channels.whatsApp.state {
                HStack(alignment: .top, spacing: 14) {
                    QRCode(text: code).frame(width: 200, height: 200)
                    Text("On your phone: WhatsApp, Settings, Linked devices, Link a device. Then scan this code.").font(.ll(.callout)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("WhatsApp has no official way to do this for a personal account. LahLah OPC links as a device, like WhatsApp Web, through an unofficial library. There is a small risk that WhatsApp blocks the number, so a spare number is safer than your main one. Telegram has no such risk.")
                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            Picker("I write from", selection: Binding(get: { own.usesOwnChat }, set: { value in channels.changeWhatsApp { $0.usesOwnChat = value } })) {
                Text("My own chat with myself, on the linked number").tag(true)
                Text("Another number, to the linked number").tag(false)
            }
            .pickerStyle(.radioGroup)
            if !own.usesOwnChat {
                HStack {
                    TextField("Your number", text: $number, prompt: Text("Country code and number, such as 6591234567")).textFieldStyle(.roundedBorder).frame(maxWidth: 320).onSubmit(addNumber)
                    Button("Allow", action: addNumber).llButton().disabled(digits.count < 8)
                }
                ForEach(own.numbers, id: \.self) { one in
                    HStack {
                        Text("+\(one)")
                        LLDeleteButton(title: "Remove", label: "Remove +\(one)") { channels.changeWhatsApp { $0.numbers.removeAll { $0 == one } } }
                    }
                }
            }
            Text("Who can be reached there").font(.ll(.callout, .semibold))
            WFFlow(spacing: 10) {
                ForEach(agents) { member in
                    Toggle(member.displayName, isOn: Binding(get: { own.memberIds.contains(member.id) }, set: { on in
                        channels.changeWhatsApp { link in
                            link.memberIds.removeAll { $0 == member.id }
                            if on { link.memberIds.append(member.id) }
                        }
                    }))
                    .toggleStyle(.checkbox)
                }
            }
            Text("They share one chat. Start a message with a name, such as “\(agents.first?.displayName ?? "Nova"), what is on today?”. Without a name, the last one answers. Text only.")
                .font(.ll(.callout)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            Toggle("Send the results of their scheduled jobs here", isOn: Binding(get: { own.sendsScheduled }, set: { value in channels.changeWhatsApp { $0.sendsScheduled = value } })).toggleStyle(.checkbox)
        }
    }

    private var digits: String { number.filter(\.isNumber) }
    private func addNumber() {
        let new = digits
        guard new.count >= 8 else { return }
        channels.changeWhatsApp { if !$0.numbers.contains(new) { $0.numbers.append(new) } }
        number = ""
    }

    private var whatsAppState: String {
        switch channels.whatsApp.state {
        case .off: channels.settings.whatsApp.memberIds.isEmpty ? "Choose who can be reached, then connect" : "Not connected"
        case .installing: "Getting the WhatsApp library. This takes a minute the first time."
        case .starting: "Starting…"
        case .scan: "Scan the code with your phone"
        case .on(let number): "Connected as +\(number)"
        case .waiting: "Waiting for the network…"
        case .failed(let problem): problem
        }
    }
}

/// Asks for the token of an agent's own bot.
private struct TelegramConnector: View {
    var member: WFMember
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var problem = ""
    @State private var isBusy = false

    var body: some View {
        WFSheet(title: "Connect \(member.displayName) to Telegram", saveTitle: isBusy ? "Checking…" : "Connect", canSave: !isBusy && token.contains(":"), save: connect) {
            Section {
                Text("1. Open [BotFather](https://t.me/BotFather) in Telegram and send /newbot.\n2. Give the bot a name, such as \(member.displayName), and a username that ends in bot.\n3. Paste the token it gives you here.")
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Token", text: $token, prompt: Text("123456789:AA…")).accessibilityIdentifier("channels.token")
            } footer: {
                Text(problem.isEmpty ? "The token is kept on this Mac only. It is not in the team file or in iCloud." : problem).font(.ll(.footnote)).foregroundStyle(problem.isEmpty ? LL.muted : LL.danger)
            }
        }
    }

    private func connect() {
        isBusy = true
        problem = ""
        Task {
            do { try await AgentChannels.shared.connect(member.id, token: token); dismiss() } catch { problem = WorkforceEngine.text(of: error) }
            isBusy = false
        }
    }
}

private struct QRCode: View {
    var text: String
    var body: some View {
        if let image {
            Image(nsImage: image).interpolation(.none).resizable().scaledToFit().padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("QR code to scan with your phone")
        }
    }

    private var image: NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let code = filter.outputImage else { return nil }
        let picture = NSCIImageRep(ciImage: code), image = NSImage(size: picture.size)
        image.addRepresentation(picture)
        return image
    }
}
