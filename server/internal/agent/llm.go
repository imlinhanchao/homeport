package agent

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// ToolSpec defines a callable function schema passed to LLMs.
type ToolSpec struct {
	Name        string
	Description string
	Parameters  map[string]any
}

// ToolCall represents a single model-requested tool invocation.
type ToolCall struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Arguments string `json:"arguments"` // JSON string
}

// ChatMsg is the normalized multi-provider conversation message.
type ChatMsg struct {
	Role       string     `json:"role"` // system, user, assistant, tool
	Content    string     `json:"content"`
	ToolCalls  []ToolCall `json:"tool_calls,omitempty"`
	ToolCallID string     `json:"tool_call_id,omitempty"`
	ToolName   string     `json:"tool_name,omitempty"`
}

// LLMResponse is the result of one LLM streaming completion turn.
type LLMResponse struct {
	Content   string
	ToolCalls []ToolCall
}

// StreamCompletion calls the configured LLM provider with streaming text deltas and tool definitions.
func StreamCompletion(
	ctx context.Context,
	providerType, baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(text string),
) (*LLMResponse, error) {
	switch providerType {
	case "openai_compatible":
		return streamOpenAICompatible(ctx, baseURL, apiKey, model, messages, tools, onDelta)
	case "anthropic":
		return streamAnthropic(ctx, baseURL, apiKey, model, messages, tools, onDelta)
	case "gemini":
		return streamGemini(ctx, baseURL, apiKey, model, messages, tools, onDelta)
	case "opencode":
		return streamOpenCode(ctx, baseURL, apiKey, model, messages, tools, onDelta)
	case "cursor":
		return streamCursor(ctx, baseURL, apiKey, model, messages, tools, onDelta)
	default:
		return nil, fmt.Errorf("unsupported provider_type: %s", providerType)
	}
}

func streamOpenAICompatible(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(string),
) (*LLMResponse, error) {
	endpoint := strings.TrimRight(baseURL, "/")
	if !strings.HasSuffix(endpoint, "/chat/completions") {
		endpoint += "/chat/completions"
	}

	wireMsgs := make([]map[string]any, 0, len(messages))
	for _, m := range messages {
		msg := map[string]any{"role": m.Role, "content": m.Content}
		if len(m.ToolCalls) > 0 {
			tcs := make([]map[string]any, 0, len(m.ToolCalls))
			for _, tc := range m.ToolCalls {
				tcs = append(tcs, map[string]any{
					"id":   tc.ID,
					"type": "function",
					"function": map[string]any{
						"name":      tc.Name,
						"arguments": tc.Arguments,
					},
				})
			}
			msg["tool_calls"] = tcs
			if m.Content == "" {
				msg["content"] = nil
			}
		}
		if m.Role == "tool" {
			msg["tool_call_id"] = m.ToolCallID
		}
		wireMsgs = append(wireMsgs, msg)
	}

	payload := map[string]any{
		"model":    model,
		"messages": wireMsgs,
		"stream":   true,
	}
	if len(tools) > 0 {
		wireTools := make([]map[string]any, 0, len(tools))
		for _, t := range tools {
			wireTools = append(wireTools, map[string]any{
				"type": "function",
				"function": map[string]any{
					"name":        t.Name,
					"description": t.Description,
					"parameters":  t.Parameters,
				},
			})
		}
		payload["tools"] = wireTools
	}

	bodyBytes, _ := json.Marshal(payload)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	if apiKey != "" {
		req.Header.Set("Authorization", "Bearer "+apiKey)
	}

	client := &http.Client{Timeout: 120 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return nil, fmt.Errorf("openai-compatible HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(b)))
	}

	res := &LLMResponse{}
	var contentSB strings.Builder
	tcMap := map[int]*ToolCall{}
	tcOrder := []int{}

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if !strings.HasPrefix(line, "data:") {
			continue
		}
		data := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		if data == "[DONE]" {
			break
		}
		var chunk struct {
			Choices []struct {
				Delta struct {
					Content   string `json:"content"`
					ToolCalls []struct {
						Index    int    `json:"index"`
						ID       string `json:"id"`
						Function struct {
							Name      string `json:"name"`
							Arguments string `json:"arguments"`
						} `json:"function"`
					} `json:"tool_calls"`
				} `json:"delta"`
			} `json:"choices"`
		}
		if err := json.Unmarshal([]byte(data), &chunk); err != nil {
			continue
		}
		if len(chunk.Choices) == 0 {
			continue
		}
		d := chunk.Choices[0].Delta
		if d.Content != "" {
			contentSB.WriteString(d.Content)
			if onDelta != nil {
				onDelta(d.Content)
			}
		}
		for _, tc := range d.ToolCalls {
			entry, exists := tcMap[tc.Index]
			if !exists {
				entry = &ToolCall{}
				tcMap[tc.Index] = entry
				tcOrder = append(tcOrder, tc.Index)
			}
			if tc.ID != "" {
				entry.ID = tc.ID
			}
			if tc.Function.Name != "" {
				entry.Name += tc.Function.Name
			}
			if tc.Function.Arguments != "" {
				entry.Arguments += tc.Function.Arguments
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}

	res.Content = contentSB.String()
	for _, idx := range tcOrder {
		tc := tcMap[idx]
		if tc.ID == "" {
			tc.ID = fmt.Sprintf("call_%d", idx)
		}
		res.ToolCalls = append(res.ToolCalls, *tc)
	}
	return res, nil
}

func streamAnthropic(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(string),
) (*LLMResponse, error) {
	if baseURL == "" {
		baseURL = "https://api.anthropic.com"
	}
	endpoint := strings.TrimRight(baseURL, "/") + "/v1/messages"

	var systemPrompt string
	wireMsgs := make([]map[string]any, 0, len(messages))
	for _, m := range messages {
		switch m.Role {
		case "system":
			if systemPrompt != "" {
				systemPrompt += "\n\n"
			}
			systemPrompt += m.Content
		case "user":
			wireMsgs = append(wireMsgs, map[string]any{"role": "user", "content": m.Content})
		case "assistant":
			blocks := []map[string]any{}
			if m.Content != "" {
				blocks = append(blocks, map[string]any{"type": "text", "text": m.Content})
			}
			for _, tc := range m.ToolCalls {
				var inp any = map[string]any{}
				_ = json.Unmarshal([]byte(tc.Arguments), &inp)
				blocks = append(blocks, map[string]any{
					"type":  "tool_use",
					"id":    tc.ID,
					"name":  tc.Name,
					"input": inp,
				})
			}
			wireMsgs = append(wireMsgs, map[string]any{"role": "assistant", "content": blocks})
		case "tool":
			wireMsgs = append(wireMsgs, map[string]any{
				"role": "user",
				"content": []map[string]any{{
					"type":        "tool_result",
					"tool_use_id": m.ToolCallID,
					"content":     m.Content,
				}},
			})
		}
	}

	payload := map[string]any{
		"model":      model,
		"max_tokens": 4096,
		"messages":   wireMsgs,
		"stream":     true,
	}
	if systemPrompt != "" {
		payload["system"] = systemPrompt
	}
	if len(tools) > 0 {
		wireTools := make([]map[string]any, 0, len(tools))
		for _, t := range tools {
			wireTools = append(wireTools, map[string]any{
				"name":         t.Name,
				"description":  t.Description,
				"input_schema": t.Parameters,
			})
		}
		payload["tools"] = wireTools
	}

	bodyBytes, _ := json.Marshal(payload)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("x-api-key", apiKey)
	req.Header.Set("anthropic-version", "2023-06-01")

	client := &http.Client{Timeout: 120 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return nil, fmt.Errorf("anthropic HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(b)))
	}

	res := &LLMResponse{}
	var contentSB strings.Builder
	activeBlocks := map[int]*ToolCall{}
	blockOrder := []int{}

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if !strings.HasPrefix(line, "data:") {
			continue
		}
		data := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		var ev struct {
			Type         string `json:"type"`
			Index        int    `json:"index"`
			ContentBlock struct {
				Type string `json:"type"`
				ID   string `json:"id"`
				Name string `json:"name"`
			} `json:"content_block"`
			Delta struct {
				Type        string `json:"type"`
				Text        string `json:"text"`
				PartialJSON string `json:"partial_json"`
			} `json:"delta"`
		}
		if err := json.Unmarshal([]byte(data), &ev); err != nil {
			continue
		}
		switch ev.Type {
		case "content_block_start":
			if ev.ContentBlock.Type == "tool_use" {
				activeBlocks[ev.Index] = &ToolCall{ID: ev.ContentBlock.ID, Name: ev.ContentBlock.Name}
				blockOrder = append(blockOrder, ev.Index)
			}
		case "content_block_delta":
			if ev.Delta.Type == "text_delta" && ev.Delta.Text != "" {
				contentSB.WriteString(ev.Delta.Text)
				if onDelta != nil {
					onDelta(ev.Delta.Text)
				}
			} else if ev.Delta.Type == "input_json_delta" {
				if tc, ok := activeBlocks[ev.Index]; ok {
					tc.Arguments += ev.Delta.PartialJSON
				}
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}
	res.Content = contentSB.String()
	for _, idx := range blockOrder {
		tc := activeBlocks[idx]
		if tc.Arguments == "" {
			tc.Arguments = "{}"
		}
		res.ToolCalls = append(res.ToolCalls, *tc)
	}
	return res, nil
}

func streamGemini(
	ctx context.Context,
	baseURL, apiKey, model string,
	messages []ChatMsg,
	tools []ToolSpec,
	onDelta func(string),
) (*LLMResponse, error) {
	if baseURL == "" {
		baseURL = "https://generativelanguage.googleapis.com"
	}
	endpoint := fmt.Sprintf("%s/v1beta/models/%s:streamGenerateContent?alt=sse&key=%s", strings.TrimRight(baseURL, "/"), model, apiKey)

	var sysParts []map[string]any
	contents := make([]map[string]any, 0, len(messages))
	for _, m := range messages {
		switch m.Role {
		case "system":
			sysParts = append(sysParts, map[string]any{"text": m.Content})
		case "user":
			contents = append(contents, map[string]any{
				"role":  "user",
				"parts": []map[string]any{{"text": m.Content}},
			})
		case "assistant":
			parts := []map[string]any{}
			if m.Content != "" {
				parts = append(parts, map[string]any{"text": m.Content})
			}
			for _, tc := range m.ToolCalls {
				var args any = map[string]any{}
				_ = json.Unmarshal([]byte(tc.Arguments), &args)
				parts = append(parts, map[string]any{
					"functionCall": map[string]any{"name": tc.Name, "args": args},
				})
			}
			contents = append(contents, map[string]any{"role": "model", "parts": parts})
		case "tool":
			name := m.ToolName
			if name == "" {
				name = "tool"
			}
			contents = append(contents, map[string]any{
				"role": "user",
				"parts": []map[string]any{{
					"functionResponse": map[string]any{
						"name":     name,
						"response": map[string]any{"result": m.Content},
					},
				}},
			})
		}
	}

	payload := map[string]any{"contents": contents}
	if len(sysParts) > 0 {
		payload["systemInstruction"] = map[string]any{"parts": sysParts}
	}
	if len(tools) > 0 {
		decls := make([]map[string]any, 0, len(tools))
		for _, t := range tools {
			decls = append(decls, map[string]any{
				"name":        t.Name,
				"description": t.Description,
				"parameters":  t.Parameters,
			})
		}
		payload["tools"] = []map[string]any{{"functionDeclarations": decls}}
	}

	bodyBytes, _ := json.Marshal(payload)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")

	client := &http.Client{Timeout: 120 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return nil, fmt.Errorf("gemini HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(b)))
	}

	res := &LLMResponse{}
	var contentSB strings.Builder
	tcIdx := 0

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if !strings.HasPrefix(line, "data:") {
			continue
		}
		data := strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		var chunk struct {
			Candidates []struct {
				Content struct {
					Parts []struct {
						Text         string `json:"text"`
						FunctionCall *struct {
							Name string          `json:"name"`
							Args json.RawMessage `json:"args"`
						} `json:"functionCall"`
					} `json:"parts"`
				} `json:"content"`
			} `json:"candidates"`
		}
		if err := json.Unmarshal([]byte(data), &chunk); err != nil {
			continue
		}
		if len(chunk.Candidates) == 0 {
			continue
		}
		for _, p := range chunk.Candidates[0].Content.Parts {
			if p.Text != "" {
				contentSB.WriteString(p.Text)
				if onDelta != nil {
					onDelta(p.Text)
				}
			}
			if p.FunctionCall != nil {
				tcIdx++
				argsStr := string(p.FunctionCall.Args)
				if argsStr == "" {
					argsStr = "{}"
				}
				res.ToolCalls = append(res.ToolCalls, ToolCall{
					ID:        fmt.Sprintf("gem_call_%d", tcIdx),
					Name:      p.FunctionCall.Name,
					Arguments: argsStr,
				})
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}
	res.Content = contentSB.String()
	return res, nil
}
