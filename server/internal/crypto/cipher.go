package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
)

// Cipher provides AES-256-GCM authenticated encryption for credentials and provider API keys.
type Cipher struct {
	key []byte
}

// NewCipher validates the 32-byte key and returns a Cipher instance.
func NewCipher(key []byte) (*Cipher, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("aes-256-gcm requires a 32-byte key, got %d", len(key))
	}
	cp := make([]byte, 32)
	copy(cp, key)
	return &Cipher{key: cp}, nil
}

// EncryptBytes encrypts plaintext using a random 12-byte nonce prepended to the ciphertext.
func (c *Cipher) EncryptBytes(plaintext []byte) ([]byte, error) {
	block, err := aes.NewCipher(c.key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, err
	}
	return gcm.Seal(nonce, nonce, plaintext, nil), nil
}

// DecryptBytes decrypts a nonce-prefixed AES-256-GCM ciphertext.
func (c *Cipher) DecryptBytes(ciphertext []byte) ([]byte, error) {
	block, err := aes.NewCipher(c.key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonceSize := gcm.NonceSize()
	if len(ciphertext) < nonceSize {
		return nil, errors.New("ciphertext too short")
	}
	nonce, payload := ciphertext[:nonceSize], ciphertext[nonceSize:]
	return gcm.Open(nil, nonce, payload, nil)
}

// EncryptJSON marshals v as JSON and encrypts it.
func (c *Cipher) EncryptJSON(v any) ([]byte, error) {
	data, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	return c.EncryptBytes(data)
}

// DecryptJSON decrypts ciphertext and unmarshals JSON into dst.
func (c *Cipher) DecryptJSON(ciphertext []byte, dst any) error {
	plain, err := c.DecryptBytes(ciphertext)
	if err != nil {
		return err
	}
	return json.Unmarshal(plain, dst)
}

// HashToken returns a lowercase hex SHA-256 digest of a bearer/refresh/MCP token.
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// GenerateRandomToken generates n random bytes formatted as hex with a prefix.
func GenerateRandomToken(prefix string, numBytes int) (string, error) {
	b := make([]byte, numBytes)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return prefix + hex.EncodeToString(b), nil
}
