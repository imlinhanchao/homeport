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

  TerminalSessionEntry({
    required this.key,
    required this.serverId,
    required this.label,
    this.sessionId,
    this.connected = false,
    this.isDirectSsh = false,
  })  : terminal = Terminal(maxLines: 10000),
        controller = TerminalController();
}

class TerminalSessionsState {
  final List<TerminalSessionEntry> sessions;
  final String activeKey;
  final bool ctrlActive;
  final bool altActive;
  final int revision;

  const TerminalSessionsState({
    this.sessions = const [],
    this.activeKey = '',
    this.ctrlActive = false,
    this.altActive = false,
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
    int? revision,
  }) {
    return TerminalSessionsState(
      sessions: sessions ?? this.sessions,
      activeKey: activeKey ?? this.activeKey,
      ctrlActive: ctrlActive ?? this.ctrlActive,
      altActive: altActive ?? this.altActive,
      revision: revision ?? (this.revision + 1),
    );
  }
}

class TerminalSessionsController extends StateNotifier<TerminalSessionsState> {
  final Ref _ref;
  int _seq = 0;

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

    tab.terminal.onOutput = (data) {
      final out = _applyModifierKeys(data);
      channel.sink.add(Uint8List.fromList(utf8.encode(out)));
    };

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

      tab.terminal.onOutput = (data) {
        final out = _applyModifierKeys(data);
        session.write(Uint8List.fromList(utf8.encode(out)));
      };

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

  void sendRaw(String raw) {
    final tab = state.activeSession;
    if (tab == null) return;
    final bytes = Uint8List.fromList(utf8.encode(raw));
    if (tab.ws != null) {
      tab.ws!.sink.add(bytes);
    } else if (tab.sshSession != null) {
      tab.sshSession!.write(bytes);
    }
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
