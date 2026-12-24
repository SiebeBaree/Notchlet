import Foundation
@testable import Notchlet
import Testing

struct AgentWaitRulesTests {
    private func message(_ tag: String, _ pid: String = "4242", _ bundle: String = "",
                         json: String) -> AgentHookMessage?
    {
        AgentWaitRules.parse(Data("\(tag) \(pid) \(bundle)\n\(json)".utf8))
    }

    @Test func claudeStopIsFinishedAndPromptClears() {
        let stop = message("claude-code", "4242", "com.t3tools.t3code", json: """
        {"session_id":"abc","cwd":"/tmp","transcript_path":"/tmp/abc.jsonl","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"Done"}
        """)
        #expect(stop == AgentHookMessage(
            provider: .claudeCode, sessionID: "abc", pid: 4242, bundleID: "com.t3tools.t3code", folder: "/tmp",
            transcript: "/tmp/abc.jsonl", effect: .wait(.finished)
        ))
        let prompt = message(
            "claude-code",
            json: #"{"session_id":"abc","hook_event_name":"UserPromptSubmit","prompt":"go"}"#
        )
        #expect(prompt?.effect == .clear)
        let end = message(
            "claude-code",
            json: #"{"session_id":"abc","hook_event_name":"SessionEnd","session_end_reason":"other"}"#
        )
        #expect(end?.effect == .clear)
    }

    @Test func claudePausedForASubagentIsNotFinished() {
        func effect(_ tasks: String) -> AgentHookEffect? {
            message("claude-code", json: """
            {"session_id":"abc","hook_event_name":"Stop","last_assistant_message":"waiting","background_tasks":[\(tasks)],"session_crons":[]}
            """)?.effect
        }
        let shell = #"{"id":"bcrz8b2d2","type":"shell","status":"running","description":"Dev server","command":"pnpm dev"}"#
        let subagent = #"{"id":"a60938af0","type":"subagent","status":"running","description":"Probe","agent_type":"general-purpose"}"#
        let workflow = #"{"id":"w1","type":"workflow","status":"running","description":"Review"}"#
        #expect(effect(subagent) == .ignore)
        #expect(effect(workflow) == .ignore)
        #expect(effect("\(shell),\(subagent)") == .ignore)
        #expect(effect(shell) == .wait(.finished))
        #expect(effect("") == .wait(.finished))
    }

    @Test func claudeNotificationsOnlyCountWhenSomeoneHasToAnswer() {
        func effect(_ type: String) -> AgentHookEffect? {
            message("claude-code", json: """
            {"session_id":"abc","hook_event_name":"Notification","notification_type":"\(type)","message":"m"}
            """)?.effect
        }
        #expect(effect("permission_prompt") == .wait(.needsInput))
        #expect(effect("elicitation_dialog") == .wait(.needsInput))
        #expect(effect("agent_needs_input") == .wait(.needsInput))
        #expect(effect("quota_auto_resume_stale") == .wait(.needsInput))
        #expect(effect("quota_auto_resume_fired") == .clear)
        #expect(effect("auth_success") == .ignore)
        #expect(effect("idle_prompt") == .ignore)
    }

    @Test func onlyALimitCountsAsStopped() {
        func effect(_ error: String) -> AgentHookEffect? {
            message("claude-code", json: """
            {"session_id":"abc","cwd":"/tmp","hook_event_name":"StopFailure","error":"\(error)"}
            """)?.effect
        }
        #expect(effect("rate_limit") == .wait(.stopped))
        #expect(effect("server_error") == .ignore)
    }

    @Test func codexEvents() {
        func effect(_ event: String) -> AgentHookEffect? {
            message("codex", json: #"{"session_id":"t1","cwd":"/tmp","hook_event_name":"\#(event)","turn_id":"u"}"#)?
                .effect
        }
        #expect(effect("Stop") == .wait(.finished))
        #expect(effect("PermissionRequest") == .ignore)
        #expect(effect("UserPromptSubmit") == .clear)
        #expect(effect("Interrupt") == .clear)
        #expect(effect("PreToolUse") == .ignore)
    }

    @Test func cursorRunningClaudesHooksIsIgnored() {
        // Cursor reads Claude Code's settings.json hooks and fires them
        // with its own payload, so the script's tag says claude-code.
        #expect(message("claude-code", json: """
        {"conversation_id":"c9","session_id":"c9","hook_event_name":"Stop","cursor_version":"1.9"}
        """) == nil)
    }

    @Test func opencodeEvents() {
        func effect(_ json: String) -> AgentHookEffect? {
            message("opencode", json: json)?.effect
        }
        #expect(effect(#"{"type":"session.idle","properties":{"sessionID":"s1"}}"#) == .wait(.finished))
        #expect(effect(#"{"type":"permission.asked","properties":{"id":"p","sessionID":"s1","permission":"bash"}}"#)
            == .wait(.needsInput))
        #expect(effect(#"{"type":"session.status","properties":{"sessionID":"s1","status":{"type":"busy"}}}"#) ==
            .clear)
        #expect(effect(#"{"type":"session.status","properties":{"sessionID":"s1","status":{"type":"idle"}}}"#)
            == .wait(.finished))
        #expect(effect(#"{"type":"session.deleted","properties":{"sessionID":"s1"}}"#) == .clear)
        #expect(effect(#"{"type":"message.updated","properties":{"sessionID":"s1"}}"#) == .ignore)
    }

    @Test func malformedMessagesAreDropped() {
        #expect(AgentWaitRules.parse(Data("claude-code 12\n".utf8)) == nil)
        #expect(AgentWaitRules.parse(Data("claude-code\n{}".utf8)) == nil)
        #expect(message("claude-code", json: #"{"hook_event_name":"Stop"}"#) == nil)
        #expect(message("claude-code", "notapid", json: #"{"session_id":"a","hook_event_name":"Stop"}"#) == nil)
    }

    @Test func emptyBundleIsNoHost() {
        let parsed = message("codex", "77", "", json: #"{"session_id":"a","hook_event_name":"Stop"}"#)
        #expect(parsed?.bundleID == nil)
        #expect(parsed?.pid == 77)
    }

    @Test func focusClearsTheHostOrAnyTerminalWhenUnknown() {
        let hosted = AgentWait(
            provider: .codex,
            sessionID: "a",
            kind: .finished,
            host: "com.t3tools.t3code"
        )
        #expect(AgentWaitRules.clears(hosted, activated: "com.t3tools.t3code"))
        #expect(!AgentWaitRules.clears(hosted, activated: "com.mitchellh.ghostty"))
        let orphan = AgentWait(provider: .codex, sessionID: "b", kind: .finished, host: nil)
        #expect(AgentWaitRules.clears(orphan, activated: "com.mitchellh.ghostty"))
        #expect(AgentWaitRules.clears(orphan, activated: "com.jetbrains.WebStorm"))
        #expect(!AgentWaitRules.clears(orphan, activated: "com.apple.Safari"))
        // Looking at an agent that ran out of its limit gets it no further.
        let stopped = AgentWait(provider: .codex, sessionID: "c", kind: .stopped, host: "com.t3tools.t3code")
        #expect(!AgentWaitRules.clears(stopped, activated: "com.t3tools.t3code"))
    }
}
