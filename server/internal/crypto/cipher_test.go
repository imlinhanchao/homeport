package crypto

import (
	"bytes"
	"testing"
)

func TestCipherEncryptDecryptJSON(t *testing.T) {
	key := bytes.Repeat([]byte{0x42}, 32)
	c, err := NewCipher(key)
	if err != nil {
		t.Fatalf("NewCipher: %v", err)
	}

	type secret struct {
		Password    string `json:"password"`
		PrivateKey  string `json:"private_key"`
		SudoPass    string `json:"sudo_password"`
	}
	in := secret{
		Password:   "s3cr3t!",
		PrivateKey: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----",
		SudoPass:   "rootpass",
	}

	enc1, err := c.EncryptJSON(in)
	if err != nil {
		t.Fatalf("EncryptJSON: %v", err)
	}
	enc2, err := c.EncryptJSON(in)
	if err != nil {
		t.Fatalf("EncryptJSON second: %v", err)
	}
	if bytes.Equal(enc1, enc2) {
		t.Fatal("expected distinct nonces for repeated encryptions")
	}

	var out secret
	if err := c.DecryptJSON(enc1, &out); err != nil {
		t.Fatalf("DecryptJSON: %v", err)
	}
	if out != in {
		t.Fatalf("roundtrip mismatch: got %+v want %+v", out, in)
	}

	// Tamper check
	enc1[len(enc1)-1] ^= 0xff
	if err := c.DecryptJSON(enc1, &out); err == nil {
		t.Fatal("expected tampered ciphertext decryption to fail")
	}
}

func TestCipherKeyLength(t *testing.T) {
	if _, err := NewCipher([]byte("short")); err == nil {
		t.Fatal("expected error for invalid key length")
	}
}
