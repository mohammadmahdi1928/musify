import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releasePageUrl,
    required this.isForced,
  });

  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseNotes;
  final String downloadUrl;
  final String releasePageUrl;
  final bool isForced;
}

/// 100% serverless update checker powered directly by GitHub Releases.
class AppUpdateService {
  AppUpdateService({
    http.Client? httpClient,
    this.currentVersion = currentAppVersion,
  }) : _http = httpClient ?? http.Client();

  static final AppUpdateService instance = AppUpdateService();

  /// Keep in sync with `version:` in `pubspec.yaml` before building a Release.
  static const String currentAppVersion = '1.0.0';
  static const String _repoOwner = 'mohammadmahdi1928';
  static const String _repoName = 'musify';

  static const _kLastCheckedMs = 'update_last_checked_ms';
  static const _kDismissedTag = 'update_dismissed_tag';
  static const _kDismissedAtMs = 'update_dismissed_at_ms';

  final http.Client _http;
  final String currentVersion;

  /// Compares two semantic version strings (e.g. `v1.0.10` vs `1.0.2`).
  /// Returns `> 0` if [a] is newer than [b], `0` if equal, `< 0` if older.
  static int compareVersions(String a, String b) {
    List<int> parse(String raw) {
      var clean = raw.trim();
      if (clean.startsWith('v') || clean.startsWith('V')) {
        clean = clean.substring(1);
      }
      final plusIdx = clean.indexOf('+');
      if (plusIdx != -1) clean = clean.substring(0, plusIdx);
      final dashIdx = clean.indexOf('-');
      if (dashIdx != -1) clean = clean.substring(0, dashIdx);
      return clean
          .split('.')
          .map((part) => int.tryParse(part.trim()) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  Future<AppUpdateInfo?> checkForUpdate({bool forceCheck = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      if (!forceCheck) {
        final lastChecked = prefs.getInt(_kLastCheckedMs) ?? 0;
        if (nowMs - lastChecked < const Duration(hours: 6).inMilliseconds) {
          return null;
        }
      }

      final uri = Uri.https(
        'api.github.com',
        '/repos/$_repoOwner/$_repoName/releases/latest',
      );
      final resp = await _http.get(
        uri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Musify-App/$currentAppVersion',
        },
      ).timeout(const Duration(seconds: 6));

      if (resp.statusCode != 200) return null;
      await prefs.setInt(_kLastCheckedMs, nowMs);

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return null;

      final tagName = (decoded['tag_name'] ?? '').toString().trim();
      if (tagName.isEmpty) return null;
      final latestVersion =
          tagName.startsWith('v') || tagName.startsWith('V')
              ? tagName.substring(1)
              : tagName;

      if (compareVersions(latestVersion, currentVersion) <= 0) {
        return null;
      }

      final rawBody = (decoded['body'] ?? '').toString();
      final isForced = rawBody.toLowerCase().contains('[force]');
      final cleanNotes = rawBody
          .replaceAll(RegExp(r'\[force\]', caseSensitive: false), '')
          .trim();

      if (!forceCheck && !isForced) {
        final dismissedTag = prefs.getString(_kDismissedTag);
        final dismissedAt = prefs.getInt(_kDismissedAtMs) ?? 0;
        if (dismissedTag == tagName &&
            nowMs - dismissedAt < const Duration(hours: 24).inMilliseconds) {
          return null;
        }
      }

      final releasePageUrl = (decoded['html_url'] ??
              'https://github.com/$_repoOwner/$_repoName/releases/latest')
          .toString();
      var downloadUrl = releasePageUrl;
      final assets = decoded['assets'];
      if (assets is List) {
        for (final item in assets) {
          if (item is Map) {
            final name = (item['name'] ?? '').toString().toLowerCase();
            final url = (item['browser_download_url'] ?? '').toString();
            if (name.endsWith('.apk') && url.isNotEmpty) {
              downloadUrl = url;
              break;
            }
          }
        }
      }

      debugPrint(
        '[MusifyUpdate] Update available: $currentVersion -> $latestVersion (forced=$isForced)',
      );
      return AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        tagName: tagName,
        releaseNotes: cleanNotes,
        downloadUrl: downloadUrl,
        releasePageUrl: releasePageUrl,
        isForced: isForced,
      );
    } catch (e) {
      debugPrint('[MusifyUpdate] Update check skipped: $e');
      return null;
    }
  }

  Future<void> dismissForNow(String tagName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDismissedTag, tagName);
      await prefs.setInt(
        _kDismissedAtMs,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }
}
