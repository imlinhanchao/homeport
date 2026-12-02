enum RiskLevel { readonly, write, blocked }

class SafetyResult {
  final RiskLevel level;
  final String reason;

  const SafetyResult(this.level, this.reason);
}

class CommandSafety {
  static final List<({RegExp re, String reason})> _hardBlockPatterns = [
    (re: RegExp(r':\s*\(\s*\)\s*\{'), reason: 'fork bomb pattern detected'),
    (
      re: RegExp(r'\brm\b[^\n;|&]*--no-preserve-root', caseSensitive: false),
      reason: 'rm --no-preserve-root is forbidden',
    ),
    (
      re: RegExp(r'\brm\b\s+-[a-zA-Z]*[rf][a-zA-Z]*\s+(/(\*|\s|$)|/\s)', caseSensitive: false),
      reason: 'destructive rm targeting root filesystem is forbidden',
    ),
    (
      re: RegExp(r'\b(mkfs(\.[a-z0-9]+)?|wipefs|fdisk|parted|gdisk)\b', caseSensitive: false),
      reason: 'disk partitioning/formatting command is forbidden',
    ),
    (
      re: RegExp(r'\bdd\b[^\n;|&]*\bof=/dev/', caseSensitive: false),
      reason: 'raw dd write to /dev/ block device is forbidden',
    ),
    (
      re: RegExp(r'>\s*/dev/(sd|vd|xvd|nvme|hd|mmcblk|disk)'),
      reason: 'direct redirect to block device is forbidden',
    ),
    (
      re: RegExp(r'>\s*/etc/(passwd|shadow|sudoers|fstab)'),
      reason: 'direct overwrite of critical system file is forbidden',
    ),
    (
      re: RegExp(r'\b(shutdown|reboot|poweroff|halt|init\s+[06]|stop-computer|restart-computer)\b', caseSensitive: false),
      reason: 'system shutdown/reboot is blocked from automated tools',
    ),
    (
      re: RegExp(r'\bdiskutil\s+(erasedisk|erasevolume|partitiondisk|apfs\s+deletecontainer)\b', caseSensitive: false),
      reason: 'destructive macOS diskutil operation is forbidden',
    ),
    (
      re: RegExp(r'\b(format-volume|clear-disk|initialize-disk|diskpart)\b', caseSensitive: false),
      reason: 'destructive Windows disk/partition operation is forbidden',
    ),
    (
      re: RegExp(r'\bformat\s+[a-z]:', caseSensitive: false),
      reason: 'Windows drive format command is forbidden',
    ),
    (
      re: RegExp(r'\b(rd|rmdir|del|erase)\b[^\n|&]*(/[sq]|/s\b)[^\n|&]*[a-z]:\\(\s|$|\*)', caseSensitive: false),
      reason: 'destructive Windows root drive delete is forbidden',
    ),
    (
      re: RegExp(r'\bremove-item\b[^\n|&]*-recurse[^\n|&]*[a-z]:\\(\s|$|["' "'" r']|\*)', caseSensitive: false),
      reason: 'destructive PowerShell Remove-Item on drive root is forbidden',
    ),
  ];

  static const Set<String> _readOnlyAllowlist = {
    // Linux & common POSIX
    'ls', 'll', 'stat', 'file', 'df', 'du', 'free', 'uptime', 'uname', 'hostname',
    'whoami', 'id', 'ps', 'pgrep', 'top', 'vmstat', 'iostat', 'mpstat', 'sar',
    'lscpu', 'lsblk', 'lsof', 'ss', 'netstat', 'ip', 'ping', 'dig', 'nslookup',
    'host', 'cat', 'head', 'tail', 'grep', 'egrep', 'fgrep', 'awk', 'cut', 'sort',
    'uniq', 'wc', 'tr', 'date', 'env', 'printenv', 'which', 'whereis', 'journalctl',
    'systemctl', 'docker', 'dmesg', 'find', 'echo', 'pwd', 'readlink', 'nproc',
    'sed', 'lsmod', 'sysctl', 'timedatectl', 'hostnamectl', 'last', 'who', 'w',
    'git',
    // macOS
    'sw_vers', 'vm_stat', 'ioreg', 'system_profiler', 'scutil', 'diskutil',
    'launchctl', 'pmset', 'ifconfig', 'networksetup',
    // Windows CMD & PowerShell
    'ver', 'systeminfo', 'tasklist', 'ipconfig', 'qprocess', 'driverquery', 'arp',
    'sc', 'dir', 'type', 'findstr', 'where', 'get-process', 'get-service',
    'get-ciminstance', 'get-wmiobject', 'get-volume', 'get-psdrive', 'get-disk',
    'get-partition', 'get-nettcpconnection', 'get-netipaddress', 'get-netadapter',
    'get-winevent', 'get-eventlog', 'get-childitem', 'get-content', 'get-item',
    'get-computerinfo', 'get-hotfix', 'select-object', 'select', 'where-object',
    'sort-object', 'measure-object', 'format-table', 'ft', 'format-list', 'fl',
    'out-string', 'convertto-json', 'write-output',
  };

  static SafetyResult classifyCommand(String cmd) => _classifyDepth(cmd, 0);

  static SafetyResult _classifyDepth(String cmd, int depth) {
    if (depth > 3) {
      return const SafetyResult(RiskLevel.write, 'nested shell wrapper depth exceeded');
    }
    final trimmed = cmd.trim();
    if (trimmed.isEmpty) {
      return const SafetyResult(RiskLevel.write, 'empty command');
    }

    for (final bp in _hardBlockPatterns) {
      if (bp.re.hasMatch(trimmed)) {
        return SafetyResult(RiskLevel.blocked, bp.reason);
      }
    }

    if (trimmed.contains('>') ||
        trimmed.contains(r'$(') ||
        trimmed.contains('`') ||
        trimmed.contains('\n')) {
      return const SafetyResult(
        RiskLevel.write,
        'contains redirection, subshell substitution, or multiline script',
      );
    }

    for (var i = 0; i < trimmed.length; i++) {
      if (trimmed[i] == '&') {
        if (i + 1 < trimmed.length && trimmed[i + 1] == '&') {
          i++;
          continue;
        }
        return const SafetyResult(RiskLevel.write, 'contains background operator &');
      }
    }

    final unwrapped = _unwrapShellWrapper(trimmed);
    if (unwrapped != null) {
      if (unwrapped.encoded) {
        return const SafetyResult(RiskLevel.write, 'encoded shell command requires approval');
      }
      return _classifyDepth(unwrapped.inner, depth + 1);
    }

    final segments = _splitPipelineSegments(trimmed);
    if (segments.isEmpty) {
      return const SafetyResult(RiskLevel.write, 'could not parse command segments');
    }

    for (final seg in segments) {
      final tokens = _tokenizeWords(seg);
      if (tokens.isEmpty) {
        return const SafetyResult(RiskLevel.write, 'empty pipeline segment');
      }
      var idx = 0;
      if (tokens[0] == 'LC_ALL=C' || tokens[0].contains('=')) {
        idx++;
      }
      if (idx >= tokens.length) {
        return const SafetyResult(RiskLevel.write, 'variable assignment only');
      }
      final bin = _normalizeCommandName(tokens[idx]);
      final args = tokens.sublist(idx + 1);

      if (bin == 'powershell' || bin == 'pwsh' || bin == 'cmd') {
        final subWrap = _unwrapShellWrapper(seg);
        if (subWrap != null) {
          if (subWrap.encoded) {
            return const SafetyResult(RiskLevel.write, 'encoded shell command requires approval');
          }
          final sub = _classifyDepth(subWrap.inner, depth + 1);
          if (sub.level != RiskLevel.readonly) return sub;
          continue;
        }
      }

      if (!_readOnlyAllowlist.contains(bin)) {
        return SafetyResult(RiskLevel.write, "executable '$bin' requires write/ops approval");
      }
      final dangerous = _checkDangerousArgs(bin, args, seg);
      if (dangerous.isNotEmpty) {
        return SafetyResult(RiskLevel.write, dangerous);
      }
    }

    return const SafetyResult(RiskLevel.readonly, 'vetted read-only diagnostic command');
  }

  static String _normalizeCommandName(String raw) {
    var b = raw.trim();
    final slash = b.lastIndexOf(RegExp(r'[/\\]'));
    if (slash >= 0) b = b.substring(slash + 1);
    b = b.toLowerCase();
    if (b.endsWith('.exe')) b = b.substring(0, b.length - 4);
    return b;
  }

  static ({String inner, bool encoded})? _unwrapShellWrapper(String seg) {
    final tokens = _tokenizeWords(seg);
    if (tokens.length < 2) return null;
    final bin = _normalizeCommandName(tokens[0]);
    if (bin == 'powershell' || bin == 'pwsh') {
      for (var i = 1; i < tokens.length; i++) {
        final low = tokens[i].toLowerCase();
        if (low == '-encodedcommand' || low == '-enc' || low == '-e') {
          return (inner: '', encoded: true);
        }
        if ((low == '-command' || low == '-c') && i + 1 < tokens.length) {
          final inner = (i + 2 == tokens.length)
              ? tokens[i + 1]
              : tokens.sublist(i + 1).join(' ');
          return (inner: inner, encoded: false);
        }
      }
    } else if (bin == 'cmd') {
      for (var i = 1; i < tokens.length; i++) {
        if (tokens[i].toLowerCase() == '/c' && i + 1 < tokens.length) {
          final inner = (i + 2 == tokens.length)
              ? tokens[i + 1]
              : tokens.sublist(i + 1).join(' ');
          return (inner: inner, encoded: false);
        }
      }
    }
    return null;
  }

  static String _checkDangerousArgs(String bin, List<String> args, String rawSeg) {
    final lowerSeg = rawSeg.toLowerCase();
    if (lowerSeg.contains('/etc/shadow') ||
        lowerSeg.contains('.ssh/id_') ||
        lowerSeg.contains(r'.ssh\id_') ||
        lowerSeg.contains('/etc/sudoers') ||
        lowerSeg.contains(r'\config\sam') ||
        lowerSeg.contains(r'\config\system') ||
        lowerSeg.contains('ntds.dit')) {
      return 'accessing sensitive authentication files requires approval';
    }

    switch (bin) {
      case 'systemctl':
        const allowed = {
          'status', 'list-units', 'list-unit-files',
          'is-active', 'is-enabled', 'show', '--failed',
        };
        for (final a in args) {
          if (a.startsWith('-') && a != '--failed') continue;
          if (allowed.contains(a)) return '';
          return "systemctl subcommand '$a' is mutating";
        }
        return 'systemctl requires explicit read-only subcommand';
      case 'docker':
        if (args.isEmpty) return 'docker requires subcommand';
        final sub = args[0];
        if (const {'ps', 'stats', 'logs', 'inspect', 'images', 'info', 'version'}.contains(sub)) {
          return '';
        }
        if ((sub == 'network' || sub == 'volume') && args.length >= 2 && args[1] == 'ls') {
          return '';
        }
        return "docker subcommand '$sub' requires approval";
      case 'git':
        if (args.isEmpty) return 'git requires subcommand';
        const allowedGit = {'status', 'log', 'diff', 'show', 'branch', 'tag', 'rev-parse'};
        for (final a in args) {
          if (a.startsWith('-')) continue;
          if (allowedGit.contains(a)) return '';
          return "git subcommand '$a' requires approval";
        }
        return 'git requires read-only subcommand';
      case 'ip':
        for (final a in args) {
          if (const {'add', 'del', 'delete', 'set', 'flush', 'replace', 'change'}.contains(a)) {
            return "ip mutation subcommand '$a' requires approval";
          }
        }
      case 'find':
        for (final a in args) {
          if (const {'-delete', '-exec', '-execdir', '-ok', '-okdir'}.contains(a)) {
            return "find with '$a' requires approval";
          }
        }
      case 'sed':
        for (final a in args) {
          if (a.startsWith('-i') || a == '--in-place') {
            return 'sed in-place edit requires approval';
          }
        }
      case 'awk':
        if (lowerSeg.contains('system(') || lowerSeg.contains('| getline')) {
          return 'awk system() execution requires approval';
        }
      case 'sysctl':
        for (final a in args) {
          if (a == '-w' || a.contains('=')) return 'sysctl write requires approval';
        }
      case 'top':
        if (!args.any((a) => a.contains('b') || a.contains('l'))) {
          return 'interactive top without -b (Linux) or -l (macOS) batch flag';
        }
      case 'diskutil':
        if (args.isEmpty) return 'diskutil requires subcommand';
        final sub = args[0].toLowerCase();
        if (sub == 'list' || sub == 'info') return '';
        if ((sub == 'apfs' || sub == 'cs') && args.length >= 2 && args[1].toLowerCase() == 'list') {
          return '';
        }
        return "diskutil subcommand '$sub' requires approval";
      case 'launchctl':
        if (args.isEmpty) return 'launchctl requires subcommand';
        final sub = args[0].toLowerCase();
        if (sub == 'list' || sub == 'print') return '';
        return "launchctl subcommand '$sub' requires approval";
      case 'pmset':
        if (args.isNotEmpty && args[0] == '-g') return '';
        return 'pmset mutation requires approval';
      case 'sc':
        if (args.isEmpty) return 'sc requires subcommand';
        final sub = args[0].toLowerCase();
        if (const {'query', 'queryex', 'qc', 'qdescription'}.contains(sub)) return '';
        return "sc subcommand '$sub' requires approval";
      case 'ifconfig':
        for (final a in args) {
          if (const {'up', 'down', 'inet', 'delete', 'mtu'}.contains(a.toLowerCase())) {
            return 'ifconfig mutation requires approval';
          }
        }
      case 'networksetup':
        for (final a in args) {
          final low = a.toLowerCase();
          if (low.startsWith('-get') || low.startsWith('-list')) return '';
        }
        return 'networksetup mutation requires approval';
    }
    return '';
  }

  static List<String> _splitPipelineSegments(String s) {
    final segs = <String>[];
    final cur = StringBuffer();
    var inSingle = false, inDouble = false, braceDepth = 0;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == r'\' && !inSingle && i + 1 < s.length && _isEscapable(s[i + 1])) {
        cur.write(ch);
        cur.write(s[i + 1]);
        i++;
        continue;
      }
      if (ch == "'" && !inDouble) {
        inSingle = !inSingle;
        cur.write(ch);
        continue;
      }
      if (ch == '"' && !inSingle) {
        inDouble = !inDouble;
        cur.write(ch);
        continue;
      }
      if (!inSingle && !inDouble) {
        if (ch == '{') {
          braceDepth++;
        } else if (ch == '}' && braceDepth > 0) {
          braceDepth--;
        }
        if (braceDepth == 0) {
          if (ch == ';' || ch == '|') {
            if (ch == '|' && i + 1 < s.length && s[i + 1] == '|') i++;
            final seg = cur.toString().trim();
            if (seg.isNotEmpty) segs.add(seg);
            cur.clear();
            continue;
          }
          if (ch == '&' && i + 1 < s.length && s[i + 1] == '&') {
            i++;
            final seg = cur.toString().trim();
            if (seg.isNotEmpty) segs.add(seg);
            cur.clear();
            continue;
          }
        }
      }
      cur.write(ch);
    }
    final last = cur.toString().trim();
    if (last.isNotEmpty) segs.add(last);
    return segs;
  }

  static bool _isEscapable(String b) =>
      b == "'" || b == '"' || b == r'\' || b == ' ' || b == ';' || b == '|';

  static List<String> _tokenizeWords(String s) {
    final out = <String>[];
    final cur = StringBuffer();
    var inSingle = false, inDouble = false;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == r'\' && !inSingle && i + 1 < s.length && _isEscapable(s[i + 1])) {
        i++;
        cur.write(s[i]);
        continue;
      }
      if (ch == "'" && !inDouble) {
        inSingle = !inSingle;
        continue;
      }
      if (ch == '"' && !inSingle) {
        inDouble = !inDouble;
        continue;
      }
      if (!inSingle && !inDouble && (ch == ' ' || ch == '\t')) {
        if (cur.isNotEmpty) {
          out.add(cur.toString());
          cur.clear();
        }
        continue;
      }
      cur.write(ch);
    }
    if (cur.isNotEmpty) out.add(cur.toString());
    return out;
  }
}
