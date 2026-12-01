import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xterm/xterm.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';
import 'agent_sheet.dart';
import 'sftp_sheet.dart';
import 'terminal_key_bar.dart';

class _TerminalTabSession {
  final String key;
  final String serverId;
  final String label;
  final Terminal terminal;
  WebSocketChannel? ws;
  String? sessionId;
  bool connected = false;
  StreamSubscription? sub;
  StreamController<List<int>>? utf8In;

  _TerminalTabSession({
    required this.key,
    required this.serverId,
    required this.label,
    this.sessionId,
  }) : terminal = Terminal(maxLines: 10000);
}

class WorkspaceScreen extends ConsumerStatefulWidget {
  final String? initialServerId;
  final bool openAgentOnStart;
  final bool openSftpOnStart;
  final int openSeq;

  const WorkspaceScreen({
    super.key,
    this.initialServerId,
    this.openAgentOnStart = false,
    this.openSftpOnStart = false,
    this.openSeq = 0,
  });

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  final List<_TerminalTabSession> _tabs = [];
  String _activeKey = '';
  bool _ctrlActive = false;
  bool _altActive = false;
  bool _showAgentSide = false;

  @override
  void initState() {
    super.initState();
    _showAgentSide = widget.openAgentOnStart;
    if (widget.initialServerId != null && widget.initialServerId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusOrOpenTab(widget.initialServerId!);
        if (widget.openSftpOnStart) {
          _openSftpSheet(widget.initialServerId!);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant WorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openSeq != oldWidget.openSeq &&
        widget.initialServerId != null &&
        widget.initialServerId!.isNotEmpty) {
      _focusOrOpenTab(widget.initialServerId!);
      if (widget.openAgentOnStart) {
        _showAgentSide = true;
      }
      if (widget.openSftpOnStart) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openSftpSheet(widget.initialServerId!);
        });
      }
    }
  }

  void _focusOrOpenTab(String serverId) {
    final existing = _tabs.where((t) => t.serverId == serverId && t.connected).firstOrNull;
    if (existing != null) {
      setState(() => _activeKey = existing.key);
      return;
    }
    _openTab(serverId);
  }

  @override
  void dispose() {
    for (final t in _tabs) {
      t.sub?.cancel();
      t.utf8In?.close();
      t.ws?.sink.close();
    }
    super.dispose();
  }

  _TerminalTabSession? get _activeTab {
    for (final t in _tabs) {
      if (t.key == _activeKey) return t;
    }
    return null;
  }

  void _openTab(String serverId, {String? resumeSessionId}) {
    final srv = ref.read(appProvider).servers.where((s) => s.id == serverId).firstOrNull;
    final key = '$serverId-${DateTime.now().millisecondsSinceEpoch}';
    final tab = _TerminalTabSession(
      key: key,
      serverId: serverId,
      label: srv?.name ?? serverId,
      sessionId: resumeSessionId,
    );
    setState(() {
      _tabs.add(tab);
      _activeKey = key;
    });
    _connectTab(tab);
  }

  void _connectTab(_TerminalTabSession tab) {
    tab.sub?.cancel();
    tab.utf8In?.close();
    tab.ws?.sink.close();

    final api = ref.read(appProvider.notifier).api;
    final cols = tab.terminal.viewWidth > 0 ? tab.terminal.viewWidth : 80;
    final rows = tab.terminal.viewHeight > 0 ? tab.terminal.viewHeight : 24;
    final sidParam = tab.sessionId != null ? '&session_id=${Uri.encodeQueryComponent(tab.sessionId!)}' : '';
    final wsUri = api.buildWsUri('/api/v1/ws/terminal/${tab.serverId}?cols=$cols&rows=$rows$sidParam');

    final channel = WebSocketChannel.connect(wsUri);
    tab.ws = channel;
    tab.connected = true;

    final utf8Controller = StreamController<List<int>>();
    tab.utf8In = utf8Controller;
    utf8Controller.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((decoded) {
      tab.terminal.write(decoded);
    });

    tab.terminal.onOutput = (data) {
      var out = data;
      if (_ctrlActive && out.length == 1) {
        final code = out.toUpperCase().codeUnitAt(0);
        if (code >= 64 && code <= 95) {
          out = String.fromCharCode(code - 64);
        }
        setState(() => _ctrlActive = false);
      } else if (_altActive && out.isNotEmpty) {
        out = '\x1b$out';
        setState(() => _altActive = false);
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
              setState(() => tab.sessionId = j['session_id'] as String?);
              if (j['resumed'] == true) {
                tab.terminal.write('\r\n\x1b[36m[Server Master] 已恢复断线驻留会话\x1b[0m\r\n');
              }
            } else if (j['type'] == 'error') {
              tab.terminal.write('\r\n\x1b[31m[SSH Error] ${j['message']}\x1b[0m\r\n');
            } else if (j['type'] == 'exit') {
              tab.terminal.write('\r\n\x1b[33m[Exited ${j['code']}]\x1b[0m\r\n');
              if (mounted) setState(() => tab.connected = false);
            }
          } catch (_) {
            tab.terminal.write(msg);
          }
        }
      },
      onDone: () {
        if (mounted) setState(() => tab.connected = false);
      },
      onError: (_) {
        if (mounted) setState(() => tab.connected = false);
      },
    );
  }

  void _sendRawToActive(String raw) {
    final tab = _activeTab;
    if (tab == null || tab.ws == null) return;
    tab.ws!.sink.add(Uint8List.fromList(utf8.encode(raw)));
  }

  Future<void> _showConnectPicker() async {
    final app = ref.read(appProvider);
    List detached = [];
    try {
      detached = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/terminal/sessions') as List;
    } catch (_) {}
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const ListTile(title: Text('新建 SSH 终端连接', style: TextStyle(fontWeight: FontWeight.w600))),
          ...app.servers.map((s) => ListTile(
                leading: const Icon(Icons.terminal_rounded),
                title: Text(s.name),
                subtitle: Text('${s.host}:${s.port}'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openTab(s.id);
                },
              )),
          if (detached.isNotEmpty) ...[
            const Divider(),
            const ListTile(title: Text('恢复服务端驻留会话', style: TextStyle(fontWeight: FontWeight.w600))),
            ...detached.map((d) => ListTile(
                  leading: const Icon(Icons.restore_rounded),
                  title: Text(d['server_name'] as String? ?? ''),
                  subtitle: Text('Session: ${(d['session_id'] as String).substring(0, 8)}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openTab(d['server_id'] as String, resumeSessionId: d['session_id'] as String);
                  },
                )),
          ],
        ],
      ),
    );
  }

  Future<void> _showSnippets() async {
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/snippets') as List;
      final srv = ref.read(appProvider).servers.where((s) => s.id == _activeTab?.serverId).firstOrNull;
      final os = detectServerOS(srv);
      final filtered = list.where((sn) {
        final cat = (sn is Map ? sn['category'] as String? : '') ?? '';
        if (os == 'windows') return cat == 'windows';
        if (os == 'darwin') return cat == 'macos';
        return cat != 'windows' && cat != 'macos';
      }).toList();
      final items = filtered.isNotEmpty ? filtered : list;
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: items
              .map((sn) => ListTile(
                    leading: const Icon(Icons.code_rounded),
                    title: Text(sn['name'] as String? ?? ''),
                    subtitle: Text(sn['content'] as String? ?? '', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _sendRawToActive('${sn['content']}\n');
                    },
                  ))
              .toList(),
        ),
      );
    } catch (_) {}
  }

  void _openSftpSheet(String serverId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(height: MediaQuery.of(context).size.height * 0.82, child: SftpBrowserSheet(serverId: serverId)),
    );
  }

  void _openAgentSheet(_TerminalTabSession tab) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: CompanionAgentPanel(
          serverId: tab.serverId,
          terminalSessionId: tab.sessionId,
          onInsertCommand: _sendRawToActive,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tab = _activeTab;
    final c = OpsColors.of(context);
    final wide = MediaQuery.of(context).size.width >= 960;
    final servers = ref.watch(appProvider).servers;

    return Column(
      children: [
        // Top Tab Strip
        Container(
          height: 48,
          decoration: BoxDecoration(
            color: c.bgSurface,
            border: Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  children: [
                    ..._tabs.map((t) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InputChip(
                            selected: t.key == _activeKey,
                            avatar: Icon(Icons.circle, size: 9, color: t.connected ? c.ok : c.warn),
                            label: Text(t.label, style: const TextStyle(fontSize: 13)),
                            onPressed: () => setState(() => _activeKey = t.key),
                            onDeleted: () {
                              t.sub?.cancel();
                              t.utf8In?.close();
                              t.ws?.sink.close();
                              setState(() {
                                _tabs.remove(t);
                                if (_activeKey == t.key) {
                                  _activeKey = _tabs.isNotEmpty ? _tabs.last.key : '';
                                }
                              });
                            },
                          ),
                        )),
                    ActionChip(
                      avatar: Icon(Icons.add_rounded, size: 16, color: c.accent),
                      label: const Text('打开终端', style: TextStyle(fontSize: 13)),
                      onPressed: _showConnectPicker,
                    ),
                  ],
                ),
              ),
              if (tab != null) ...[
                IconButton(icon: const Icon(Icons.code_rounded, size: 20), tooltip: '快捷命令', onPressed: _showSnippets),
                IconButton(icon: const Icon(Icons.folder_open_rounded, size: 20), tooltip: 'SFTP 文件', onPressed: () => _openSftpSheet(tab.serverId)),
                IconButton(
                  icon: Icon(Icons.smart_toy_outlined, size: 20, color: _showAgentSide ? c.accent : null),
                  tooltip: 'AI 伴随助手',
                  onPressed: () {
                    if (wide) {
                      setState(() => _showAgentSide = !_showAgentSide);
                    } else {
                      _openAgentSheet(tab);
                    }
                  },
                ),
                IconButton(icon: const Icon(Icons.refresh_rounded, size: 20), tooltip: '重连', onPressed: () => _connectTab(tab)),
              ],
            ],
          ),
        ),

        // Terminal + Optional Wide Companion Agent
        Expanded(
          child: tab == null
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: OpsEmptyState(
                        icon: Icons.terminal_rounded,
                        title: '持久化 SSH 终端工作台',
                        subtitle: '选择主机即可开启交互式 SSH Shell、SFTP 文件管理与终端上下文 AI 助手。',
                        action: servers.isEmpty
                            ? null
                            : Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final s in servers.take(6))
                                    ActionChip(
                                      avatar: Icon(Icons.terminal_rounded, size: 16, color: c.accent),
                                      label: Text('${s.name} (${s.host})'),
                                      onPressed: () => _openTab(s.id),
                                    ),
                                  FilledButton.icon(
                                    onPressed: _showConnectPicker,
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('更多 / 恢复会话'),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: TerminalView(
                              tab.terminal,
                              autofocus: true,
                              backgroundOpacity: 1.0,
                            ),
                          ),
                          TerminalKeyBar(
                            ctrlActive: _ctrlActive,
                            altActive: _altActive,
                            onToggleCtrl: () => setState(() => _ctrlActive = !_ctrlActive),
                            onToggleAlt: () => setState(() => _altActive = !_altActive),
                            onSendRaw: _sendRawToActive,
                          ),
                        ],
                      ),
                    ),
                    if (wide && _showAgentSide) ...[
                      VerticalDivider(width: 1, color: c.borderSubtle),
                      SizedBox(
                        width: 380,
                        child: CompanionAgentPanel(
                          serverId: tab.serverId,
                          terminalSessionId: tab.sessionId,
                          onInsertCommand: _sendRawToActive,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
