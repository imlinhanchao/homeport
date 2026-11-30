package auth

import (
	"testing"
	"time"
)

func TestTOTPGenerateAndValidate(t *testing.T) {
	// RFC 6238 test secret ("12345678901234567890" -> GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ)
	secret := "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
	ts := time.Unix(59, 0).UTC()
	if !ValidateTOTP(secret, "287082", ts) {
		t.Fatal("expected RFC 6238 test vector 287082 to validate at t=59")
	}

	// Test generated secret roundtrip
	gen, err := GenerateTOTPSecret()
	if err != nil {
		t.Fatalf("GenerateTOTPSecret: %v", err)
	}
	uri := BuildOTPAuthURI("ServerMaster", "admin", gen)
	if len(uri) < 20 {
		t.Fatalf("unexpected otpauth URI: %s", uri)
	}
	if ValidateTOTP(gen, "000000", ts) && ValidateTOTP(gen, "999999", ts) {
		t.Fatal("invalid codes should not both validate")
	}
}
