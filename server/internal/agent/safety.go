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
	{regexp.MustCompile(`>\s*/dev/(sd|vd|xvd|nvme|hd|mmcblk|disk)`), "direct redirect to block device is forbidden"},
	{regexp.MustCompile(`>\s*/etc/(passwd|shadow|sudoers|fstab)`), "direct overwrite of critical system file is forbidden"},
	{regexp.MustCompile(`(?i)\b(shutdown|reboot|poweroff|halt|init\s+[06]|stop-computer|restart-computer)\b`), "system shutdown/reboot is blocked from automated tools"},
	// macOS disk destruction
	{regexp.MustCompile(`(?i)\bdiskutil\s+(erasedisk|erasevolume|partitiondisk|apfs\s+deletecontainer)\b`), "destructive macOS diskutil operation is forbidden"},
	// Windows disk / filesystem destruction
	{regexp.MustCompile(`(?i)\b(format-volume|clear-disk|initialize-disk|diskpart)\b`), "destructive Windows disk/partition operation is forbidden"},
	{regexp.MustCompile(`(?i)\bformat\s+[a-z]:`), "Windows drive format command is forbidden"},
	{regexp.MustCompile(`(?i)\b(rd|rmdir|del|erase)\b[^\n|&]*(/[sq]|/s\b)[^\n|&]*[a-z]:\\(\s|$|\*)`), "destructive Windows root drive delete is forbidden"},
	{regexp.MustCompile(`(?i)\bremove-item\b[^\n|&]*-recurse[^\n|&]*[a-z]:\\(\s|$|["']|\*)`), "destructive PowerShell Remove-Item on drive root is forbidden"},
}

var readOnlyAllowlist = map[string]bool{
	// Linux & common POSIX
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

	// macOS (Darwin) diagnostics
	"sw_vers": true, "vm_stat": true, "ioreg": true, "system_profiler": true, "scutil": true,
	"diskutil": true, "launchctl": true, "pmset": true, "ifconfig": true, "networksetup": true,
	"tmutil": true,

	// Windows CMD & PowerShell read-only cmdlets (normalized lowercase)
	"ver": true, "systeminfo": true, "tasklist": true, "ipconfig": true, "qprocess": true,
	"driverquery": true, "arp": true, "sc": true, "dir": true, "type": true, "findstr": true, "where": true,
	"get-process": true, "get-service": true, "get-ciminstance": true, "get-wmiobject": true,
	"get-volume": true, "get-psdrive": true, "get-disk": true, "get-partition": true,
	"get-nettcpconnection": true, "get-netipaddress": true, "get-netadapter": true,
	"get-winevent": true, "get-eventlog": true, "get-childitem": true, "get-content": true,
	"get-item": true, "get-computerinfo": true, "get-hotfix": true,
	"select-object": true, "select": true, "where-object": true, "sort-object": true,
	"measure-object": true, "format-table": true, "ft": true, "format-list": true, "fl": true,
	"out-string": true, "convertto-json": true, "write-output": true,
}

var safeStderrRedirectRe = regexp.MustCompile(`(^|\s)(?:2>\s*/dev/null|2>&1)(\s|$|\||;|&&)`)

func sanitizeSafeStderrRedirects(cmd string) string {
	s := cmd
	for {
		next := safeStderrRedirectRe.ReplaceAllString(s, "${1} ${2}")
		if next == s {
			break
		}
		s = next
	}
	return strings.TrimSpace(s)
}

// ClassifyCommand inspects a Linux, macOS, or Windows shell command and categorizes it as readonly, write, or blocked.
func ClassifyCommand(cmd string) SafetyResult {
	return classifyCommandDepth(cmd, 0)
}

func classifyCommandDepth(cmd string, depth int) SafetyResult {
	if depth > 3 {
		return SafetyResult{Level: RiskWrite, Reason: "nested shell wrapper depth exceeded"}
	}
	trimmed := strings.TrimSpace(cmd)
	if trimmed == "" {
		return SafetyResult{Level: RiskWrite, Reason: "empty command"}
	}

	for _, bp := range hardBlockPatterns {
		if bp.re.MatchString(trimmed) {
			return SafetyResult{Level: RiskBlocked, Reason: bp.reason}
		}
	}

	sanitized := sanitizeSafeStderrRedirects(trimmed)
	if sanitized == "" {
		return SafetyResult{Level: RiskWrite, Reason: "empty command"}
	}

	// Reject shell metacharacters that allow hidden writes or subshell execution in readonly check.
	// Note: Windows comparison like `>=` is not common in cmdlets (PowerShell uses -ge), whereas `>` redirects output.
	if strings.Contains(sanitized, ">") || strings.Contains(sanitized, "$(") || strings.Contains(sanitized, "`") || strings.Contains(sanitized, "\n") {
		return SafetyResult{Level: RiskWrite, Reason: "contains redirection, subshell substitution, or multiline script"}
	}

	// Reject unquoted background '&' (allow '&&')
	for i := 0; i < len(sanitized); i++ {
		if sanitized[i] == '&' {
			if i+1 < len(sanitized) && sanitized[i+1] == '&' {
				i++
				continue
			}
			return SafetyResult{Level: RiskWrite, Reason: "contains background operator &"}
		}
	}

	// Unwrap single PowerShell/CMD invocation when applicable
	if inner, encoded, ok := unwrapShellWrapper(sanitized); ok {
		if encoded {
			return SafetyResult{Level: RiskWrite, Reason: "encoded shell command requires approval"}
		}
		return classifyCommandDepth(inner, depth+1)
	}

	segments := splitPipelineSegments(sanitized)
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
		bin := normalizeCommandName(tokens[idx])
		args := tokens[idx+1:]

		// Handle inline nested powershell/pwsh/cmd in a multi-segment pipeline
		if bin == "powershell" || bin == "pwsh" || bin == "cmd" {
			if inner, encoded, ok := unwrapShellWrapper(seg); ok {
				if encoded {
					return SafetyResult{Level: RiskWrite, Reason: "encoded shell command requires approval"}
				}
				sub := classifyCommandDepth(inner, depth+1)
				if sub.Level != RiskReadOnly {
					return sub
				}
				continue
			}
		}

		if !readOnlyAllowlist[bin] {
			return SafetyResult{Level: RiskWrite, Reason: "executable '" + bin + "' requires write/ops approval"}
		}
		if reason := checkDangerousArgs(bin, args, seg); reason != "" {
			return SafetyResult{Level: RiskWrite, Reason: reason}
		}
	}

	return SafetyResult{Level: RiskReadOnly, Reason: "vetted read-only diagnostic command"}
}

func normalizeCommandName(raw string) string {
	b := strings.TrimSpace(raw)
	if slash := strings.LastIndexAny(b, `/\`); slash >= 0 {
		b = b[slash+1:]
	}
	b = strings.ToLower(b)
	b = strings.TrimSuffix(b, ".exe")
	return b
}

func unwrapShellWrapper(seg string) (inner string, isEncoded bool, ok bool) {
	tokens := tokenizeWords(seg)
	if len(tokens) < 2 {
		return "", false, false
	}
	bin := normalizeCommandName(tokens[0])
	switch bin {
	case "powershell", "pwsh":
		for i := 1; i < len(tokens); i++ {
			low := strings.ToLower(tokens[i])
			if low == "-encodedcommand" || low == "-enc" || low == "-e" {
				return "", true, true
			}
			if (low == "-command" || low == "-c") && i+1 < len(tokens) {
				if i+2 == len(tokens) {
					return tokens[i+1], false, true
				}
				return strings.Join(tokens[i+1:], " "), false, true
			}
		}
	case "cmd":
		for i := 1; i < len(tokens); i++ {
			low := strings.ToLower(tokens[i])
			if low == "/c" && i+1 < len(tokens) {
				if i+2 == len(tokens) {
					return tokens[i+1], false, true
				}
				return strings.Join(tokens[i+1:], " "), false, true
			}
		}
	}
	return "", false, false
}

func checkDangerousArgs(bin string, args []string, rawSeg string) string {
	lowerSeg := strings.ToLower(rawSeg)
	// Sensitive credential files cannot be read automatically
	if strings.Contains(lowerSeg, "/etc/shadow") ||
		strings.Contains(lowerSeg, ".ssh/id_") ||
		strings.Contains(lowerSeg, `.ssh\id_`) ||
		strings.Contains(lowerSeg, "/etc/sudoers") ||
		strings.Contains(lowerSeg, `\config\sam`) ||
		strings.Contains(lowerSeg, `\config\system`) ||
		strings.Contains(lowerSeg, "ntds.dit") {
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
			if strings.Contains(a, "b") || strings.Contains(a, "l") {
				hasBatch = true
			}
		}
		if !hasBatch {
			return "interactive top without -b (Linux) or -l (macOS) batch flag"
		}
	case "diskutil":
		if len(args) == 0 {
			return "diskutil requires subcommand"
		}
		sub := strings.ToLower(args[0])
		if sub == "list" || sub == "info" {
			return ""
		}
		if (sub == "apfs" || sub == "cs") && len(args) >= 2 && strings.ToLower(args[1]) == "list" {
			return ""
		}
		return "diskutil subcommand '" + sub + "' requires approval"
	case "launchctl":
		if len(args) == 0 {
			return "launchctl requires subcommand"
		}
		sub := strings.ToLower(args[0])
		if sub == "list" || sub == "print" {
			return ""
		}
		return "launchctl subcommand '" + sub + "' requires approval"
	case "pmset":
		if len(args) >= 1 && args[0] == "-g" {
			return ""
		}
		return "pmset mutation requires approval"
	case "sc":
		if len(args) == 0 {
			return "sc requires subcommand"
		}
		sub := strings.ToLower(args[0])
		if sub == "query" || sub == "queryex" || sub == "qc" || sub == "qdescription" {
			return ""
		}
		return "sc subcommand '" + sub + "' requires approval"
	case "ifconfig":
		for _, a := range args {
			low := strings.ToLower(a)
			if low == "up" || low == "down" || low == "inet" || low == "delete" || low == "mtu" {
				return "ifconfig mutation requires approval"
			}
		}
	case "networksetup":
		for _, a := range args {
			if strings.HasPrefix(strings.ToLower(a), "-get") || strings.HasPrefix(strings.ToLower(a), "-list") {
				return ""
			}
		}
		return "networksetup mutation requires approval"
	case "tmutil":
		if len(args) == 0 {
			return "tmutil requires subcommand"
		}
		sub := strings.ToLower(args[0])
		switch sub {
		case "listlocalsnapshots", "listlocalsnapshotdates", "listbackups", "status", "destinationinfo":
			return ""
		default:
			return "tmutil subcommand '" + sub + "' requires approval"
		}
	}
	return ""
}

func splitPipelineSegments(s string) []string {
	var segs []string
	var cur strings.Builder
	inSingle, inDouble := false, false
	braceDepth := 0
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if ch == '\\' && !inSingle && i+1 < len(s) && isEscapableChar(s[i+1]) {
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
			if ch == '{' {
				braceDepth++
			} else if ch == '}' && braceDepth > 0 {
				braceDepth--
			}
			if braceDepth == 0 {
				if ch == ';' || ch == '|' {
					if ch == '|' && i+1 < len(s) && s[i+1] == '|' {
						i++
					}
					if seg := strings.TrimSpace(cur.String()); seg != "" {
						segs = append(segs, seg)
					}
					cur.Reset()
					continue
				}
				if ch == '&' && i+1 < len(s) && s[i+1] == '&' {
					i++
					if seg := strings.TrimSpace(cur.String()); seg != "" {
						segs = append(segs, seg)
					}
					cur.Reset()
					continue
				}
			}
		}
		cur.WriteByte(ch)
	}
	if seg := strings.TrimSpace(cur.String()); seg != "" {
		segs = append(segs, seg)
	}
	return segs
}

func isEscapableChar(b byte) bool {
	return b == '\'' || b == '"' || b == '\\' || b == ' ' || b == ';' || b == '|'
}

func tokenizeWords(s string) []string {
	var out []string
	var cur strings.Builder
	inSingle, inDouble := false, false
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if ch == '\\' && !inSingle && i+1 < len(s) && isEscapableChar(s[i+1]) {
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
