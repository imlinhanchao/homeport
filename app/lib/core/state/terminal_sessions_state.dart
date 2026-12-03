import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xterm/xterm.dart';
import 'app_state.dart';

class TerminalSessionEntry {
  final String key;
  final String serverId;
  final String label;
  final Terminal terminal;
  final TerminalController controller;
  WebSocketChannel? ws;
  SSHSession? sshSession;
  String? sessionId;
  bool connected;
  bool isDirectSsh;
  StreamSubscription? sub;
  StreamSubscription? sshErrSub;
  StreamController<List<int>>? utf8In;
  String currentCwd = '';
  bool lineEmpty = true;
  bool suppressAutoOnLine = false;
  bool oscPromptSupported = false;
  bool oscAtPrompt = false;

  TerminalSessionEntry({
    required this.key,
    required this.serverId,
    required this.label,
    this.sessionId,
    this.connected = false,
    this.isDirectSsh = false,
  })  : terminal = Terminal(maxLines: 10000),
        controller = TerminalController();

  String recentOutputTail({int maxLines = 25}) {
    try {
      final h = terminal.buffer.height;
      final w = terminal.viewWidth > 0 ? terminal.viewWidth : 80;
      if (h <= 0) return '';
      final start = h > maxLines ? h - maxLines : 0;
      final out = <String>[];
      for (var i = start; i < h; i++) {
        final line = terminal.buffer.lines[i].getText(0, w).trimRight();
        if (line.isNotEmpty) out.add(line);
      }
      return out.join('\n');
    } catch (_) {
      return '';
    }
  }
}

class TerminalSessionsState {
  final List<TerminalSessionEntry> sessions;
  final String activeKey;
  final bool ctrlActive;
  final bool altActive;
  final bool autoQuickAi;
  final int revision;

  const TerminalSessionsState({
    this.sessions = const [],
    this.activeKey = '',
    this.ctrlActive = false,
    this.altActive = false,
    this.autoQuickAi = true,
    this.revision = 0,
  });

  TerminalSessionEntry? get activeSession {
    for (final s in sessions) {
      if (s.key == activeKey) return s;
    }
    return sessions.isNotEmpty ? sessions.first : null;
  }

  TerminalSessionsState copyWith({
    List<TerminalSessionEntry>? sessions,
    String? activeKey,
    bool? ctrlActive,
    bool? altActive,
    bool? autoQuickAi,
    int? revision,
  }) {
    return TerminalSessionsState(
      sessions: sessions ?? this.sessions,
      activeKey: activeKey ?? this.activeKey,
      ctrlActive: ctrlActive ?? this.ctrlActive,
      altActive: altActive ?? this.altActive,
      autoQuickAi: autoQuickAi ?? this.autoQuickAi,
      revision: revision ?? (this.revision + 1),
    );
  }
}

class TerminalSessionsController extends StateNotifier<TerminalSessionsState> {
  final Ref _ref;
  int _seq = 0;

  void Function(String sessionKey, String initialText, bool autoTriggered)? onQuickAiIntercept;

  TerminalSessionsController(this._ref) : super(const TerminalSessionsState());

  String focusOrOpen(String serverId, {String? resumeSessionId}) {
    if (resumeSessionId != null && resumeSessionId.isNotEmpty) {
      final bySid = state.sessions.where((s) => s.sessionId == resumeSessionId).firstOrNull;
      if (bySid != null) {
        state = state.copyWith(activeKey: bySid.key);
        if (!bySid.connected) reconnect(bySid.key);
        return bySid.key;
      }
      return openTab(serverId, resumeSessionId: resumeSessionId);
    }

    final existing = state.sessions.where((s) => s.serverId == serverId && s.connected).firstOrNull;
    if (existing != null) {
      state = state.copyWith(activeKey: existing.key);
      return existing.key;
    }
    return openTab(serverId);
  }

  String openTab(String serverId, {String? resumeSessionId}) {
    final srv = _ref.read(appProvider).servers.where((s) => s.id == serverId).firstOrNull;
    _seq++;
    final key = '$serverId-${DateTime.now().millisecondsSinceEpoch}-$_seq';
    final entry = TerminalSessionEntry(
      key: key,
      serverId: serverId,
      label: srv?.name ?? serverId,
      sessionId: resumeSessionId,
    );
    state = state.copyWith(
      sessions: [...state.sessions, entry],
      activeKey: key,
    );
    _connectEntry(entry);
    return key;
  }

  void reconnect(String key) {
    final entry = state.sessions.where((s) => s.key == key).firstOrNull;
    if (entry == null) return;
    _connectEntry(entry);
  }

  void _disposeEntryStreams(TerminalSessionEntry tab) {
    tab.sub?.cancel();
    tab.sub = null;
    tab.sshErrSub?.cancel();
    tab.sshErrSub = null;
    tab.utf8In?.close();
    tab.utf8In = null;
    tab.ws?.sink.close();
    tab.ws = null;
    tab.sshSession?.close();
    tab.sshSession = null;
  }

  void _connectEntry(TerminalSessionEntry tab) {
    _disposeEntryStreams(tab);

    final app = _ref.read(appProvider);
    if (app.useRemoteServer) {
      _connectRemoteWs(tab);
    } else {
      unawaited(_connectDirectSsh(tab));
    }
  }

  String _applyModifierKeys(String data) {
    var out = data;
    if (state.ctrlActive && out.length == 1) {
      final code = out.toUpperCase().codeUnitAt(0);
      if (code >= 64 && code <= 95) {
        out = String.fromCharCode(code - 64);
      }
      state = state.copyWith(ctrlActive: false);
    } else if (state.altActive && out.length == 1) {
      out = '\x1b$out';
      state = state.copyWith(altActive: false);
    }
    return out;
  }

  static bool _hasControlChars(String text) {
    for (final r in text.runes) {
      if (r < 0x20 || r == 0x7F) return true;
    }
    return false;
  }

  static bool _startsWithCjk(String text) {
    final trimmed = text.trimLeft();
    if (trimmed.isEmpty) return false;
    final first = trimmed.runes.first;
    return first >= 0x4E00 && first <= 0x9FFF;
  }

  static String _decodeOsc7Path(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('file://')) {
      try {
        final uri = Uri.parse(trimmed);
        return Uri.decodeComponent(uri.path);
      } catch (_) {
        return '';
      }
    }
    return trimmed.startsWith('/') ? trimmed : '';
  }

  void _trackSentInput(TerminalSessionEntry tab, String text) {
    if (text.isEmpty) return;
    if (text.endsWith('\r') || text.endsWith('\n') || text == '\x03') {
      tab.lineEmpty = true;
      tab.suppressAutoOnLine = false;
    } else if (text == '\x15') {
      tab.lineEmpty = true;
    } else {
      tab.lineEmpty = false;
    }
  }

  void _attachTerminalHooks(
    TerminalSessionEntry tab,
    void Function(List<int> bytes) writeTransport,
  ) {
    tab.currentCwd = '';
    tab.lineEmpty = true;
    tab.suppressAutoOnLine = false;
    tab.oscPromptSupported = false;
    tab.oscAtPrompt = false;

    tab.terminal.onPrivateOSC = (code, args) {
      final payload = args.join(';');
      if (code == '7') {
        final path = _decodeOsc7Path(payload);
        if (path.isNotEmpty && path != tab.currentCwd) {
          tab.currentCwd = path;
          if (mounted) state = state.copyWith();
        }
      } else if (code == '133') {
        final marker = args.isNotEmpty ? args.first : '';
        if (marker == 'A' || marker == 'B') {
          tab.oscPromptSupported = true;
          tab.oscAtPrompt = true;
          tab.lineEmpty = true;
          tab.suppressAutoOnLine = false;
        } else if (marker == 'C' || marker == 'D') {
          tab.oscAtPrompt = false;
        }
      }
    };

    tab.terminal.onOutput = (data) {
      final canIntercept = state.autoQuickAi &&
          onQuickAiIntercept != null &&
          tab.connected &&
          !tab.terminal.isUsingAltBuffer &&
          !tab.suppressAutoOnLine &&
          tab.lineEmpty &&
          (!tab.oscPromptSupported || tab.oscAtPrompt);
      if (canIntercept &&
          data.isNotEmpty &&
          !_hasControlChars(data) &&
          (_startsWithCjk(data) || data.startsWith('？'))) {
        final initial = data.startsWith('？') ? data.substring(1).trimLeft() : data;
        onQuickAiIntercept!(tab.key, initial, true);
        return;
      }
      final out = _applyModifierKeys(data);
      _trackSentInput(tab, out);
      writeTransport(utf8.encode(out));
    };
  }

  void _connectRemoteWs(TerminalSessionEntry tab) {
    final api = _ref.read(appProvider.notifier).api;
    final cols = tab.terminal.viewWidth > 0 ? tab.terminal.viewWidth : 80;
    final rows = tab.terminal.viewHeight > 0 ? tab.terminal.viewHeight : 24;
    final sidParam = tab.sessionId != null ? '&session_id=${Uri.encodeQueryComponent(tab.sessionId!)}' : '';
    final wsUri = api.buildWsUri('/api/v1/ws/terminal/${tab.serverId}?cols=$cols&rows=$rows$sidParam');

    final channel = WebSocketChannel.connect(wsUri);
    tab.ws = channel;
    tab.isDirectSsh = false;
    tab.connected = true;
    state = state.copyWith();

    final utf8Controller = StreamController<List<int>>();
    tab.utf8In = utf8Controller;
    utf8Controller.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((decoded) {
      tab.terminal.write(decoded);
    });

    _attachTerminalHooks(tab, (bytes) {
      channel.sink.add(Uint8List.fromList(bytes));
    });

    tab.terminal.onResize = (w, h, pw, ph) {
      channel.sink.add(jsonEncode({'type': 'resize', 'cols': w, 'rows': h}));
    };

    var receivedFrame = false;
    tab.sub = channel.stream.listen(
      (msg) {
        receivedFrame = true;
        if (msg is List<int>) {
          utf8Controller.add(msg);
        } else if (msg is String) {
          try {
            final j = jsonDecode(msg) as Map<String, dynamic>;
            if (j['type'] == 'session') {
              tab.sessionId = j['session_id'] as String?;
              if (j['resumed'] == true) {
                tab.terminal.write('\r\n\x1b[36m[Homeport] 已恢复断线驻留会话\x1b[0m\r\n');
              }
              state = state.copyWith();
            } else if (j['type'] == 'error') {
              tab.terminal.write('\r\n\x1b[31m[SSH Error] ${j['message']}\x1b[0m\r\n');
            } else if (j['type'] == 'exit') {
              tab.terminal.write('\r\n\x1b[33m[Exited ${j['code']}]\x1b[0m\r\n');
              tab.connected = false;
              state = state.copyWith();
            }
          } catch (_) {
            tab.terminal.write(msg);
          }
        }
      },
      onDone: () {
        tab.connected = false;
        if (mounted) state = state.copyWith();
      },
      onError: (_) {
        if (!receivedFrame) {
          final ctrl = _ref.read(appProvider.notifier);
          if (ctrl.vault.getServer(tab.serverId) != null) {
            ctrl.markServerUnreachable();
            _disposeEntryStreams(tab);
            unawaited(_connectDirectSsh(tab));
            return;
          }
        }
        tab.connected = false;
        if (mounted) state = state.copyWith();
      },
    );
  }

  Future<void> _connectDirectSsh(TerminalSessionEntry tab) async {
    final pool = _ref.read(appProvider.notifier).sshPool;
    final cols = tab.terminal.viewWidth > 0 ? tab.terminal.viewWidth : 80;
    final rows = tab.terminal.viewHeight > 0 ? tab.terminal.viewHeight : 24;

    tab.isDirectSsh = true;
    tab.connected = true;
    tab.terminal.write('\x1b[36m[Homeport] 正在建立直连 SSH 会话...\x1b[0m\r\n');
    if (mounted) state = state.copyWith();

    try {
      final session = await pool.openShell(tab.serverId, cols: cols, rows: rows);
      if (!mounted || !state.sessions.any((s) => s.key == tab.key)) {
        session.close();
        return;
      }

      tab.sshSession = session;
      tab.connected = true;
      state = state.copyWith();

      final utf8Controller = StreamController<List<int>>();
      tab.utf8In = utf8Controller;
      utf8Controller.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((decoded) {
        tab.terminal.write(decoded);
      });

      _attachTerminalHooks(tab, (bytes) {
        session.write(Uint8List.fromList(bytes));
      });

      tab.terminal.onResize = (w, h, pw, ph) {
        session.resizeTerminal(w, h, pw, ph);
      };

      tab.sub = session.stdout.listen(utf8Controller.add);
      tab.sshErrSub = session.stderr.listen(utf8Controller.add);

      unawaited(session.done.then((_) {
        tab.connected = false;
        final code = session.exitCode;
        tab.terminal.write('\r\n\x1b[33m[SSH Closed${code != null ? ' ($code)' : ''}]\x1b[0m\r\n');
        if (mounted) state = state.copyWith();
      }).catchError((Object e) {
        tab.connected = false;
        tab.terminal.write('\r\n\x1b[31m[SSH Error] $e\x1b[0m\r\n');
        if (mounted) state = state.copyWith();
      }));
    } catch (e) {
      tab.connected = false;
      tab.terminal.write('\r\n\x1b[31m[SSH Error] $e\x1b[0m\r\n');
      if (mounted) state = state.copyWith();
    }
  }

  void setActive(String key) {
    if (state.activeKey == key) return;
    state = state.copyWith(activeKey: key);
  }

  void closeTab(String key) {
    final idx = state.sessions.indexWhere((s) => s.key == key);
    if (idx < 0) return;
    final tab = state.sessions[idx];
    _disposeEntryStreams(tab);
    tab.controller.dispose();
    final remaining = List<TerminalSessionEntry>.from(state.sessions)..removeAt(idx);
    var nextKey = state.activeKey;
    if (nextKey == key) {
      nextKey = remaining.isNotEmpty ? remaining.last.key : '';
    }
    state = state.copyWith(sessions: remaining, activeKey: nextKey);
  }

  void closeAll() {
    for (final tab in state.sessions) {
      _disposeEntryStreams(tab);
      tab.controller.dispose();
    }
    state = const TerminalSessionsState();
  }

  void closeRemoteSessions() {
    final remaining = <TerminalSessionEntry>[];
    for (final tab in state.sessions) {
      if (!tab.isDirectSsh) {
        _disposeEntryStreams(tab);
        tab.controller.dispose();
      } else {
        remaining.add(tab);
      }
    }
    var nextKey = state.activeKey;
    if (!remaining.any((s) => s.key == nextKey)) {
      nextKey = remaining.isNotEmpty ? remaining.last.key : '';
    }
    state = state.copyWith(sessions: remaining, activeKey: nextKey);
  }

  TerminalSessionEntry? _resolveEntry(String? key) {
    if (key != null && key.isNotEmpty) {
      return state.sessions.where((s) => s.key == key).firstOrNull;
    }
    return state.activeSession;
  }

  Future<String?> copySelection([String? key]) async {
    final entry = _resolveEntry(key);
    if (entry == null) return null;
    final selection = entry.controller.selection;
    if (selection == null) return null;
    final text = entry.terminal.buffer.getText(selection);
    await Clipboard.setData(ClipboardData(text: text));
    entry.controller.clearSelection();
    return text;
  }

  Future<bool> pasteFromClipboard([String? key]) async {
    final entry = _resolveEntry(key);
    if (entry == null) return false;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return false;
    if (state.ctrlActive || state.altActive) {
      state = state.copyWith(ctrlActive: false, altActive: false);
    }
    entry.terminal.paste(text);
    entry.controller.clearSelection();
    return true;
  }

  void selectAll([String? key]) {
    final entry = _resolveEntry(key);
    if (entry == null) return;
    final height = entry.terminal.buffer.height;
    if (height <= 0) return;
    entry.controller.setSelection(
      entry.terminal.buffer.createAnchor(0, 0),
      entry.terminal.buffer.createAnchor(entry.terminal.viewWidth, height - 1),
      mode: SelectionMode.line,
    );
  }

  void toggleCtrl() {
    state = state.copyWith(ctrlActive: !state.ctrlActive);
  }

  void toggleAlt() {
    state = state.copyWith(altActive: !state.altActive);
  }

  void toggleAutoQuickAi() {
    state = state.copyWith(autoQuickAi: !state.autoQuickAi);
  }

  void _writeTransport(TerminalSessionEntry tab, String text) {
    final bytes = Uint8List.fromList(utf8.encode(text));
    if (tab.ws != null) {
      tab.ws!.sink.add(bytes);
    } else if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    }
  }

  void sendRaw(String raw) {
    final tab = state.activeSession;
    if (tab == null) return;
    _trackSentInput(tab, raw);
    _writeTransport(tab, raw);
  }

  void fillCommand(String cmd, [String? key]) {
    final entry = _resolveEntry(key);
    if (entry == null) return;
    final clean = cmd.replaceAll(RegExp(r'[\r\n]+$'), '');
    if (clean.isEmpty || _hasControlChars(clean)) return;
    final payload = entry.terminal.bracketedPasteMode
        ? '\x1b[200~$clean\x1b[201~'
        : clean;
    entry.lineEmpty = false;
    _writeTransport(entry, payload);
  }

  void sendRawBypassAuto(String text, [String? key]) {
    final entry = _resolveEntry(key);
    if (entry == null || text.isEmpty) return;
    entry.suppressAutoOnLine = true;
    entry.lineEmpty = false;
    _writeTransport(entry, text);
  }

  @override
  void dispose() {
    for (final tab in state.sessions) {
      _disposeEntryStreams(tab);
      tab.controller.dispose();
    }
    super.dispose();
  }
}

final terminalSessionsProvider =
    StateNotifierProvider<TerminalSessionsController, TerminalSessionsState>((ref) {
  final ctrl = TerminalSessionsController(ref);
  ref.listen<bool>(appProvider.select((s) => s.isAuthenticated), (prev, next) {
    if (prev == true && !next) {
      ctrl.closeRemoteSessions();
    }
  });
  return ctrl;
});
