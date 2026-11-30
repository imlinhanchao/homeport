package agent

import (
	"regexp"
	"strings"
)

// RiskLevel indicates command classification for Agent & MCP safety guardrails.
type RiskLevel string

const (
	RiskReadOnly RiskLevel = "readonly"
	RiskWrite    RiskLevel = "write"
	RiskBlocked  RiskLevel = "blocked"
)

// SafetyResult holds the classification and explanation for a shell command.
type SafetyResult struct {
	Level  RiskLevel `json:"level"`
	Reason string    `json:"reason"`
}

var hardBlockPatterns = []*struct {
	re     *regexp.Regexp
	reason string
}{
	{regexp.MustCompile(`:\s*\(\s*\)\s*\{`), "fork bomb pattern detected"},
	{regexp.MustCompile(`(?i)\brm\b[^\n;|&]*--no-preserve-root`), "rm --no-preserve-root is forbidden"},
	{regexp.MustCompile(`(?i)\brm\b\s+-[a-zA-Z]*[rf][a-zA-Z]*\s+(/(\*|\s|$)|/\s)`), "destructive rm targeting root filesystem is forbidden"},
	{regexp.MustCompile(`(?i)\b(mkfs(\.[a-z0-9]+)?|wipefs|fdisk|parted|gdisk)\b`), "disk partitioning/formatting command is forbidden"},
	{regexp.MustCompile(`(?i)\bdd\b[^\n;|&]*\bof=/dev/`), "raw dd write to /dev/ block device is forbidden"},
	{regexp.MustCompile(`>\s*/dev/(sd|vd|xvd|nvme|hd|mmcblk)`), "direct redirect to block device is forbidden"},
	{regexp.MustCompile(`>\s*/etc/(passwd|shadow|sudoers|fstab)`), "direct overwrite of critical system file is forbidden"},
	{regexp.MustCompile(`(?i)\b(shutdown|reboot|poweroff|halt|init\s+[06])\b`), "system shutdown/reboot is blocked from automated tools"},
}

var readOnlyAllowlist = map[string]bool{
	"ls": true, "ll": true, "stat": true, "file": true, "df": true, "du": true,
	"free": true, "uptime": true, "uname": true, "hostname": true, "whoami": true,
	"id": true, "ps": true, "pgrep": true, "top": true, "vmstat": true, "iostat": true,
	"mpstat": true, "sar": true, "lscpu": true, "lsblk": true, "lsof": true, "ss": true,
	"netstat": true, "ip": true, "ping": true, "dig": true, "nslookup": true, "host": true,
	"cat": true, "head": true, "tail": true, "grep": true, "egrep": true, "fgrep": true,
	"awk": true, "cut": true, "sort": true, "uniq": true, "wc": true, "tr": true,
	"date": true, "env": true, "printenv": true, "which": true, "whereis": true,
	"journalctl": true, "systemctl": true, "docker": true, "dmesg": true, "find": true,
	"echo": true, "pwd": true, "readlink": true, "nproc": true, "sed": true,
	"lsmod": true, "sysctl": true, "timedatectl": true, "hostnamectl": true, "last": true, "who": true, "w": true,
}

// ClassifyCommand inspects a Linux shell command and categorizes it as readonly, write, or blocked.
func ClassifyCommand(cmd string) SafetyResult {
	trimmed := strings.TrimSpace(cmd)
	if trimmed == "" {
		return SafetyResult{Level: RiskWrite, Reason: "empty command"}
	}

	for _, bp := range hardBlockPatterns {
		if bp.re.MatchString(trimmed) {
			return SafetyResult{Level: RiskBlocked, Reason: bp.reason}
		}
	}

	// Reject shell metacharacters that allow hidden writes or subshell execution in readonly check
	if strings.Contains(trimmed, ">") || strings.Contains(trimmed, "$(") || strings.Contains(trimmed, "`") || strings.Contains(trimmed, "\n") {
		return SafetyResult{Level: RiskWrite, Reason: "contains redirection, subshell substitution, or multiline script"}
	}

	// Reject unquoted background '&' (allow '&&')
	for i := 0; i < len(trimmed); i++ {
		if trimmed[i] == '&' {
			if i+1 < len(trimmed) && trimmed[i+1] == '&' {
				i++
				continue
			}
			return SafetyResult{Level: RiskWrite, Reason: "contains background operator &"}
		}
	}

	segments := splitPipelineSegments(trimmed)
	if len(segments) == 0 {
		return SafetyResult{Level: RiskWrite, Reason: "could not parse command segments"}
	}

	for _, seg := range segments {
		tokens := tokenizeWords(seg)
		if len(tokens) == 0 {
			return SafetyResult{Level: RiskWrite, Reason: "empty pipeline segment"}
		}
		idx := 0
		if tokens[0] == "LC_ALL=C" || strings.Contains(tokens[0], "=") {
			idx++
		}
		if idx >= len(tokens) {
			return SafetyResult{Level: RiskWrite, Reason: "variable assignment only"}
		}
		bin := tokens[idx]
		if slash := strings.LastIndex(bin, "/"); slash >= 0 {
			bin = bin[slash+1:]
		}
		args := tokens[idx+1:]

		if !readOnlyAllowlist[bin] {
			return SafetyResult{Level: RiskWrite, Reason: "executable '" + bin + "' requires write/ops approval"}
		}
		if reason := checkDangerousArgs(bin, args, seg); reason != "" {
			return SafetyResult{Level: RiskWrite, Reason: reason}
		}
	}

	return SafetyResult{Level: RiskReadOnly, Reason: "vetted read-only diagnostic command"}
}

func checkDangerousArgs(bin string, args []string, rawSeg string) string {
	lowerSeg := strings.ToLower(rawSeg)
	// Sensitive credential files cannot be read automatically
	if strings.Contains(lowerSeg, "/etc/shadow") || strings.Contains(lowerSeg, ".ssh/id_") || strings.Contains(lowerSeg, "/etc/sudoers") {
		return "accessing sensitive authentication files requires approval"
	}

	switch bin {
	case "systemctl":
		allowedSub := map[string]bool{
			"status": true, "list-units": true, "list-unit-files": true,
			"is-active": true, "is-enabled": true, "show": true, "--failed": true,
		}
		for _, a := range args {
			if strings.HasPrefix(a, "-") && a != "--failed" {
				continue
			}
			if allowedSub[a] {
				return ""
			}
			return "systemctl subcommand '" + a + "' is mutating"
		}
		return "systemctl requires explicit read-only subcommand"
	case "docker":
		if len(args) == 0 {
			return "docker requires subcommand"
		}
		sub := args[0]
		if sub == "ps" || sub == "stats" || sub == "logs" || sub == "inspect" || sub == "images" || sub == "info" || sub == "version" {
			return ""
		}
		if (sub == "network" || sub == "volume") && len(args) >= 2 && args[1] == "ls" {
			return ""
		}
		return "docker subcommand '" + sub + "' requires approval"
	case "ip":
		if len(args) == 0 {
			return ""
		}
		for _, a := range args {
			if a == "add" || a == "del" || a == "delete" || a == "set" || a == "flush" || a == "replace" || a == "change" {
				return "ip mutation subcommand '" + a + "' requires approval"
			}
		}
	case "find":
		for _, a := range args {
			if a == "-delete" || a == "-exec" || a == "-execdir" || a == "-ok" || a == "-okdir" {
				return "find with '" + a + "' requires approval"
			}
		}
	case "sed":
		for _, a := range args {
			if strings.HasPrefix(a, "-i") || a == "--in-place" {
				return "sed in-place edit requires approval"
			}
		}
	case "awk":
		if strings.Contains(lowerSeg, "system(") || strings.Contains(lowerSeg, "| getline") {
			return "awk system() execution requires approval"
		}
	case "sysctl":
		for _, a := range args {
			if a == "-w" || strings.Contains(a, "=") {
				return "sysctl write requires approval"
			}
		}
	case "top":
		hasBatch := false
		for _, a := range args {
			if strings.Contains(a, "b") {
				hasBatch = true
			}
		}
		if !hasBatch {
			return "interactive top without -b batch flag"
		}
	}
	return ""
}

func splitPipelineSegments(s string) []string {
	var segs []string
	var cur strings.Builder
	inSingle, inDouble := false, false
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if ch == '\\' && !inSingle && i+1 < len(s) {
			cur.WriteByte(ch)
			cur.WriteByte(s[i+1])
			i++
			continue
		}
		if ch == '\'' && !inDouble {
			inSingle = !inSingle
			cur.WriteByte(ch)
			continue
		}
		if ch == '"' && !inSingle {
			inDouble = !inDouble
			cur.WriteByte(ch)
			continue
		}
		if !inSingle && !inDouble {
			if ch == ';' || ch == '|' {
				if ch == '|' && i+1 < len(s) && s[i+1] == '|' {
					i++
				}
				segs = append(segs, strings.TrimSpace(cur.String()))
				cur.Reset()
				continue
			}
			if ch == '&' && i+1 < len(s) && s[i+1] == '&' {
				i++
				segs = append(segs, strings.TrimSpace(cur.String()))
				cur.Reset()
				continue
			}
		}
		cur.WriteByte(ch)
	}
	if strings.TrimSpace(cur.String()) != "" {
		segs = append(segs, strings.TrimSpace(cur.String()))
	}
	return segs
}

func tokenizeWords(s string) []string {
	var out []string
	var cur strings.Builder
	inSingle, inDouble := false, false
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if ch == '\\' && !inSingle && i+1 < len(s) {
			i++
			cur.WriteByte(s[i])
			continue
		}
		if ch == '\'' && !inDouble {
			inSingle = !inSingle
			continue
		}
		if ch == '"' && !inSingle {
			inDouble = !inDouble
			continue
		}
		if !inSingle && !inDouble && (ch == ' ' || ch == '\t') {
			if cur.Len() > 0 {
				out = append(out, cur.String())
				cur.Reset()
			}
			continue
		}
		cur.WriteByte(ch)
	}
	if cur.Len() > 0 {
		out = append(out, cur.String())
	}
	return out
}
