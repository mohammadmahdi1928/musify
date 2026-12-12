import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import 'core/theme/app_theme.dart';
import 'providers/app_providers.dart';
import 'services/audio/musify_audio_handler.dart';
import 'ui/screens/app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    JustAudioMediaKit.title = 'Musify';
    JustAudioMediaKit.ensureInitialized();
  }
  await MusifyAudioHandler.ensureInitialized();
  runApp(const ProviderScope(child: MusifyApp()));
}

class MusifyApp extends ConsumerWidget {
  const MusifyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(appLocaleProvider);
    final isPersian = locale.languageCode == 'fa';
    return MaterialApp(
      title: 'Musify',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: const [
        Locale('en'),
        Locale('fa'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(isPersian: isPersian),
      darkTheme: AppTheme.dark(isPersian: isPersian),
      themeMode: themeMode,
      home: const AppShell(),
    );
  }
}
