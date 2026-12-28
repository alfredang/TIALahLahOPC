// Tests for the shared chat channels (docs/WORKFORCE-SPEC.md, section 28): what each service sends, read into a message.
// Run: xcrun swiftc -parse-as-library PlannerApp/Workforce/WorkforceJSON.swift tia_lahlahopc/Services/ChannelParse.swift scripts/test-channels.swift -o /tmp/lahlah-channel-tests && /tmp/lahlah-channel-tests
import Foundation

@main
struct ChannelTests {
    static func main() throws {
        var failed = 0, count = 0
        func check(_ passed: Bool, _ name: String) { count += 1; if !passed { failed += 1; print("FAILED: \(name)") } }
        func json(_ text: String) -> JSONValue { (try? JSONValue.parse(text)) ?? .null }

        let dm = json(#"{"channel_id":"7","content":"hi","author":{"id":"42","username":"sam"}}"#)
        check(ChannelParse.discord(dm, me: "1") == ChannelMessage(from: "42", address: "7", text: "hi", name: "sam"), "Discord: a direct message")
        check(ChannelParse.discord(json(#"{"guild_id":"9","channel_id":"7","content":"hi","author":{"id":"42"}}"#), me: "1") == nil, "Discord: a server message is nothing")
        check(ChannelParse.discord(json(#"{"channel_id":"7","content":"hi","author":{"id":"42","bot":true}}"#), me: "1") == nil, "Discord: a bot is nothing")
        check(ChannelParse.discord(dm, me: "42") == nil, "Discord: its own message is nothing")

        check(ChannelParse.slack(json(#"{"type":"message","channel_type":"im","user":"U1","channel":"D1","text":"hi"}"#)) == ChannelMessage(from: "U1", address: "D1", text: "hi"), "Slack: a direct message")
        check(ChannelParse.slack(json(#"{"type":"message","channel_type":"im","user":"U1","channel":"D1","text":"hi","bot_id":"B1"}"#)) == nil, "Slack: a bot is nothing")
        check(ChannelParse.slack(json(#"{"type":"message","channel_type":"im","user":"U1","channel":"D1","text":"hi","subtype":"message_changed"}"#)) == nil, "Slack: an edit is nothing")
        check(ChannelParse.slack(json(#"{"type":"message","channel_type":"channel","user":"U1","channel":"C1","text":"hi"}"#)) == nil, "Slack: a public channel is nothing")

        let post = #"{"event":"posted","data":{"channel_type":"D","sender_name":"@sam","post":"{\"user_id\":\"u2\",\"channel_id\":\"c1\",\"message\":\"hi\",\"type\":\"\"}"}}"#
        check(ChannelParse.mattermost(json(post), me: "u1") == ChannelMessage(from: "u2", address: "c1", text: "hi", name: "sam"), "Mattermost: a direct message")
        check(ChannelParse.mattermost(json(post), me: "u2") == nil, "Mattermost: its own post is nothing")
        check(ChannelParse.mattermost(json(post.replacingOccurrences(of: #""channel_type":"D""#, with: #""channel_type":"O""#)), me: "u1") == nil, "Mattermost: a public channel is nothing")

        check(ChannelParse.signal(json(#"{"jsonrpc":"2.0","method":"receive","params":{"envelope":{"sourceNumber":"+6591234567","dataMessage":{"message":"hi"}}}}"#)) == ChannelMessage(from: "+6591234567", address: "+6591234567", text: "hi"), "Signal: a message")
        check(ChannelParse.signal(json(#"{"jsonrpc":"2.0","method":"receive","params":{"envelope":{"sourceNumber":"+65","dataMessage":{"message":"hi","groupInfo":{"groupId":"g"}}}}}"#)) == nil, "Signal: a group is nothing")
        check(ChannelParse.signal(json(#"{"jsonrpc":"2.0","result":{},"id":"1"}"#)) == nil, "Signal: an answer to a call is nothing")

        let sync = json(#"{"next_batch":"s2","rooms":{"invite":{"!new:x":{}},"join":{"!a:x":{"timeline":{"events":[{"type":"m.room.message","sender":"@ceo:x","content":{"msgtype":"m.text","body":"hi"}},{"type":"m.room.message","sender":"@bot:x","content":{"msgtype":"m.text","body":"mine"}},{"type":"m.room.member","sender":"@ceo:x","content":{}}]}}}}}"#)
        let read = ChannelParse.matrix(sync, me: "@bot:x")
        check(read.messages == [ChannelMessage(from: "@ceo:x", address: "!a:x", text: "hi")] && read.invites == ["!new:x"] && read.next == "s2", "Matrix: messages, invites and where to go on")

        let long = (1...300).map { "Line \($0) of a long report." }.joined(separator: "\n")
        let parts = ChannelParse.parts(String(long.prefix(4_500)), limit: 2_000)
        check(parts.count == 3 && parts.allSatisfy { $0.count <= 2_000 } && parts.joined() == String(long.prefix(4_500)) && parts[0].hasSuffix("\n"), "Parts: cut at line ends, and joined they are the text")
        check(ChannelParse.parts("short", limit: 2_000) == ["short"] && ChannelParse.parts(String(repeating: "x", count: 4_100), limit: 2_000).map(\.count) == [2_000, 2_000, 100], "Parts: short and unbroken text")

        print(failed == 0 ? "OK: \(count) checks passed" : "\(failed) of \(count) checks FAILED")
        exit(failed == 0 ? 0 : 1)
    }
}
