import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/core/l10n/app_strings.dart';
import 'package:musify/core/theme/app_theme.dart';
import 'package:musify/core/utils/string_normalizer.dart';

void main() {
  group('Persian localization & typography', () {
    test('AppStrings switches between English and Spotify Persian terms', () {
      const en = AppStrings(false);
      const fa = AppStrings(true);

      expect(en.navSettings, 'Settings');
      expect(fa.navSettings, 'تنظیمات');
      expect(fa.yourLibrary, 'کتابخانه شما');
      expect(fa.filterLiked, 'آهنگ‌هایی که پسندیده‌اید');
      expect(fa.filterArtists, 'هنرمندان');
      expect(fa.language, 'زبان');
      expect(fa.localizeHomeTitle('Jump back in'), 'ادامه گوش دادن');
      expect(fa.localizeHomeTitle('Made for Ali'), 'ساخته‌شده برای Ali');
    });

    test('AppTheme applies Estedad and zero negative tracking in Persian', () {
      final enTheme = AppTheme.dark(isPersian: false);
      final faTheme = AppTheme.dark(isPersian: true);

      expect(enTheme.textTheme.titleLarge?.letterSpacing, lessThan(0));
      expect(faTheme.textTheme.titleLarge?.fontFamily, 'Estedad');
      expect(faTheme.textTheme.titleLarge?.letterSpacing, 0);
      expect(
        enTheme.textTheme.bodyMedium?.fontFamilyFallback,
        contains('Estedad'),
      );
    });

    test('Per-line lyrics direction detects Persian RTL vs English LTR', () {
      expect(StringNormalizer.containsPersian('تو شبای تهرون قدم می‌زنم'), isTrue);
      expect(StringNormalizer.containsPersian('Walking through the night'), isFalse);
      expect(StringNormalizer.containsPersian('Baby بگو کجایی'), isTrue);
    });

    testWidgets('MaterialApp with fa locale sets RTL Directionality and Persian l10n',
        (tester) async {
      late TextDirection resolvedDirection;
      late String settingsLabel;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          supportedLocales: const [Locale('en'), Locale('fa')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.dark(isPersian: true),
          home: Builder(
            builder: (context) {
              resolvedDirection = Directionality.of(context);
              settingsLabel = context.l10n.navSettings;
              return Scaffold(body: Text(settingsLabel));
            },
          ),
        ),
      );

      expect(resolvedDirection, TextDirection.rtl);
      expect(settingsLabel, 'تنظیمات');
      expect(find.text('تنظیمات'), findsOneWidget);
    });

    testWidgets('Switching from Settings back to Home fades Settings out cleanly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: _TabFadeHarness(),
        ),
      );

      // Go to Settings (index 3)
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      // Switch back to Home (index 0) — Settings must animate to opacity 0.0
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();

      final opacities = tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .toList();
      expect(opacities[0].opacity, 1.0);
      expect(opacities[3].opacity, 0.0);

      // Verify Home button is actually hittable (not covered or stuck)
      await tester.tap(find.text('Home Action'));
      await tester.pump();
      expect(find.text('Tapped Home'), findsOneWidget);
    });

    testWidgets('Closing a StatefulWidget dialog with autofocus TextField throws no assertion',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<String>(
                  context: context,
                  builder: (_) => const _DialogCloseHarness(),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Night Mix');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}

class _DialogCloseHarness extends StatefulWidget {
  const _DialogCloseHarness();

  @override
  State<_DialogCloseHarness> createState() => _DialogCloseHarnessState();
}

class _DialogCloseHarnessState extends State<_DialogCloseHarness> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: TextField(controller: _ctrl, autofocus: true),
      actions: [
        TextButton(
          onPressed: () {
            FocusScope.of(context).unfocus();
            Navigator.of(context).pop();
          },
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _TabFadeHarness extends StatefulWidget {
  @override
  State<_TabFadeHarness> createState() => _TabFadeHarnessState();
}

class _TabFadeHarnessState extends State<_TabFadeHarness> {
  int _selected = 0;
  bool _tappedHome = false;

  @override
  Widget build(BuildContext context) {
    final labels = ['Home', 'Search', 'Library', 'Settings'];
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: List.generate(4, (i) {
          final isSelected = i == _selected;
          return IgnorePointer(
            ignoring: !isSelected,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: isSelected ? 1.0 : 0.0,
              child: TickerMode(
                enabled: isSelected,
                child: i == 0
                    ? Center(
                        child: ElevatedButton(
                          onPressed: () => setState(() => _tappedHome = true),
                          child: Text(_tappedHome ? 'Tapped Home' : 'Home Action'),
                        ),
                      )
                    : Center(child: Text('Tab $i')),
              ),
            ),
          );
        }),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (i) => setState(() => _selected = i),
        destinations: labels
            .map((l) => NavigationDestination(icon: const Icon(Icons.circle), label: l))
            .toList(),
      ),
    );
  }
}
