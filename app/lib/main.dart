import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/state/app_state.dart';
import 'core/state/terminal_sessions_state.dart';
import 'core/theme/app_theme.dart';
import 'ui/auth/master_password_screen.dart';
import 'ui/shell/adaptive_shell.dart';

void main() {
  runApp(const ProviderScope(child: HomeportApp()));
}

class HomeportApp extends ConsumerStatefulWidget {
  const HomeportApp({super.key});

  @override
  ConsumerState<HomeportApp> createState() => _HomeportAppState();
}

class _HomeportAppState extends ConsumerState<HomeportApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = ref.read(appProvider.notifier);
    final termCtrl = ref.read(terminalSessionsProvider.notifier);
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        ctrl.onAppPaused();
        termCtrl.onAppPaused();
        break;
      case AppLifecycleState.resumed:
        ctrl.onAppResumed();
        termCtrl.onAppResumed();
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);

    final themeMode = switch (app.config.themePreference) {
      'system' => ThemeMode.system,
      'light' => ThemeMode.light,
      _ => ThemeMode.dark,
    };

    return MaterialApp(
      title: 'Homeport',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: app.loadingConfig
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : (app.vaultLocked
              ? const MasterPasswordUnlockScreen()
              : const AdaptiveShell()),
    );
  }
}
