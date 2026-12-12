import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musify/services/network/ip_region_service.dart';

void main() {
  test('IpRegionService detects Iran IP from Cloudflare trace', () async {
    final service = IpRegionService(
      httpClient: MockClient((req) async {
        if (req.url.host == 'www.cloudflare.com') {
          return http.Response(
            'fl=123f45\nh=www.cloudflare.com\nip=5.120.1.2\nloc=IR\n',
            200,
          );
        }
        return http.Response('', 404);
      }),
    );

    expect(await service.detectCountryCode(), 'IR');
    expect(await service.isIranIp(), isTrue);
  });

  test('IpRegionService returns false for non-Iran VPN IP', () async {
    final service = IpRegionService(
      httpClient: MockClient((req) async {
        return http.Response('ip=185.1.2.3\nloc=DE\n', 200);
      }),
    );

    expect(await service.detectCountryCode(), 'DE');
    expect(await service.isIranIp(), isFalse);
  });

  test('IpRegionService falls back to api.country.is when Cloudflare fails', () async {
    final service = IpRegionService(
      httpClient: MockClient((req) async {
        if (req.url.host == 'www.cloudflare.com') {
          return http.Response('blocked', 503);
        }
        if (req.url.host == 'api.country.is') {
          return http.Response('{"ip":"5.1.2.3","country":"IR"}', 200);
        }
        return http.Response('', 500);
      }),
    );

    expect(await service.isIranIp(), isTrue);
  });

  test('IpRegionService reports offline when all probes fail with network errors', () async {
    final service = IpRegionService(
      enableDnsFallback: false,
      httpClient: MockClient((req) async {
        throw Exception('SocketException: Failed host lookup');
      }),
    );

    final status = await service.checkStatus();
    expect(status, NetworkRegionStatus.offline);
    expect(service.isOffline, isTrue);
  });
}
