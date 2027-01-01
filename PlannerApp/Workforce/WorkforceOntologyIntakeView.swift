import SwiftUI
import Security

/// The token of the ontology intake (spec section 26) in the Keychain group that the owner's apps share. iPhone and
/// iPad only: on the Mac there is no sender, and every page that arrives is asked about.
@MainActor
enum WFIntakeToken {
    #if os(iOS)
    /// The team's prefix and the shared group, as in `PlannerApp.entitlements`.
    private static let group = "GU9WTSTX9M." + WFOntologyIntake.keychainGroup

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: WFOntologyIntake.keychainService,
         kSecAttrAccount as String: WFOntologyIntake.keychainAccount, kSecAttrAccessGroup as String: group]
    }

    /// The token, made the first time. Nil when the Keychain refuses: the app then asks about every page.
    @discardableResult
    static func current() -> Data? {
        #if DEBUG
        // A run on sample data keeps nothing in the Keychain; `-ontologyIntakeKey <base64url>` gives it a token to try with.
        if Workforce.isDemo { return UserDefaults.standard.string(forKey: "ontologyIntakeKey").flatMap(WFOntologyIntake.bytes(ofKey:)) }
        #endif
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        if SecItemCopyMatching(lookup as CFDictionary, &found) == errSecSuccess, let data = found as? Data, data.count == WFOntologyIntake.tokenBytes { return data }
        var bytes = [UInt8](repeating: 0, count: WFOntologyIntake.tokenBytes)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let token = Data(bytes)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = token
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? token : nil
    }
    #else
    static func current() -> Data? { nil }
    #endif
}

/// Receives the ontology intake address (spec section 26) on iPhone, iPad and Mac. A page with this device's key is
/// saved at once; any other is shown to the CEO first. The rules are `WFOntologyIntake`; any other address is left
/// to whoever else listens.
struct WFOntologyIntakeReceiver: ViewModifier {
    /// Called after a page was saved, for an app that has the Company Ontology page to open.
    var saved: () -> Void = {}

    @State private var message = ""
    @State private var from = ""
    @State private var showing = false
    /// The page the CEO is asked about.
    @State private var asked: WFOntologyIntake.Request?

    func body(content: Content) -> some View {
        content
            // The token is there before the first page is sent.
            .task { WFIntakeToken.current() }
            .onOpenURL { url in
                guard let request = WFOntologyIntake.request(url) else { return }
                let store = Workforce.shared.store
                if WFOntologyIntake.verified(request, token: WFIntakeToken.current()) { save(request, verified: true) }
                else if WFOntologyIntake.check(request, in: store.doc.ontology).saved { (showing, asked) = (false, request) }
                else { tell(WFOntologyIntake.check(request, in: store.doc.ontology), from: "") }
            }
            .alert(message, isPresented: $showing) {
                Button("OK", role: .cancel) {}
            } message: {
                if !from.isEmpty { Text("From \(from).") }
            }
            .sheet(isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } })) {
                if let request = asked { question(request) }
            }
    }

    private func save(_ request: WFOntologyIntake.Request, verified: Bool) {
        let outcome = Workforce.shared.store.intake(request)
        tell(outcome, from: verified ? request.from : "")
        if outcome.saved { saved() }
    }

    private func tell(_ outcome: WFOntologyIntake.Outcome, from: String) {
        (message, self.from, showing) = (outcome.message, from, true)
    }

    private func question(_ request: WFOntologyIntake.Request) -> some View {
        let replaces = Workforce.shared.store.doc.ontology.contains { $0.title.lowercased() == request.title.lowercased() }
        return VStack(alignment: .leading, spacing: 12) {
            Text(WFOntologyIntake.question).font(.headline)
            Text(request.title).font(.title3.weight(.semibold)).accessibilityIdentifier("ontologyIntake.title")
            Label(WFOntologyIntake.sender(request), systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
                .accessibilityIdentifier("ontologyIntake.sender")
            if replaces { Text(WFOntologyIntake.replaces).font(.subheadline).foregroundStyle(.secondary) }
            ScrollView {
                Text(WFOntologyIntake.preview(request)).font(.callout).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(minHeight: 120)
            Text("Your agents read every page of the ontology. Add it only when you sent it yourself.").font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Don't add", role: .cancel) { asked = nil }.accessibilityIdentifier("ontologyIntake.no")
                Spacer()
                Button("Add") {
                    asked = nil
                    save(request, verified: false)
                }
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("ontologyIntake.add")
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 480, height: 420)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .interactiveDismissDisabled()
    }
}

extension View {
    /// Takes in pages for the Company Ontology that another app of the owner sends (spec section 26).
    func ontologyIntake(saved: @escaping () -> Void = {}) -> some View { modifier(WFOntologyIntakeReceiver(saved: saved)) }
}
