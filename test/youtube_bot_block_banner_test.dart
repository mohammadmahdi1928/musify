import 'package:flutter_test/flutter_test.dart';
import 'package:musify/core/l10n/app_strings.dart';
import 'package:musify/services/stream/youtube_music_provider.dart';

void main() {
  setUp(() {
    YouTubeMusicProvider.resetBotCheckState();
  });

  tearDown(() {
    YouTubeMusicProvider.resetBotCheckState();
  });

  group('YouTube VPN/bot-check banner detection', () {
    test('detects YouTube bot-check playability reasons accurately', () {
      expect(
        YouTubeMusicProvider.isBotCheckReason(
          'LOGIN_REQUIRED',
          "Sign in to confirm you're not a bot",
        ),
        isTrue,
      );
      expect(
        YouTubeMusicProvider.isBotCheckReason(
          'LOGIN_REQUIRED',
          'Sign in to confirm you’re not a bot',
        ),
        isTrue,
      );
      expect(
        YouTubeMusicProvider.isBotCheckReason('UNPLAYABLE', 'Video unavailable'),
        isFalse,
      );
    });

    test('triggers immediately when a video fails with bot-check + HTTP 403', () {
      expect(YouTubeMusicProvider.botCheckBlocked.value, isFalse);

      YouTubeMusicProvider.recordExtractionOutcome(
        succeeded: false,
        sawBotCheck: true,
        sawForbidden: true,
      );
      expect(YouTubeMusicProvider.botCheckBlocked.value, isTrue);

      // Recovers cleanly as soon as any YouTube extraction succeeds.
      YouTubeMusicProvider.recordExtractionOutcome(
        succeeded: true,
        sawBotCheck: true,
        sawForbidden: false,
      );
      expect(YouTubeMusicProvider.botCheckBlocked.value, isFalse);
    });

    test('triggers after 2 consecutive forbidden-only failures and avoids 1-off false positives', () {
      YouTubeMusicProvider.recordExtractionOutcome(
        succeeded: false,
        sawBotCheck: false,
        sawForbidden: true,
      );
      expect(YouTubeMusicProvider.botCheckBlocked.value, isFalse);

      YouTubeMusicProvider.recordExtractionOutcome(
        succeeded: false,
        sawBotCheck: false,
        sawForbidden: true,
      );
      expect(YouTubeMusicProvider.botCheckBlocked.value, isTrue);
    });

    test('provides both English and Persian localized banner strings', () {
      const en = AppStrings(false);
      const fa = AppStrings(true);

      expect(en.youtubeBotBlockedBanner, contains('VPN'));
      expect(en.youtubeBotBlockedBanner, contains('YouTube'));
      expect(fa.youtubeBotBlockedBanner, contains('VPN'));
      expect(fa.youtubeBotBlockedBanner, contains('یوتیوب'));
      expect(en.dismiss, 'Dismiss');
      expect(fa.dismiss, 'بستن');
    });
  });
}
