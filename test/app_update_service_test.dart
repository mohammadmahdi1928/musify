import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/services/update/app_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('AppUpdateService.compareVersions handles semver properly', () {
    expect(AppUpdateService.compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
    expect(AppUpdateService.compareVersions('1.0.10', '1.0.2'), greaterThan(0));
    expect(AppUpdateService.compareVersions('2.0.0', '1.9.9'), greaterThan(0));
    expect(AppUpdateService.compareVersions('v1.0.0', '1.0.0+1'), 0);
    expect(AppUpdateService.compareVersions('1.0.0', '1.0.1'), lessThan(0));
  });

  test('AppUpdateService detects newer GitHub release, picks APK asset, and honors snooze unless forced', () async {
    SharedPreferences.setMockInitialValues({});
    var forced = false;

    final service = AppUpdateService(
      currentVersion: '1.0.0',
      httpClient: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.1.0',
            'html_url': 'https://github.com/mohammadmahdi1928/musify/releases/tag/v1.1.0',
            'body': forced
                ? '[force]\nCritical security & playback fix'
                : 'Added offline downloads and cache manager!',
            'assets': [
              {
                'name': 'Musify-v1.1.0.apk',
                'browser_download_url':
                    'https://github.com/mohammadmahdi1928/musify/releases/download/v1.1.0/Musify-v1.1.0.apk',
              },
            ],
          }),
          200,
        );
      }),
    );

    final info = await service.checkForUpdate(forceCheck: true);
    expect(info, isNotNull);
    expect(info!.latestVersion, '1.1.0');
    expect(info.isForced, isFalse);
    expect(info.downloadUrl, endsWith('Musify-v1.1.0.apk'));

    // Dismissing optional update snoozes background checks for 24h.
    await service.dismissForNow(info.tagName);
    SharedPreferences.setMockInitialValues({
      'update_dismissed_tag': info.tagName,
      'update_dismissed_at_ms': DateTime.now().millisecondsSinceEpoch,
    });
    expect(await service.checkForUpdate(forceCheck: false), isNull);

    // Forced release bypasses dismiss snooze cleanly (after throttle window).
    forced = true;
    SharedPreferences.setMockInitialValues({
      'update_dismissed_tag': info.tagName,
      'update_dismissed_at_ms': DateTime.now().millisecondsSinceEpoch,
      'update_last_checked_ms': 0,
    });
    final forcedInfo = await service.checkForUpdate(forceCheck: false);
    expect(forcedInfo, isNotNull);
    expect(forcedInfo!.isForced, isTrue);
    expect(forcedInfo.releaseNotes, 'Critical security & playback fix');
  });
}
