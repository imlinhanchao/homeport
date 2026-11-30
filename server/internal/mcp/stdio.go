package mcp

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

// RunStdioBridge bridges newline-delimited JSON-RPC from stdin to a remote Server Master /mcp HTTP endpoint.
func RunStdioBridge(ctx context.Context, serverURL, token string) error {
	endpoint := strings.TrimRight(serverURL, "/")
	if !strings.HasSuffix(endpoint, "/mcp") {
		endpoint += "/mcp"
	}
	client := &http.Client{Timeout: 90 * time.Second}
	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)

	for scanner.Scan() {
		select {
		case <-ctx.Done():
			return nil
		default:
		}
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewBufferString(line))
		if err != nil {
			return err
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Accept", "application/json, text/event-stream")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		resp, err := client.Do(req)
		if err != nil {
			_, _ = fmt.Fprintf(os.Stderr, "mcp-stdio request error: %v\n", err)
			continue
		}
		respBody, _ := io.ReadAll(resp.Body)
		_ = resp.Body.Close()
		trimmed := strings.TrimSpace(string(respBody))
		if resp.StatusCode == http.StatusAccepted || trimmed == "" {
			continue
		}
		_, _ = fmt.Fprintln(os.Stdout, trimmed)
	}
	return scanner.Err()
}
