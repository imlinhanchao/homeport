package agent

import (
	"fmt"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

var (
	oscEscapeRe    = regexp.MustCompile(`(?s)(?:\x1b\]|\x{009d}).*?(?:\x07|\x1b\\|\x{009c}|$)`)
	dcsEscapeRe    = regexp.MustCompile(`(?s)(?:\x1b[PX^_]|[\x{0090}\x{0098}\x{009e}\x{009f}]).*?(?:\x1b\\|\x{009c}|$)`)
	csiEscapeRe    = regexp.MustCompile(`(?:\x1b\[|\x{009b})[0-?]*[ -/]*(?:[@-~]|$)`)
	shortEscapeRe  = regexp.MustCompile(`\x1b[ -/]*[@-~]`)
	pemKeyRe       = regexp.MustCompile(`(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)`)
	authHeaderRe   = regexp.MustCompile(`(?im)(\b(?:(?:proxy-)?authorization|(?:set-)?cookie)["']?[ \t]*[:=][ \t]*)[^\r\n]+`)
	kvSecretRe     = regexp.MustCompile(`(?i)(["']?\b(?:[a-z0-9]+[_-]){0,6}(?:password|passwd|passphrase|secret(?:[_-]?access[_-]?key)?|api[_-]?key|token)["']?\s*[:=]\s*)(?:"(?:\\.|[^"\\])*(?:"|$)|'(?:\\.|[^'\\])*(?:'|$)|[^\s&,;]+)`)
	bearerSecretRe = regexp.MustCompile(`(?i)(\bBearer[ \t]+)[a-z0-9._~+/=:-]+`)
)

// StripTerminalEscapes removes OSC/DCS/CSI/ESC terminal control sequences and non-printable runes while preserving lines and tabs.
func StripTerminalEscapes(text string) string {
	if text == "" {
		return ""
	}
	plain := oscEscapeRe.ReplaceAllString(text, "")
	plain = dcsEscapeRe.ReplaceAllString(plain, "")
	plain = csiEscapeRe.ReplaceAllString(plain, "")
	plain = shortEscapeRe.ReplaceAllString(plain, "")
	plain = strings.ReplaceAll(plain, "\r\n", "\n")
	plain = strings.ReplaceAll(plain, "\r", "\n")

	var sb strings.Builder
	sb.Grow(len(plain))
	for _, r := range plain {
		if r == '\n' || r == '\t' {
			sb.WriteRune(r)
			continue
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || unicode.Is(unicode.Cs, r) || unicode.Is(unicode.Co, r) {
			continue
		}
		sb.WriteRune(r)
	}
	return sb.String()
}

// RedactForLLM strips terminal control sequences and scrubs common credential patterns before sending text to an LLM.
func RedactForLLM(text string, secrets ...string) string {
	cleaned := StripTerminalEscapes(text)
	if cleaned == "" {
		return ""
	}
	scrubbed := pemKeyRe.ReplaceAllString(cleaned, "[REDACTED_PRIVATE_KEY]")
	scrubbed = authHeaderRe.ReplaceAllString(scrubbed, "${1}[REDACTED]")
	scrubbed = kvSecretRe.ReplaceAllString(scrubbed, "${1}[REDACTED]")
	scrubbed = bearerSecretRe.ReplaceAllString(scrubbed, "${1}[REDACTED]")
	for _, s := range secrets {
		if s != "" {
			scrubbed = strings.ReplaceAll(scrubbed, s, "[REDACTED]")
		}
	}
	return scrubbed
}

// TruncateUTF8 slices text to at most maxBytes on a valid UTF-8 rune boundary, returning whether truncation occurred.
func TruncateUTF8(text string, maxBytes int, keepTail bool) (string, bool) {
	if maxBytes <= 0 {
		return "", text != ""
	}
	if len(text) <= maxBytes {
		return text, false
	}
	if keepTail {
		start := len(text) - maxBytes
		for start < len(text) && !utf8.RuneStart(text[start]) {
			start++
		}
		return text[start:], true
	}
	end := maxBytes
	for end > 0 && !utf8.RuneStart(text[end]) {
		end--
	}
	return text[:end], true
}

// ValidateSingleLineCommand ensures a suggested or reviewed shell command is a single printable line <= 4096 bytes.
func ValidateSingleLineCommand(cmd string) error {
	trimmed := strings.TrimSpace(cmd)
	if trimmed == "" || len(trimmed) > 4096 {
		return fmt.Errorf("command must be a non-empty single line up to 4096 bytes")
	}
	for _, r := range trimmed {
		if r == '\r' || r == '\n' || r == 0x2800 {
			return fmt.Errorf("command contains disallowed line break or invisible character")
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || unicode.Is(unicode.Cs, r) || unicode.Is(unicode.Co, r) {
			return fmt.Errorf("command contains disallowed control or invisible character")
		}
		if unicode.Is(unicode.Zs, r) && r != ' ' {
			return fmt.Errorf("command contains disallowed whitespace separator")
		}
	}
	return nil
}

// ValidateCWD sanitizes an optional working directory path reported by the terminal.
func ValidateCWD(cwd string) string {
	trimmed := strings.TrimSpace(cwd)
	if trimmed == "" || len(trimmed) > 1024 {
		return ""
	}
	for _, r := range trimmed {
		if r == '\r' || r == '\n' || unicode.IsControl(r) || unicode.Is(unicode.Cf, r) || unicode.Is(unicode.Cs, r) || unicode.Is(unicode.Co, r) {
			return ""
		}
	}
	return trimmed
}
