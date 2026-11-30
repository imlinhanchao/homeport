package config

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Config holds runtime settings for the Server Master daemon.
type Config struct {
	ListenAddr string
	DataDir    string
	MasterKey  []byte
	JWTSecret  []byte
}

// Load resolves configuration from flags/env and ensures persistent MasterKey and JWTSecret exist.
func Load(listenAddr, dataDir string) (*Config, error) {
	if listenAddr == "" {
		if v := os.Getenv("SERVER_MASTER_LISTEN"); v != "" {
			listenAddr = v
		} else if p := os.Getenv("PORT"); p != "" {
			if strings.HasPrefix(p, ":") {
				listenAddr = p
			} else {
				listenAddr = ":" + p
			}
		} else {
			listenAddr = ":8080"
		}
	}
	if dataDir == "" {
		if v := os.Getenv("DATA_DIR"); v != "" {
			dataDir = v
		} else {
			dataDir = "./data"
		}
	}

	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, fmt.Errorf("create data dir: %w", err)
	}

	masterKey, err := loadOrGenerateKey(os.Getenv("MASTER_KEY"), filepath.Join(dataDir, ".master_key"))
	if err != nil {
		return nil, fmt.Errorf("master key: %w", err)
	}

	jwtSecret, err := loadOrGenerateKey(os.Getenv("JWT_SECRET"), filepath.Join(dataDir, ".jwt_secret"))
	if err != nil {
		return nil, fmt.Errorf("jwt secret: %w", err)
	}

	return &Config{
		ListenAddr: listenAddr,
		DataDir:    dataDir,
		MasterKey:  masterKey,
		JWTSecret:  jwtSecret,
	}, nil
}

func loadOrGenerateKey(envVal, filePath string) ([]byte, error) {
	if strings.TrimSpace(envVal) != "" {
		raw := strings.TrimSpace(envVal)
		if b, err := hex.DecodeString(raw); err == nil && len(b) == 32 {
			return b, nil
		}
		if len(raw) == 32 {
			return []byte(raw), nil
		}
		return nil, fmt.Errorf("key must be 32 raw bytes or 64 hex chars")
	}

	if data, err := os.ReadFile(filePath); err == nil {
		raw := strings.TrimSpace(string(data))
		if b, err := hex.DecodeString(raw); err == nil && len(b) == 32 {
			return b, nil
		}
	}

	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		return nil, err
	}
	if err := os.WriteFile(filePath, []byte(hex.EncodeToString(key)+"\n"), 0o600); err != nil {
		return nil, err
	}
	return key, nil
}
