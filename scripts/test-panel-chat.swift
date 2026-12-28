// The agent panel's chat: parsing Claude Code / Codex output and the arguments for a turn.
// Run: xcrun swiftc -parse-as-library tia_lahlahopc/Services/PanelChatStream.swift scripts/test-panel-chat.swift -o /tmp/planner-panel-chat-tests && /tmp/planner-panel-chat-tests
import Foundation

@main
struct PanelChatTests {
    static var failures = 0
    static func check(_ ok: Bool, _ name: String) {
        if !ok { failures += 1; print("FAIL: \(name)") }
    }

    static func main() {
        var turn = PanelChatTurn(messages: [PanelChatMessage(role: .user, text: "add milk")])
        for line in [
            #"{"type":"system","subtype":"init","session_id":"abc-1"}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"On "}}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"On it."}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"\"/x/Planner/Hermes/planner\" 'add?title=Milk'"}}]}}"#,
            #"{"type":"assistant","parent_tool_use_id":"t1","message":{"content":[{"type":"text","text":"sub-agent"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Added."}]}}"#,
            #"{"type":"result","subtype":"success","session_id":"abc-1"}"#,
        ] { PanelChatStream.claude(line).forEach { turn.apply($0) } }
        check(turn.session == "abc-1" && turn.finished, "session kept, turn finished")
        check(turn.messages.map(\.text) == ["add milk", "On it.", "Added."], "bubbles: \(turn.messages.map(\.text))")
        check(turn.messages.last?.steps == ["Updating your plan: add"], "plan step: \(turn.messages.last?.steps ?? [])")
        check(!turn.messages.contains { $0.live }, "nothing left live")

        // A message sent while Claude Code works: it is taken in and the same turn goes on.
        var steered = PanelChatTurn(messages: [PanelChatMessage(role: .user, text: "tidy up"), PanelChatMessage(role: .agent, text: "", live: true)], owed: 1)
        let heard = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"x"}]}}"#
        let toolResult = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#
        let result = #"{"type":"result","subtype":"success","session_id":"abc-1"}"#
        check(PanelChatStream.claude(heard) == [.heard] && PanelChatStream.claude(toolResult).isEmpty, "a typed message is heard, a tool result is not")
        PanelChatStream.claude(heard).forEach { steered.apply($0) }
        steered.apply(.step("Reading a file"))
        steered.add("and send it at 9")
        check(steered.owed == 1 && steered.messages.map(\.role) == [.user, .agent, .user, .agent] && steered.messages.last?.live == true, "message added mid-run: \(steered.messages.map(\.role))")
        steered.apply(.text("Half way."))
        PanelChatStream.claude(result).forEach { steered.apply($0) }
        check(!steered.finished, "a reply that ends before the new message is taken in does not end the turn")
        PanelChatStream.claude(heard).forEach { steered.apply($0) }
        steered.apply(.text("Done, at 9."))
        PanelChatStream.claude(result).forEach { steered.apply($0) }
        check(steered.finished && steered.messages.map(\.text) == ["tidy up", "", "and send it at 9", "Half way.", "Done, at 9."], "steered bubbles: \(steered.messages.map(\.text))")
        let typed = PanelChatStream.line("say \"hi\"\nnow")
        check(typed.hasSuffix("\n") && typed.dropLast().firstIndex(of: "\n") == nil && typed.contains(#"say \"hi\"\nnow"#), "one JSON line for a message: \(typed)")
        check(PanelChatStream.arguments(claude: true, access: .full, model: "", session: nil).contains("--replay-user-messages"), "claude reads messages as they come")
        check(!PanelChatStream.arguments(claude: false, access: .full, model: "", session: nil).contains("--input-format"), "codex is given one message")

        var codex = PanelChatTurn(messages: [])
        for line in [
            #"{"type":"thread.started","thread_id":"01a-2"}"#,
            #"{"type":"item.started","item":{"type":"command_execution","command":"ls"}}"#,
            #"{"type":"item.completed","item":{"type":"agent_message","text":"Done."}}"#,
            #"{"type":"turn.completed"}"#,
        ] { PanelChatStream.codex(line).forEach { codex.apply($0) } }
        check(codex.session == "01a-2" && codex.messages.map(\.text) == ["Done."], "codex turn")
        check(codex.messages.first?.steps == ["Running: ls"], "codex step")

        var failed = PanelChatTurn(messages: [PanelChatMessage(role: .agent, text: "", live: true)])
        failed.apply(.done(ok: false, error: "boom"))
        check(failed.messages.map(\.role) == [.error], "empty reply dropped, error shown")

        let full = PanelChatStream.arguments(claude: true, access: .full, model: "sonnet", session: "abc-1")
        check(full.contains("bypassPermissions") && full.suffix(2) == ["--resume", "abc-1"], "claude full + resume")
        let ask = PanelChatStream.arguments(claude: true, access: .ask, model: "", session: "--dangerous")
        check(!ask.contains("bypassPermissions") && !ask.contains("--resume") && !ask.contains("--model"), "claude ask")
        let c = PanelChatStream.arguments(claude: false, access: .ask, model: "gpt-6.1-terra", session: "01a-2")
        check(Array(c.prefix(3)) == ["exec", "resume", "01a-2"] && c.last == "-", "codex resume")
        check(c.contains("sandbox_mode=\"read-only\""), "codex ask is read-only")
        check(PanelChatStream.failure("Please run /login", code: 1).contains("not signed in"), "sign-in message")

        print(failures == 0 ? "All panel chat tests passed." : "\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
