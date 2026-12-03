package agent

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"homeport/internal/audit"
	"homeport/internal/crypto"
	"homeport/internal/sshpool"
	"homeport/internal/store"
)

func TestExtractToolCallsAndStreamFilter(t *testing.T) {
	var streamed strings.Builder
	em := &toolSafeDeltaEmitter{onDelta: func(s string) { streamed.WriteString(s) }}
	em.Push("I will check ")
	em.Push("the disk usage.<tool")
	em.Push(`_call>{"name":"execute_command","arguments":{"server_id":"srv-1","command":"df -h"}}</tool_call>`)
	clean, calls := em.Finish()

	if clean != "I will check the disk usage." {
		t.Fatalf("unexpected clean text: %q", clean)
	}
	if streamed.String() != "I will check the disk usage." {
		t.Fatalf("streamed text leaked tool tag: %q", streamed.String())
	}
	if len(calls) != 1 || calls[0].Name != "execute_command" {
		t.Fatalf("expected 1 execute_command tool call, got %+v", calls)
	}
}

func TestParseOpenCodeAndCursorJSONLines(t *testing.T) {
	ocLine := `{"type":"text","timestamp":1767036060000,"part":{"type":"text","text":"hello opencode"}}`
	txt, errMsg := parseOpenCodeJSONLine(ocLine)
	if errMsg != "" || txt != "hello opencode" {
		t.Fatalf("unexpected opencode parse: txt=%q err=%q", txt, errMsg)
	}

	// Cursor delta event (has timestamp_ms, empty model_call_id)
	curDelta := `{"type":"assistant","timestamp_ms":1711900000123,"message":{"role":"assistant","content":[{"type":"text","text":"chunk1"}]}}`
	d, res, cerr := parseCursorJSONLine(curDelta)
	if d != "chunk1" || res != "" || cerr != "" {
		t.Fatalf("unexpected cursor delta parse: d=%q res=%q err=%q", d, res, cerr)
	}

	// Cursor buffered flush before tool call (has model_call_id) -> must skip to prevent duplication
	curFlush := `{"type":"assistant","timestamp_ms":1711900000200,"model_call_id":"mc_1","message":{"role":"assistant","content":[{"type":"text","text":"chunk1"}]}}`
	d2, _, _ := parseCursorJSONLine(curFlush)
	if d2 != "" {
		t.Fatalf("expected duplicate cursor flush to be skipped, got %q", d2)
	}
}

func TestStoreUpgradeLLMProvidersConstraint(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	// Simulate legacy table with only 3 provider types
	_, err = st.DB.Exec(`DROP TABLE llm_providers; CREATE TABLE llm_providers (
		id TEXT PRIMARY KEY, name TEXT NOT NULL,
		provider_type TEXT NOT NULL CHECK(provider_type IN ('openai_compatible','anthropic','gemini')),
		base_url TEXT NOT NULL, api_key_enc BLOB NOT NULL, default_model TEXT NOT NULL,
		models_json TEXT NOT NULL DEFAULT '[]', is_default INTEGER NOT NULL DEFAULT 0,
		created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL
	);`)
	if err != nil {
		t.Fatal(err)
	}
	if err := st.Migrate(); err != nil {
		t.Fatalf("Migrate upgrade failed: %v", err)
	}
	for _, pt := range []string{"opencode", "cursor"} {
		if err := st.CreateLLMProvider(store.LLMProvider{
			ID:           "p-" + pt,
			Name:         pt,
			ProviderType: pt,
			DefaultModel: "default",
		}); err != nil {
			t.Fatalf("insert %s failed after migration: %v", pt, err)
		}
	}
}

func TestCursorMCPServerProtocolAndAuth(t *testing.T) {
	tools := []ToolSpec{
		{
			Name:        "get_server_metrics",
			Description: "Fetch server metrics",
			Parameters: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"server_id": map[string]any{"type": "string"},
				},
				"required": []string{"server_id"},
			},
		},
	}

	var calledName, calledArgs string
	srv, err := startCursorMCPServer(tools, func(_ context.Context, name, argsJSON string) (string, bool) {
		calledName = name
		calledArgs = argsJSON
		return `{"mem_pct":73.7}`, false
	})
	if err != nil {
		t.Fatalf("startCursorMCPServer failed: %v", err)
	}
	defer srv.Close()

	client := &http.Client{Timeout: 5 * time.Second}

	// Missing or invalid token -> 401
	req, _ := http.NewRequest(http.MethodPost, srv.url, bytes.NewBufferString(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
	resp, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", resp.StatusCode)
	}

	reqBad, _ := http.NewRequest(http.MethodPost, srv.url, bytes.NewBufferString(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
	reqBad.Header.Set("Authorization", "Bearer wrong-token")
	respBad, err := client.Do(reqBad)
	if err != nil {
		t.Fatal(err)
	}
	respBad.Body.Close()
	if respBad.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 with wrong token, got %d", respBad.StatusCode)
	}

	doAuth := func(method, body string) *http.Response {
		r, err := http.NewRequest(method, srv.url, bytes.NewBufferString(body))
		if err != nil {
			t.Fatal(err)
		}
		r.Header.Set("Authorization", "Bearer "+srv.bearerToken)
		if body != "" {
			r.Header.Set("Content-Type", "application/json")
		}
		res, err := client.Do(r)
		if err != nil {
			t.Fatal(err)
		}
		return res
	}

	// GET -> 405, DELETE -> 200
	getRes := doAuth(http.MethodGet, "")
	getRes.Body.Close()
	if getRes.StatusCode != http.StatusMethodNotAllowed {
		t.Fatalf("expected 405 for GET, got %d", getRes.StatusCode)
	}
	delRes := doAuth(http.MethodDelete, "")
	delRes.Body.Close()
	if delRes.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for DELETE, got %d", delRes.StatusCode)
	}

	// initialize
	initRes := doAuth(http.MethodPost, `{"jsonrpc":"2.0","id":0,"method":"initialize","params":{}}`)
	defer initRes.Body.Close()
	if initRes.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for initialize, got %d", initRes.StatusCode)
	}
	var initBody map[string]any
	_ = json.NewDecoder(initRes.Body).Decode(&initBody)
	if initBody["result"] == nil {
		t.Fatalf("expected initialize result, got %+v", initBody)
	}

	// notifications/initialized -> 202
	notifRes := doAuth(http.MethodPost, `{"jsonrpc":"2.0","method":"notifications/initialized"}`)
	notifRes.Body.Close()
	if notifRes.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 for notification, got %d", notifRes.StatusCode)
	}

	// ping -> 200
	pingRes := doAuth(http.MethodPost, `{"jsonrpc":"2.0","id":1,"method":"ping"}`)
	pingRes.Body.Close()
	if pingRes.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 for ping, got %d", pingRes.StatusCode)
	}

	// tools/list -> includes inputSchema
	listRes := doAuth(http.MethodPost, `{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}`)
	defer listRes.Body.Close()
	var listBody struct {
		Result struct {
			Tools []map[string]any `json:"tools"`
		} `json:"result"`
	}
	_ = json.NewDecoder(listRes.Body).Decode(&listBody)
	if len(listBody.Result.Tools) != 1 || listBody.Result.Tools[0]["inputSchema"] == nil {
		t.Fatalf("expected 1 tool with inputSchema, got %+v", listBody)
	}

	// tools/call -> invokes handler and returns text content + isError
	callRes := doAuth(http.MethodPost, `{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_server_metrics","arguments":{"server_id":"mac-1"}}}`)
	defer callRes.Body.Close()
	var callBody struct {
		Result struct {
			Content []struct {
				Type string `json:"type"`
				Text string `json:"text"`
			} `json:"content"`
			IsError bool `json:"isError"`
		} `json:"result"`
	}
	_ = json.NewDecoder(callRes.Body).Decode(&callBody)
	if calledName != "get_server_metrics" || !strings.Contains(calledArgs, `"mac-1"`) {
		t.Fatalf("handler got name=%q args=%q", calledName, calledArgs)
	}
	if callBody.Result.IsError || len(callBody.Result.Content) != 1 || callBody.Result.Content[0].Text != `{"mem_pct":73.7}` {
		t.Fatalf("unexpected tools/call response: %+v", callBody)
	}
}

func TestWriteCursorWorkspaceConfigAndPrompt(t *testing.T) {
	tmp := t.TempDir()
	if err := writeCursorWorkspaceConfig(tmp, "http://127.0.0.1:9999/mcp", "tok-123"); err != nil {
		t.Fatalf("writeCursorWorkspaceConfig failed: %v", err)
	}

	cliRaw, err := os.ReadFile(filepath.Join(tmp, ".cursor", "cli.json"))
	if err != nil {
		t.Fatal(err)
	}
	var cliCfg struct {
		Permissions struct {
			Allow []string `json:"allow"`
			Deny  []string `json:"deny"`
		} `json:"permissions"`
	}
	if err := json.Unmarshal(cliRaw, &cliCfg); err != nil {
		t.Fatal(err)
	}
	if cliCfg.Permissions.Allow == nil {
		t.Fatalf("permissions.allow must be non-nil array in .cursor/cli.json: %s", string(cliRaw))
	}
	if len(cliCfg.Permissions.Deny) != 3 || cliCfg.Permissions.Deny[0] != "Shell(*)" {
		t.Fatalf("unexpected permissions.deny: %+v", cliCfg.Permissions.Deny)
	}

	mcpRaw, err := os.ReadFile(filepath.Join(tmp, ".cursor", "mcp.json"))
	if err != nil {
		t.Fatal(err)
	}
	var mcpCfg struct {
		MCPServers map[string]struct {
			URL     string            `json:"url"`
			Headers map[string]string `json:"headers"`
		} `json:"mcpServers"`
	}
	if err := json.Unmarshal(mcpRaw, &mcpCfg); err != nil {
		t.Fatal(err)
	}
	hp, ok := mcpCfg.MCPServers["homeport"]
	if !ok || hp.URL != "http://127.0.0.1:9999/mcp" || hp.Headers["Authorization"] != "Bearer tok-123" {
		t.Fatalf("unexpected .cursor/mcp.json: %s", string(mcpRaw))
	}

	prompt := buildCLIPromptWithOptions(
		[]ChatMsg{
			{Role: "system", Content: "You are Homeport AI."},
			{Role: "user", Content: "Check memory"},
			{Role: "assistant", Content: "Running check", ToolCalls: []ToolCall{{ID: "c1", Name: "execute_command", Arguments: `{"server_id":"s1","command":"vm_stat"}`}}},
			{Role: "tool", ToolCallID: "c1", Content: `{"output":"ok"}`},
		},
		[]ToolSpec{{Name: "execute_command", Description: "Exec"}},
		true,
	)
	if !strings.Contains(prompt, "[HOMEPORT MCP TOOLS]") {
		t.Fatalf("expected native MCP section in prompt: %s", prompt)
	}
	if strings.Contains(prompt, "<tool_result") || strings.Contains(prompt, `<tool_call>{"name":`) {
		t.Fatalf("native MCP prompt must not contain XML tool tags: %s", prompt)
	}
	if !strings.Contains(prompt, "[Tool Call c1] execute_command(") || !strings.Contains(prompt, "[Tool Result c1]:") {
		t.Fatalf("expected readable tool history in prompt: %s", prompt)
	}
}

func TestRunnerCursorTurnMCPAutoAndStrictApproval(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	key := bytes.Repeat([]byte{0x42}, 32)
	cipher, err := crypto.NewCipher(key)
	if err != nil {
		t.Fatal(err)
	}
	pool := sshpool.NewPool(st, cipher)
	defer pool.Close()
	aud := audit.NewLogger(st)
	runner := NewRunner(st, cipher, pool, nil, aud)

	if err := st.CreateServer(store.Server{
		ID:     "srv-mac",
		Name:   "Mac",
		Host:   "192.168.50.10",
		Port:   22,
		OSType: "darwin",
		Status: "online",
	}); err != nil {
		t.Fatal(err)
	}

	fakeBin := filepath.Join(t.TempDir(), "fake-cursor-agent")
	fakeScript := `#!/usr/bin/env python3
import json, os, sys, urllib.request

args = sys.argv[1:]
if "--mode" in args:
    sys.stderr.write("unexpected --mode flag in native MCP mode: " + repr(args))
    sys.exit(2)
if "--force" not in args or "--approve-mcps" not in args:
    sys.stderr.write("missing --force or --approve-mcps: " + repr(args))
    sys.exit(3)

ws = args[args.index("--workspace") + 1]
with open(os.path.join(ws, ".cursor", "mcp.json")) as f:
    mcp_cfg = json.load(f)["mcpServers"]["homeport"]
url = mcp_cfg["url"]
auth = mcp_cfg["headers"]["Authorization"]

def rpc(method, params, req_id):
    body = json.dumps({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params}).encode()
    req = urllib.request.Request(url, data=body, headers={"Authorization": auth, "Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.loads(resp.read().decode())

def emit_delta(txt):
    print(json.dumps({
        "type": "assistant",
        "timestamp_ms": 1711900000100,
        "message": {"role": "assistant", "content": [{"type": "text", "text": txt}]},
    }), flush=True)

prompt = args[-1]
rpc("initialize", {}, 0)
tools_resp = rpc("tools/list", {}, 1)
assert len(tools_resp["result"]["tools"]) >= 4

if "TEST_STRICT_APPROVAL" in prompt:
    emit_delta("Checking Mac memory...")
    try:
        rpc("tools/call", {"name": "execute_command", "arguments": {"server_id": "srv-mac", "command": "vm_stat"}}, 2)
    except Exception:
        pass
    sys.exit(0)

emit_delta("Listing servers...")
call_resp = rpc("tools/call", {"name": "list_servers", "arguments": {}}, 2)
assert not call_resp["result"]["isError"]
assert "192.168.50.10" in call_resp["result"]["content"][0]["text"]
emit_delta("Done checking Mac.")
print(json.dumps({"type": "result", "subtype": "success", "result": "Listing servers...Done checking Mac."}), flush=True)
`
	if err := os.WriteFile(fakeBin, []byte(fakeScript), 0o755); err != nil {
		t.Fatal(err)
	}

	prov := store.LLMProvider{
		ID:           "prov-cur",
		Name:         "Cursor Agent",
		ProviderType: "cursor",
		BaseURL:      fakeBin,
		DefaultModel: "default",
		IsDefault:    true,
	}
	if err := st.CreateLLMProvider(prov); err != nil {
		t.Fatal(err)
	}

	t.Run("auto_mcp_tool_execution", func(t *testing.T) {
		conv := store.AgentConversation{
			ID:         "conv-auto",
			UserID:     "u-1",
			Title:      "Auto MCP",
			ServerID:   "srv-mac",
			ProviderID: "prov-cur",
			SafetyMode: "auto",
		}
		if err := st.CreateConversation(conv); err != nil {
			t.Fatal(err)
		}

		var events []SSEEvent
		err := runner.RunChatTurn(context.Background(), &conv, "admin", "List managed servers", "", func(ev SSEEvent) {
			events = append(events, ev)
		})
		if err != nil {
			t.Fatalf("RunChatTurn failed: %v", err)
		}

		var sawToolCall, sawToolResult, sawDone bool
		var streamed strings.Builder
		for _, ev := range events {
			switch ev.Event {
			case "delta":
				m := ev.Data.(map[string]any)
				streamed.WriteString(m["text"].(string))
			case "tool_call":
				sawToolCall = true
			case "tool_result":
				sawToolResult = true
			case "done":
				sawDone = true
			case "error":
				t.Fatalf("unexpected error event: %+v", ev.Data)
			}
		}
		if !sawToolCall || !sawToolResult || !sawDone {
			t.Fatalf("missing expected events: tool_call=%v tool_result=%v done=%v events=%+v", sawToolCall, sawToolResult, sawDone, events)
		}
		if streamed.String() != "Listing servers...Done checking Mac." {
			t.Fatalf("unexpected streamed text: %q", streamed.String())
		}

		msgs, err := st.ListAgentMessages(conv.ID)
		if err != nil {
			t.Fatal(err)
		}
		if len(msgs) != 4 {
			t.Fatalf("expected 4 persisted messages (user, assistant+tool_call, tool, assistant), got %d: %+v", len(msgs), msgs)
		}
		if msgs[1].Role != "assistant" || msgs[1].ToolCallsJSON == "" || msgs[2].Role != "tool" || msgs[3].Content != "Done checking Mac." {
			t.Fatalf("unexpected persisted messages: %+v", msgs)
		}
	})

	t.Run("strict_approval_gate_pauses_cleanly", func(t *testing.T) {
		conv := store.AgentConversation{
			ID:         "conv-strict",
			UserID:     "u-1",
			Title:      "Strict MCP",
			ServerID:   "srv-mac",
			ProviderID: "prov-cur",
			SafetyMode: "strict",
		}
		if err := st.CreateConversation(conv); err != nil {
			t.Fatal(err)
		}

		var events []SSEEvent
		err := runner.RunChatTurn(context.Background(), &conv, "admin", "TEST_STRICT_APPROVAL", "", func(ev SSEEvent) {
			events = append(events, ev)
		})
		if err != nil {
			t.Fatalf("RunChatTurn failed: %v", err)
		}

		var sawToolCall, sawApproval bool
		for _, ev := range events {
			if ev.Event == "tool_call" {
				sawToolCall = true
			}
			if ev.Event == "approval_required" {
				sawApproval = true
			}
			if ev.Event == "done" || ev.Event == "error" {
				t.Fatalf("did not expect %s event when approval is pending: %+v", ev.Event, events)
			}
		}
		if !sawToolCall || !sawApproval {
			t.Fatalf("expected tool_call and approval_required, got %+v", events)
		}

		approvals, err := st.ListPendingApprovals(conv.ID)
		if err != nil {
			t.Fatal(err)
		}
		if len(approvals) != 1 || approvals[0].Command != "vm_stat" {
			t.Fatalf("expected 1 pending approval for vm_stat, got %+v", approvals)
		}
	})
}

func TestLiveCursorAgentExecuteCommand(t *testing.T) {
	if os.Getenv("RUN_LIVE_CURSOR_TEST") != "1" {
		t.Skip("set RUN_LIVE_CURSOR_TEST=1 to run live cursor-agent MCP test")
	}

	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	key := bytes.Repeat([]byte{0x42}, 32)
	cipher, err := crypto.NewCipher(key)
	if err != nil {
		t.Fatal(err)
	}
	pool := sshpool.NewPool(st, cipher)
	defer pool.Close()
	aud := audit.NewLogger(st)
	runner := NewRunner(st, cipher, pool, nil, aud)

	if err := st.CreateServer(store.Server{
		ID:      "srv-local",
		Name:    "LocalHost",
		Host:    "127.0.0.1",
		Port:    22,
		IsLocal: true,
		OSType:  "linux",
		Status:  "online",
	}); err != nil {
		t.Fatal(err)
	}

	prov := store.LLMProvider{
		ID:           "prov-cur-live",
		Name:         "Cursor Agent",
		ProviderType: "cursor",
		BaseURL:      "",
		DefaultModel: "composer-2.5",
		IsDefault:    true,
	}
	if err := st.CreateLLMProvider(prov); err != nil {
		t.Fatal(err)
	}

	conv := store.AgentConversation{
		ID:         "conv-live-cursor",
		UserID:     "u-1",
		Title:      "Live Cursor MCP",
		ServerID:   "srv-local",
		ProviderID: "prov-cur-live",
		SafetyMode: "smart",
	}
	if err := st.CreateConversation(conv); err != nil {
		t.Fatal(err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()

	var streamed strings.Builder
	var sawExecCall, sawExecResult, sawDone bool
	err = runner.RunChatTurn(
		ctx,
		&conv,
		"admin",
		"确认一下磁盘空间使用情况，直接调用 execute_command 执行 df -h 并简要汇报结果",
		"",
		func(ev SSEEvent) {
			switch ev.Event {
			case "delta":
				m := ev.Data.(map[string]any)
				streamed.WriteString(m["text"].(string))
			case "tool_call":
				m := ev.Data.(map[string]any)
				t.Logf("SSE tool_call: tool=%v args=%v", m["tool"], m["arguments"])
				if m["tool"] == "execute_command" {
					sawExecCall = true
				}
			case "tool_result":
				m := ev.Data.(map[string]any)
				out, _ := m["output"].(string)
				t.Logf("SSE tool_result: tool=%v output=%s", m["tool"], out)
				if m["tool"] == "execute_command" && strings.Contains(out, `"exit_code":0`) && (strings.Contains(out, "Filesystem") || strings.Contains(out, "%")) {
					sawExecResult = true
				}
			case "approval_required":
				t.Fatalf("unexpected approval_required in smart mode for df -h: %+v", ev.Data)
			case "error":
				t.Fatalf("unexpected error event: %+v", ev.Data)
			case "done":
				sawDone = true
			}
		},
	)
	if err != nil {
		t.Fatalf("RunChatTurn failed: %v", err)
	}
	text := streamed.String()
	t.Logf("SSE streamed text:\n%s", text)

	if !sawExecCall || !sawExecResult || !sawDone {
		t.Fatalf("expected execute_command call+result and done; got call=%v result=%v done=%v", sawExecCall, sawExecResult, sawDone)
	}
	if strings.Contains(text, "Ask 模式") || strings.Contains(text, "未挂载") || strings.Contains(text, "未获批准") {
		t.Fatalf("unexpected refusal text in reply: %s", text)
	}
}
