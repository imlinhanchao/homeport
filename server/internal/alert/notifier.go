package alert

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"time"

	"server-master/internal/crypto"
	"server-master/internal/store"
)

// EventBroadcaster pushes real-time alert events to connected WebSocket clients.
type EventBroadcaster interface {
	BroadcastEvent(eventType string, payload any)
}

// Notifier dispatches alert notifications to WebSocket clients and HTTP Webhooks.
type Notifier struct {
	st          *store.Store
	cipher      *crypto.Cipher
	broadcaster EventBroadcaster
	client      *http.Client
}

// NewNotifier creates a Notifier.
func NewNotifier(st *store.Store, cipher *crypto.Cipher, broadcaster EventBroadcaster) *Notifier {
	return &Notifier{
		st:          st,
		cipher:      cipher,
		broadcaster: broadcaster,
		client:      &http.Client{Timeout: 8 * time.Second},
	}
}

// Dispatch broadcasts the alert event over WebSocket and sends webhooks to configured channels.
func (n *Notifier) Dispatch(ctx context.Context, ev store.AlertEvent, channelIDs []string) {
	if n.broadcaster != nil {
		n.broadcaster.BroadcastEvent("alert_event", ev)
	}
	if len(channelIDs) == 0 {
		return
	}
	for _, cid := range channelIDs {
		ch, err := n.st.GetNotificationChannel(cid)
		if err != nil || ch == nil || !ch.Enabled {
			continue
		}
		var cfg store.WebhookConfig
		if err := n.cipher.DecryptJSON(ch.ConfigEnc, &cfg); err != nil {
			continue
		}
		go func(c store.WebhookConfig) {
			_ = n.SendWebhook(context.Background(), c, ev)
		}(cfg)
	}
}

// SendWebhook posts a structured JSON payload to a webhook URL, optionally signing with X-ServerMaster-Signature.
func (n *Notifier) SendWebhook(ctx context.Context, cfg store.WebhookConfig, payload any) error {
	body, err := json.Marshal(map[string]any{
		"source":    "server-master",
		"timestamp": time.Now().Unix(),
		"event":     payload,
	})
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, cfg.URL, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "ServerMaster-Alert/1.0")
	for k, v := range cfg.Headers {
		if k != "" {
			req.Header.Set(k, v)
		}
	}
	if cfg.Secret != "" {
		mac := hmac.New(sha256.New, []byte(cfg.Secret))
		_, _ = mac.Write(body)
		req.Header.Set("X-ServerMaster-Signature", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	}

	resp, err := n.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	if resp.StatusCode >= 400 {
		return fmt.Errorf("webhook returned status %d", resp.StatusCode)
	}
	return nil
}
