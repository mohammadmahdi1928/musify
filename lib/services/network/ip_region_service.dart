import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Lightweight, 100% serverless IP country detector used to warn users on
/// Iranian IPs to enable their VPN for Spotify & international streams.
class IpRegionService {
  IpRegionService({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  static final IpRegionService instance = IpRegionService();

  final http.Client _http;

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
    // 1. Cloudflare trace — fast (~200 bytes), global Anycast, reachable in Iran.
    try {
      final resp = await _http
          .get(Uri.https('www.cloudflare.com', '/cdn-cgi/trace'))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final code = parseCloudflareTraceCountry(resp.body);
        if (code != null) return code;
      }
    } catch (_) {}

    // 2. Fallback: api.country.is
    try {
      final resp = await _http
          .get(Uri.https('api.country.is', '/'))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map) {
          final code = data['country']?.toString().trim().toUpperCase();
          if (code != null && code.length == 2) return code;
        }
      }
    } catch (_) {}

    // 3. Fallback: ipwho.is
    try {
      final resp = await _http
          .get(Uri.https('ipwho.is', '/'))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map) {
          final code = data['country_code']?.toString().trim().toUpperCase();
          if (code != null && code.length == 2) return code;
        }
      }
    } catch (_) {}

    return null;
  }

  Future<bool> isIranIp() async {
    try {
      final code = await detectCountryCode();
      debugPrint('[MusifyRegion] Detected IP country: ${code ?? "unknown"}');
      return code == 'IR';
    } catch (_) {
      return false;
    }
  }
}
