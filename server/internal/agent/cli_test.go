package agent

import (
	"strings"
	"testing"

	"server-master/internal/store"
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
