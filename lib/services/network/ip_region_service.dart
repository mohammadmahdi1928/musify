import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum NetworkRegionStatus {
  onlineForeign,
  onlineIran,
  offline,
}

/// Lightweight, 100% serverless network & IP country detector used to:
/// 1. Detect when the device is completely offline (`You are offline`).
/// 2. Detect Iranian IPs (`IR`) to remind users to turn on their VPN.
class IpRegionService {
  IpRegionService({
    http.Client? httpClient,
    this.enableDnsFallback = true,
  }) : _http = httpClient ?? http.Client();

  static final IpRegionService instance = IpRegionService();

  final http.Client _http;
  final bool enableDnsFallback;

  /// Live network/region state observable by AppShell, Library, and Search.
  final ValueNotifier<NetworkRegionStatus> status =
      ValueNotifier<NetworkRegionStatus>(NetworkRegionStatus.onlineForeign);

  bool get isOffline => status.value == NetworkRegionStatus.offline;

  /// Parses `loc=IR` from Cloudflare's `/cdn-cgi/trace` plain-text response.
  static String? parseCloudflareTraceCountry(String body) {
    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('loc=')) {
        final code = trimmed.substring(4).trim().toUpperCase();
        if (code.length == 2) return code;
      }
    }
    return null;
  }

  /// Returns a 2-letter ISO country code (e.g. `IR`, `DE`, `US`) or `null`
  /// if offline / unreachable.
  Future<String?> detectCountryCode() async {
    final result = await _probeCountry();
    return result.countryCode;
  }

  Future<({String? countryCode, bool sawHttpResponse, bool sawNetworkError})>
      _probeCountry() async {
    var sawHttp = false;
    var sawNetErr = false;

    // 1. Cloudflare trace — fast (~200 bytes), global Anycast, reachable in Iran.
    try {
      final resp = await _http
          .get(Uri.https('www.cloudflare.com', '/cdn-cgi/trace'))
          .timeout(const Duration(seconds: 4));
      sawHttp = true;
      if (resp.statusCode == 200) {
        final code = parseCloudflareTraceCountry(resp.body);
        if (code != null) {
          return (
            countryCode: code,
            sawHttpResponse: true,
            sawNetworkError: false,
          );
        }
      }
    } catch (_) {
      sawNetErr = true;
    }

    // 2. Fallback: api.country.is
    try {
      final resp = await _http
          .get(Uri.https('api.country.is', '/'))
          .timeout(const Duration(seconds: 4));
      sawHttp = true;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map) {
          final code = data['country']?.toString().trim().toUpperCase();
          if (code != null && code.length == 2) {
            return (
              countryCode: code,
              sawHttpResponse: true,
              sawNetworkError: false,
            );
          }
        }
      }
    } catch (_) {
      sawNetErr = true;
    }

    // 3. Fallback: ipwho.is
    try {
      final resp = await _http
          .get(Uri.https('ipwho.is', '/'))
          .timeout(const Duration(seconds: 4));
      sawHttp = true;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map) {
          final code = data['country_code']?.toString().trim().toUpperCase();
          if (code != null && code.length == 2) {
            return (
              countryCode: code,
              sawHttpResponse: true,
              sawNetworkError: false,
            );
          }
        }
      }
    } catch (_) {
      sawNetErr = true;
    }

    return (
      countryCode: null,
      sawHttpResponse: sawHttp,
      sawNetworkError: sawNetErr,
    );
  }

  Future<bool> _hasAnyDnsConnectivity() async {
    if (kIsWeb || !enableDnsFallback) return false;
    for (final host in const ['cloudflare.com', 'google.com']) {
      try {
        final res = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 2));
        if (res.isNotEmpty && res.first.rawAddress.isNotEmpty) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  /// Checks whether the device is offline, on an Iranian IP, or online outside Iran.
  Future<NetworkRegionStatus> checkStatus() async {
    try {
      final probe = await _probeCountry();
      if (probe.countryCode == 'IR') {
        status.value = NetworkRegionStatus.onlineIran;
        debugPrint('[MusifyRegion] Status: onlineIran (IR)');
        return NetworkRegionStatus.onlineIran;
      }
      if (probe.countryCode != null) {
        status.value = NetworkRegionStatus.onlineForeign;
        debugPrint('[MusifyRegion] Status: onlineForeign (${probe.countryCode})');
        return NetworkRegionStatus.onlineForeign;
      }
      // If all HTTP probes threw network/socket/timeout errors (zero HTTP replies)
      // and DNS lookup also fails, the device is genuinely offline.
      if (!probe.sawHttpResponse && probe.sawNetworkError) {
        final hasDns = await _hasAnyDnsConnectivity();
        if (!hasDns) {
          status.value = NetworkRegionStatus.offline;
          debugPrint('[MusifyRegion] Status: offline');
          return NetworkRegionStatus.offline;
        }
      }
      status.value = NetworkRegionStatus.onlineForeign;
      return NetworkRegionStatus.onlineForeign;
    } catch (_) {
      status.value = NetworkRegionStatus.offline;
      return NetworkRegionStatus.offline;
    }
  }

  Future<bool> isIranIp() async {
    final s = await checkStatus();
    return s == NetworkRegionStatus.onlineIran;
  }
}
