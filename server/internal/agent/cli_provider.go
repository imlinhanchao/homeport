package agent

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

// CLIInfo describes a local CLI provider's availability and discovered models.
type CLIInfo struct {
	Type         string   `json:"type"`
	Installed    bool     `json:"installed"`
	BinaryPath   string   `json:"binary_path,omitempty"`
	DefaultModel string   `json:"default_model,omitempty"`
	Models       []string `json:"models"`
	Message      string   `json:"message,omitempty"`
}

var ansiEscapeRe = regexp.MustCompile(`\x1b\[[0-9;]*[a-zA-Z]`)

// ResolveCLIBinary locates the opencode or cursor-agent binary and constructs a PATH containing node/user bins.
func ResolveCLIBinary(kind, customPath string) (string, string, error) {
	home, _ := os.UserHomeDir()
	var searchDirs []string
	if home != "" {
		searchDirs = append(searchDirs, filepath.Join(home, ".local", "bin"))
		if nvmBins, err := filepath.Glob(filepath.Join(home, ".nvm", "versions", "node", "*", "bin")); err == nil {
			sort.Sort(sort.Reverse(sort.StringSlice(nvmBins)))
			searchDirs = append(searchDirs, nvmBins...)
		}
	}
	searchDirs = append(searchDirs, "/usr/local/bin", "/usr/bin", "/bin")

	existingPath := os.Getenv("PATH")
	var pathParts []string
	seen := map[string]bool{}
	for _, d := range append(searchDirs, strings.Split(existingPath, string(os.PathListSeparator))...) {
		if d != "" && !seen[d] {
			seen[d] = true
			pathParts = append(pathParts, d)
		}
	}
	enrichedPath := strings.Join(pathParts, string(os.PathListSeparator))

	if strings.HasPrefix(customPath, "/") {
		if st, err := os.Stat(customPath); err == nil && !st.IsDir() {
			return customPath, enrichedPath, nil
		}
		return "", enrichedPath, fmt.Errorf("configured binary not found: %s", customPath)
	}

	var names []string
	switch kind {
	case "opencode":
		names = []string{"opencode"}
	case "cursor":
		names = []string{"cursor-agent", "agent"}
	default:
		return "", enrichedPath, fmt.Errorf("unknown cli kind: %s", kind)
	}

	for _, name := range names {
		if p, err := exec.LookPath(name); err == nil {
			return p, enrichedPath, nil
		}
		for _, dir := range searchDirs {
			cand := filepath.Join(dir, name)
			if st, err := os.Stat(cand); err == nil && !st.IsDir() && (st.Mode()&0o111 != 0) {
				return cand, enrichedPath, nil
			}
		}
	}
	return "", enrichedPath, fmt.Errorf("%s CLI not found on server host PATH or ~/.local/bin", kind)
}

// DiscoverCLIInfo probes the host for opencode or cursor-agent and lists available models.
func DiscoverCLIInfo(ctx context.Context, kind string) CLIInfo {
	info := CLIInfo{Type: kind, Models: []string{}}
	bin, pathEnv, err := ResolveCLIBinary(kind, "")
	if err != nil {
		info.Message = err.Error()
		return info
	}
	info.Installed = true
	info.BinaryPath = bin

	pCtx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()

	var cmd *exec.Cmd
	if kind == "cursor" {
		cmd = exec.CommandContext(pCtx, bin, "--list-models")
	} else {
		cmd = exec.CommandContext(pCtx, bin, "models")
	}
	cmd.Env = append(os.Environ(), "PATH="+pathEnv, "NO_COLOR=1")
	out, err := cmd.CombinedOutput()
	if err != nil && len(out) == 0 {
		info.Message = fmt.Sprintf("CLI found at %s, model listing failed: %v", bin, err)
		info.DefaultModel = "default"
		return info
	}

	clean := ansiEscapeRe.ReplaceAllString(string(out), "")
	if kind == "cursor" {
		for _, line := range strings.Split(clean, "\n") {
			t := strings.TrimSpace(line)
			if t == "" || strings.HasPrefix(t, "Available models") || strings.HasPrefix(t, "Tip:") || strings.HasPrefix(t, "Loading") {
				continue
			}
			if idx := strings.Index(t, " - "); idx > 0 {
				id := strings.TrimSpace(t[:idx])
				if id != "" && !strings.Contains(id, " ") {
					info.Models = append(info.Models, id)
					if strings.Contains(t, "(default)") || info.DefaultModel == "" {
						info.DefaultModel = id
					}
				}
			}
		}
	} else {
		for _, line := range strings.Split(clean, "\n") {
			t := strings.TrimSpace(line)
			if t == "" || strings.Contains(t, " ") || !strings.Contains(t, "/") {
				continue
			}
			info.Models = append(info.Models, t)
			if info.DefaultModel == "" && (strings.HasPrefix(t, "opencode-go/") || strings.HasPrefix(t, "opencode/")) {
				info.DefaultModel = t
			}
			if len(info.Models) >= 80 {
				break
			}
		}
		if info.DefaultModel == "" && len(info.Models) > 0 {
			info.DefaultModel = info.Models[0]
		}
	}
	if info.DefaultModel == "" {
		info.DefaultModel = "default"
	}
	info.Message = fmt.Sprintf("Detected %s CLI (%d models)", kind, len(info.Models))
	return info
}

func buildCLIPrompt(messages []ChatMsg, tools []ToolSpec) string {
	return buildCLIPromptWithOptions(messages, tools, false)
}

func buildCLIPromptWithOptions(messages []ChatMsg, tools []ToolSpec, useNativeMCP bool) string {
	var sb strings.Builder
	for _, m := range messages {
		if m.Role == "system" && strings.TrimSpace(m.Content) != "" {
			sb.WriteString("[SYSTEM INSTRUCTIONS]\n")
			sb.WriteString(m.Content)
			sb.WriteString("\n\n")
		}
	}

	if len(tools) > 0 {
		if useNativeMCP {
			sb.WriteString("[HOMEPORT MCP TOOLS]\n")
			sb.WriteString("The `homeport` MCP server is mounted in this session and provides Homeport's remote server tools (`list_servers`, `get_server_metrics`, `execute_command`, `read_remote_file`).\n")
			sb.WriteString("ALWAYS invoke the mounted `homeport` MCP tools directly to inspect servers, fetch metrics, read remote files, or execute commands on managed hosts.\n")
			sb.WriteString("NEVER run local Shell commands, local `ssh`, or local file tools (they are blocked by workspace policy). NEVER output raw `<tool_call>` XML tags.\n")
			sb.WriteString("If `execute_command` requires operator approval under the current safety policy, Homeport will pause and prompt the operator automatically.\n\n")
		} else {
			sb.WriteString("[REMOTE SERVER TOOLS]\n")
			sb.WriteString("Do NOT execute commands on your local workspace. Use Homeport's remote tools by emitting XML tags in the exact format:\n")
			sb.WriteString(`<tool_call>{"name":"TOOL_NAME","arguments":{"key":"value"}}</tool_call>` + "\n")
			sb.WriteString("Wait for `<tool_result>` after emitting `<tool_call>` tags. Available tools:\n")
			for _, t := range tools {
				paramsBytes, _ := json.Marshal(t.Parameters)
				sb.WriteString(fmt.Sprintf("- %s: %s | schema: %s\n", t.Name, t.Description, string(paramsBytes)))
			}
			sb.WriteString("\n")
		}
	}

	sb.WriteString("[CONVERSATION HISTORY]\n")
	for _, m := range messages {
		switch m.Role {
		case "user":
			sb.WriteString("User: " + m.Content + "\n\n")
		case "assistant":
			if m.Content != "" {
				sb.WriteString("Assistant: " + m.Content + "\n")
			}
			for _, tc := range m.ToolCalls {
				if useNativeMCP {
					sb.WriteString(fmt.Sprintf("[Tool Call %s] %s(%s)\n", tc.ID, tc.Name, tc.Arguments))
				} else {
					sb.WriteString(fmt.Sprintf("<tool_call>{\"name\":%q,\"arguments\":%s}</tool_call>\n", tc.Name, tc.Arguments))
				}
			}
			sb.WriteString("\n")
		case "tool":
			if useNativeMCP {
				sb.WriteString(fmt.Sprintf("[Tool Result %s]: %s\n\n", m.ToolCallID, m.Content))
			} else {
				sb.WriteString(fmt.Sprintf("<tool_result call_id=%q>%s</tool_result>\n\n", m.ToolCallID, m.Content))
			}
		}
	}
	sb.WriteString("Assistant:")
	return sb.String()
}

var toolCallBlockRe = regexp.MustCompile(`(?s)<tool_call>\s*(\{.*?\})\s*</tool_call>`)

func extractToolCalls(raw string) (string, []ToolCall) {
	matches := toolCallBlockRe.FindAllStringSubmatch(raw, -1)
	if len(matches) == 0 {
		return strings.TrimSpace(raw), nil
	}
	var calls []ToolCall
	for i, m := range matches {
		var parsed struct {
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal([]byte(m[1]), &parsed); err != nil || parsed.Name == "" {
			continue
		}
		argsStr := string(parsed.Arguments)
		if argsStr == "" {
			argsStr = "{}"
		}
		calls = append(calls, ToolCall{
			ID:        fmt.Sprintf("cli_call_%d_%d", time.Now().UnixNano()%100000, i+1),
			Name:      parsed.Name,
			Arguments: argsStr,
		})
	}
	clean := strings.TrimSpace(toolCallBlockRe.ReplaceAllString(raw, ""))
	return clean, calls
}

// toolSafeDeltaEmitter streams delta text to onDelta until a <tool_call> tag begins so raw JSON tags are hidden from chat text.
type toolSafeDeltaEmitter struct {
	full    strings.Builder
	emitted int
	inTag   bool
	onDelta func(string)
}

func (e *toolSafeDeltaEmitter) Push(chunk string) {
	if chunk == "" {
		return
	}
	e.full.WriteString(chunk)
	if e.inTag || e.onDelta == nil {
		return
	}
	s := e.full.String()
	if idx := strings.Index(s[e.emitted:], "<tool_call"); idx >= 0 {
		if idx > 0 {
			e.onDelta(s[e.emitted : e.emitted+idx])
			e.emitted += idx
		}
		e.inTag = true
		return
	}
	// Hold back partial prefix of "<tool_call" at tail
	safeEnd := len(s)
	const tagPrefix = "<tool_call"
	for k := len(tagPrefix) - 1; k >= 1; k-- {
		if len(s) >= e.emitted+k && strings.HasSuffix(s, tagPrefix[:k]) {
			safeEnd = len(s) - k
			break
		}
	}
	if safeEnd > e.emitted {
		e.onDelta(s[e.emitted:safeEnd])
		e.emitted = safeEnd
	}
}

func (e *toolSafeDeltaEmitter) Finish() (string, []ToolCall) {
	clean, calls := extractToolCalls(e.full.String())
	if e.onDelta != nil && !e.inTag && len(calls) == 0 && e.emitted < len(clean) {
		e.onDelta(clean[e.emitted:])
	}
	return clean, calls
}

func streamOpenCode(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(string),
) (*LLMResponse, error) {
	trimmedURL := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	// If user configured an OpenAI-compatible Zen or /v1 HTTP endpoint, route via standard HTTP SSE
	if strings.Contains(trimmedURL, "opencode.ai/zen") || strings.HasSuffix(trimmedURL, "/v1") {
		if model == "" || model == "default" {
			model = "opencode/gpt-5.5"
		}
		return streamOpenAICompatible(ctx, trimmedURL, apiKey, model, messages, tools, onDelta)
	}

	bin, pathEnv, err := ResolveCLIBinary("opencode", trimmedURL)
	if err != nil {
		return nil, err
	}

	tmpDir, err := os.MkdirTemp("", "sm-oc-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmpDir)

	args := []string{"run", "--format", "json", "--pure", "--dir", tmpDir}
	if strings.HasPrefix(trimmedURL, "http://") || strings.HasPrefix(trimmedURL, "https://") {
		args = append(args, "--attach", trimmedURL)
		if apiKey != "" {
			args = append(args, "-p", apiKey)
		}
	}
	if model != "" && model != "default" {
		args = append(args, "-m", model)
	}
	args = append(args, buildCLIPrompt(messages, tools))

	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Dir = tmpDir
	env := append(os.Environ(), "PATH="+pathEnv, "NO_COLOR=1")
	if apiKey != "" && !strings.HasPrefix(trimmedURL, "http") {
		env = append(env, "OPENCODE_API_KEY="+apiKey)
	}
	cmd.Env = env

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	var stderrBuf bytes.Buffer
	cmd.Stderr = &stderrBuf

	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("start opencode: %w", err)
	}

	emitter := &toolSafeDeltaEmitter{onDelta: onDelta}
	var cliErr string
	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		if textChunk, errMsg := parseOpenCodeJSONLine(scanner.Text()); errMsg != "" {
			cliErr = errMsg
		} else if textChunk != "" {
			emitter.Push(textChunk)
		}
	}

	waitErr := cmd.Wait()
	clean, calls := emitter.Finish()
	if waitErr != nil && clean == "" && len(calls) == 0 {
		msg := cliErr
		if msg == "" {
			msg = strings.TrimSpace(stderrBuf.String())
		}
		if msg == "" {
			msg = waitErr.Error()
		}
		return nil, fmt.Errorf("opencode failed: %s", msg)
	}
	return &LLMResponse{Content: clean, ToolCalls: calls}, nil
}

func parseOpenCodeJSONLine(line string) (textChunk string, errMsg string) {
	t := strings.TrimSpace(line)
	if t == "" || !strings.HasPrefix(t, "{") {
		return "", ""
	}
	var ev struct {
		Type string `json:"type"`
		Part *struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"part"`
		Error any `json:"error"`
	}
	if err := json.Unmarshal([]byte(t), &ev); err != nil {
		return "", ""
	}
	if ev.Type == "error" && ev.Error != nil {
		return "", fmt.Sprintf("%v", ev.Error)
	}
	if (ev.Type == "text" || (ev.Part != nil && ev.Part.Type == "text")) && ev.Part != nil {
		return ev.Part.Text, ""
	}
	return "", ""
}

func streamCursor(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(string),
) (*LLMResponse, error) {
	return streamCursorWithMCP(ctx, baseURL, apiKey, model, messages, tools, nil, onDelta)
}

func streamCursorWithMCP(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	mcpHandler cursorMCPToolHandler,
	onDelta func(string),
) (*LLMResponse, error) {
	trimmedURL := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	bin, pathEnv, err := ResolveCLIBinary("cursor", trimmedURL)
	if err != nil {
		return nil, err
	}

	tmpDir, err := os.MkdirTemp("", "sm-cur-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmpDir)

	useNativeMCP := mcpHandler != nil && len(tools) > 0
	var args []string
	if useNativeMCP {
		mcpSrv, err := startCursorMCPServer(tools, mcpHandler)
		if err != nil {
			return nil, err
		}
		defer mcpSrv.Close()

		if err := writeCursorWorkspaceConfig(tmpDir, mcpSrv.url, mcpSrv.bearerToken); err != nil {
			return nil, err
		}
		args = []string{
			"-p",
			"--output-format", "stream-json",
			"--stream-partial-output",
			"--force",
			"--approve-mcps",
			"--trust",
			"--workspace", tmpDir,
		}
	} else {
		if err := writeCursorWorkspaceConfig(tmpDir, "", ""); err != nil {
			return nil, err
		}
		args = []string{
			"-p",
			"--output-format", "stream-json",
			"--stream-partial-output",
			"--mode", "ask",
			"--trust",
			"--workspace", tmpDir,
		}
	}

	if apiKey != "" {
		args = append(args, "--api-key", apiKey)
	}
	if strings.HasPrefix(trimmedURL, "http://") || strings.HasPrefix(trimmedURL, "https://") {
		args = append(args, "-e", trimmedURL)
	}
	if model != "" && model != "default" {
		args = append(args, "--model", model)
	}
	args = append(args, buildCLIPromptWithOptions(messages, tools, useNativeMCP))

	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Dir = tmpDir
	cmd.Env = append(os.Environ(), "PATH="+pathEnv, "NO_COLOR=1")

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	var stderrBuf bytes.Buffer
	cmd.Stderr = &stderrBuf

	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("start cursor-agent: %w", err)
	}

	var emitter *toolSafeDeltaEmitter
	var directBuf strings.Builder
	if !useNativeMCP {
		emitter = &toolSafeDeltaEmitter{onDelta: onDelta}
	}
	var fallbackResult string
	var cliErr string
	sawDelta := false

	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		delta, resultText, errMsg := parseCursorJSONLine(scanner.Text())
		if errMsg != "" {
			cliErr = errMsg
		}
		if delta != "" {
			sawDelta = true
			if useNativeMCP {
				directBuf.WriteString(delta)
				if onDelta != nil {
					onDelta(delta)
				}
			} else {
				emitter.Push(delta)
			}
		}
		if resultText != "" {
			fallbackResult = resultText
		}
	}

	waitErr := cmd.Wait()
	if !sawDelta && fallbackResult != "" {
		if useNativeMCP {
			directBuf.WriteString(fallbackResult)
			if onDelta != nil {
				onDelta(fallbackResult)
			}
		} else {
			emitter.Push(fallbackResult)
		}
	}

	var clean string
	var calls []ToolCall
	if useNativeMCP {
		clean = strings.TrimSpace(directBuf.String())
	} else {
		clean, calls = emitter.Finish()
	}

	if waitErr != nil && clean == "" && len(calls) == 0 {
		msg := cliErr
		if msg == "" {
			msg = strings.TrimSpace(stderrBuf.String())
		}
		if msg == "" {
			msg = waitErr.Error()
		}
		return nil, fmt.Errorf("cursor-agent failed: %s", msg)
	}
	return &LLMResponse{Content: clean, ToolCalls: calls}, nil
}

func parseCursorJSONLine(line string) (delta string, resultText string, errMsg string) {
	t := strings.TrimSpace(line)
	if t == "" || !strings.HasPrefix(t, "{") {
		return "", "", ""
	}
	var ev struct {
		Type        string `json:"type"`
		Subtype     string `json:"subtype"`
		TimestampMs int64  `json:"timestamp_ms"`
		ModelCallID string `json:"model_call_id"`
		Result      string `json:"result"`
		IsError     bool   `json:"is_error"`
		Error       any    `json:"error"`
		Message     *struct {
			Role    string `json:"role"`
			Content []struct {
				Type string `json:"type"`
				Text string `json:"text"`
			} `json:"content"`
		} `json:"message"`
	}
	if err := json.Unmarshal([]byte(t), &ev); err != nil {
		return "", "", ""
	}
	if ev.IsError || ev.Type == "error" {
		if ev.Error != nil {
			return "", "", fmt.Sprintf("%v", ev.Error)
		}
		if ev.Result != "" {
			return "", "", ev.Result
		}
	}
	// Streaming partial delta has timestamp_ms present and model_call_id empty
	if ev.Type == "assistant" && ev.TimestampMs > 0 && ev.ModelCallID == "" && ev.Message != nil {
		var sb strings.Builder
		for _, c := range ev.Message.Content {
			if c.Type == "text" && c.Text != "" {
				sb.WriteString(c.Text)
			}
		}
		return sb.String(), "", ""
	}
	if ev.Type == "result" && ev.Result != "" {
		return "", ev.Result, ""
	}
	return "", "", ""
}
