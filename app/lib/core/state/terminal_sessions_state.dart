import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xterm/xterm.dart';
import 'app_state.dart';

class TerminalSessionEntry {
  final String key;
  final String serverId;
  final String label;
  final Terminal terminal;
  WebSocketChannel? ws;
  String? sessionId;
  bool connected;
  StreamSubscription? sub;
  StreamController<List<int>>? utf8In;

  TerminalSessionEntry({
    required this.key,
    required this.serverId,
    required this.label,
    this.sessionId,
    this.connected = false,
  }) : terminal = Terminal(maxLines: 10000);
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

  void _connectEntry(TerminalSessionEntry tab) {
    tab.sub?.cancel();
    tab.utf8In?.close();
    tab.ws?.sink.close();

    final api = _ref.read(appProvider.notifier).api;
    final cols = tab.terminal.viewWidth > 0 ? tab.terminal.viewWidth : 80;
    final rows = tab.terminal.viewHeight > 0 ? tab.terminal.viewHeight : 24;
    final sidParam = tab.sessionId != null ? '&session_id=${Uri.encodeQueryComponent(tab.sessionId!)}' : '';
    final wsUri = api.buildWsUri('/api/v1/ws/terminal/${tab.serverId}?cols=$cols&rows=$rows$sidParam');

    final channel = WebSocketChannel.connect(wsUri);
    tab.ws = channel;
    tab.connected = true;
    state = state.copyWith();

    final utf8Controller = StreamController<List<int>>();
    tab.utf8In = utf8Controller;
    utf8Controller.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((decoded) {
      tab.terminal.write(decoded);
    });

    tab.terminal.onOutput = (data) {
      var out = data;
      if (state.ctrlActive && out.length == 1) {
        final code = out.toUpperCase().codeUnitAt(0);
        if (code >= 64 && code <= 95) {
          out = String.fromCharCode(code - 64);
        }
        state = state.copyWith(ctrlActive: false);
      } else if (state.altActive && out.isNotEmpty) {
        out = '\x1b$out';
        state = state.copyWith(altActive: false);
      }
      channel.sink.add(Uint8List.fromList(utf8.encode(out)));
    };

    tab.terminal.onResize = (w, h, pw, ph) {
      channel.sink.add(jsonEncode({'type': 'resize', 'cols': w, 'rows': h}));
    };

    tab.sub = channel.stream.listen(
      (msg) {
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
        tab.connected = false;
        if (mounted) state = state.copyWith();
      },
    );
  }

  void setActive(String key) {
    if (state.activeKey == key) return;
    state = state.copyWith(activeKey: key);
  }

  void closeTab(String key) {
    final idx = state.sessions.indexWhere((s) => s.key == key);
    if (idx < 0) return;
    final tab = state.sessions[idx];
    tab.sub?.cancel();
    tab.utf8In?.close();
    tab.ws?.sink.close();
    final remaining = List<TerminalSessionEntry>.from(state.sessions)..removeAt(idx);
    var nextKey = state.activeKey;
    if (nextKey == key) {
      nextKey = remaining.isNotEmpty ? remaining.last.key : '';
    }
    state = state.copyWith(sessions: remaining, activeKey: nextKey);
  }

  void closeAll() {
    for (final tab in state.sessions) {
      tab.sub?.cancel();
      tab.utf8In?.close();
      tab.ws?.sink.close();
    }
    state = const TerminalSessionsState();
  }

  void toggleCtrl() {
    state = state.copyWith(ctrlActive: !state.ctrlActive);
  }

  void toggleAlt() {
    state = state.copyWith(altActive: !state.altActive);
  }

  void sendRaw(String raw) {
    final tab = state.activeSession;
    if (tab == null || tab.ws == null) return;
    tab.ws!.sink.add(Uint8List.fromList(utf8.encode(raw)));
  }

  @override
  void dispose() {
    for (final tab in state.sessions) {
      tab.sub?.cancel();
      tab.utf8In?.close();
      tab.ws?.sink.close();
    }
    super.dispose();
  }
}

final terminalSessionsProvider =
    StateNotifierProvider<TerminalSessionsController, TerminalSessionsState>((ref) {
  final ctrl = TerminalSessionsController(ref);
  ref.listen<bool>(appProvider.select((s) => s.isAuthenticated), (prev, next) {
    if (prev == true && !next) {
      ctrl.closeAll();
    }
  });
  return ctrl;
});
