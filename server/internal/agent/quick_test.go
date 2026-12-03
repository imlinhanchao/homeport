package agent

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestStripTerminalEscapes(t *testing.T) {
	raw := "hello \x1b[31mred\x1b[0m \x1b]8;;https://evil.example\x07link\x1b]8;;\x07\r\n\x1b]52;c;SGVsbG8=\x07world\u200b!"
	got := StripTerminalEscapes(raw)
	want := "hello red link\nworld!"
	if got != want {
		t.Fatalf("StripTerminalEscapes mismatch:\n got: %q\nwant: %q", got, want)
	}
}

func TestRedactForLLM(t *testing.T) {
	raw := strings.Join([]string{
		"-----BEGIN OPENSSH PRIVATE KEY-----",
		"b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=",
		"-----END OPENSSH PRIVATE KEY-----",
		"Authorization: Bearer abc.def_123-456",
		"Set-Cookie: session=xyz987",
		`DB_PASSWORD="my-secret-value"`,
		"api_key=sk-test-9999",
		"custom=my-own-api-key-123",
	}, "\n")

	got := RedactForLLM(raw, "my-own-api-key-123")
	for _, forbidden := range []string{
		"b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=",
		"abc.def_123-456",
		"session=xyz987",
		"my-secret-value",
		"sk-test-9999",
		"my-own-api-key-123",
	} {
		if strings.Contains(got, forbidden) {
			t.Fatalf("expected %q to be redacted, got:\n%s", forbidden, got)
		}
	}
	if !strings.Contains(got, "[REDACTED_PRIVATE_KEY]") || !strings.Contains(got, "[REDACTED]") {
		t.Fatalf("expected redaction placeholders, got:\n%s", got)
	}

	partial := RedactForLLM("prefix\n-----BEGIN RSA PRIVATE KEY-----\npartial-without-footer")
	if strings.Contains(partial, "partial-without-footer") || !strings.Contains(partial, "[REDACTED_PRIVATE_KEY]") {
		t.Fatalf("expected partial private key block to be redacted, got: %q", partial)
	}
}

func TestTruncateUTF8(t *testing.T) {
	text := "内存占用最高的进程"
	head, clippedHead := TruncateUTF8(text, 7, false)
	if !clippedHead || !utf8.ValidString(head) || len(head) > 7 {
		t.Fatalf("invalid head truncation: %q (clipped=%v)", head, clippedHead)
	}
	tail, clippedTail := TruncateUTF8(text, 7, true)
	if !clippedTail || !utf8.ValidString(tail) || len(tail) > 7 {
		t.Fatalf("invalid tail truncation: %q (clipped=%v)", tail, clippedTail)
	}
	full, clippedFull := TruncateUTF8(text, 100, false)
	if clippedFull || full != text {
		t.Fatalf("unexpected truncation on short string: %q", full)
	}
}

func TestValidateSingleLineCommand(t *testing.T) {
	valid := []string{
		"ps aux --sort=-%mem | head -n 6",
		`grep -rn "错误" /var/log/nginx`,
	}
	for _, cmd := range valid {
		if err := ValidateSingleLineCommand(cmd); err != nil {
			t.Fatalf("expected valid command %q, got error: %v", cmd, err)
		}
	}

	invalid := []string{
		"",
		"   ",
		"ls\nrm -rf /",
		"ls\rwho",
		"ls \x1b[31m-la",
		"ls\u200b",
		"ls\u2800-la",
		"ls\u00a0-la",
		strings.Repeat("a", 4097),
	}
	for _, cmd := range invalid {
		if err := ValidateSingleLineCommand(cmd); err == nil {
			t.Fatalf("expected invalid command %q to fail", cmd)
		}
	}
}

func TestParseQuickSuggestion(t *testing.T) {
	resp, err := parseQuickSuggestion(`{"command": "df -h /", "explanation": "查看根分区磁盘使用情况"}`, "secret-key")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if resp.Command != "df -h /" || resp.RiskLevel != RiskReadOnly || resp.NeedsClarification {
		t.Fatalf("unexpected parsed response: %+v", resp)
	}

	fenced, err := parseQuickSuggestion("```json\n{\"command\": \"systemctl restart nginx\", \"explanation\": \"重启 Nginx 服务，会短暂中断连接\"}\n```", "")
	if err != nil {
		t.Fatalf("unexpected fenced parse error: %v", err)
	}
	if fenced.Command != "systemctl restart nginx" || fenced.RiskLevel != RiskWrite {
		t.Fatalf("unexpected fenced response: %+v", fenced)
	}

	clarify, err := parseQuickSuggestion(`{"command": null, "explanation": "请说明要查看哪一个服务的日志？"}`, "")
	if err != nil {
		t.Fatalf("unexpected clarify parse error: %v", err)
	}
	if !clarify.NeedsClarification || clarify.Command != "" {
		t.Fatalf("expected clarification response, got: %+v", clarify)
	}

	for _, bad := range []string{
		`not json`,
		`{"command": "echo secret-key", "explanation": "测试"}`,
		`{"command": "ls\npwd", "explanation": "多行"}`,
		`{"command": "ls", "explanation": ""}`,
	} {
		if _, err := parseQuickSuggestion(bad, "secret-key"); err == nil {
			t.Fatalf("expected error for input %q", bad)
		}
	}
}
