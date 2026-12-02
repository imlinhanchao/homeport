import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/state/app_state.dart';
import 'core/theme/app_theme.dart';
import 'ui/auth/master_password_screen.dart';
import 'ui/shell/adaptive_shell.dart';

void main() {
  runApp(const ProviderScope(child: ServerMasterApp()));
}

class ServerMasterApp extends ConsumerWidget {
  const ServerMasterApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
