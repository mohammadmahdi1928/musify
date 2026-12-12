import 'package:flutter_test/flutter_test.dart';
import 'package:musify/services/stream/youtube_desktop_auth_service.dart';

void main() {
  test('normalizeManualCookieInput validates SAPISID / __Secure-3PAPISID and strips Cookie: prefix', () {
    expect(
      YouTubeDesktopAuthService.normalizeManualCookieInput(''),
      isNull,
    );
    expect(
      YouTubeDesktopAuthService.normalizeManualCookieInput('VISITOR_INFO1_LIVE=abc; PREF=tz=UTC'),
      isNull,
    );
    expect(
      YouTubeDesktopAuthService.normalizeManualCookieInput(
        'Cookie: SID=123; SAPISID=abc_456/def; PREF=f1=50000000',
      ),
      'SID=123; SAPISID=abc_456/def; PREF=f1=50000000',
    );
    expect(
      YouTubeDesktopAuthService.normalizeManualCookieInput(
        '__Secure-3PAPISID=xyz_999/000; LOGIN_INFO=ok',
      ),
      '__Secure-3PAPISID=xyz_999/000; LOGIN_INFO=ok',
    );
  });
}
