import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Lightweight zero-dependency dominant color extractor for album artwork.
/// Downsamples cover art to a tiny 24x24 RGBA buffer and computes a rich,
/// contrast-safe Spotify-style background tint (caches results by URL).
class ArtworkColorExtractor {
  ArtworkColorExtractor._();

  static const Color defaultColor = Color(0xFF0E3A63);
  static final Map<String, Color> _cache = {};

  static Color? peekCached(String? url) =>
      (url == null || url.isEmpty) ? null : _cache[url];

  static Future<Color> extract(String? url) async {
    if (url == null || url.trim().isEmpty) return defaultColor;
    final cached = _cache[url];
    if (cached != null) return cached;

    try {
      final provider = ResizeImage(
        CachedNetworkImageProvider(url),
        width: 24,
        height: 24,
      );
      final completer = Completer<ui.Image>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) {
            completer.complete(info.image);
          }
          stream.removeListener(listener);
        },
        onError: (err, _) {
          if (!completer.isCompleted) {
            completer.completeError(err);
          }
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);

      final image = await completer.future.timeout(const Duration(seconds: 4));
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return defaultColor;

      final bytes = byteData.buffer.asUint8List();
      // Weighted average favoring saturated, mid-luminance pixels (like Spotify).
      var sumR = 0.0;
      var sumG = 0.0;
      var sumB = 0.0;
      var totalWeight = 0.0;

      for (var i = 0; i + 3 < bytes.length; i += 4) {
        final r = bytes[i];
        final g = bytes[i + 1];
        final b = bytes[i + 2];
        final a = bytes[i + 3];
        if (a < 180) continue;

        final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
        // Ignore near-black and near-white background pixels unless nothing else exists.
        if (hsl.lightness < 0.08 || hsl.lightness > 0.92) continue;
        final weight = 0.25 + (hsl.saturation * 2.5);
        sumR += r * weight;
        sumG += g * weight;
        sumB += b * weight;
        totalWeight += weight;
      }

      if (totalWeight <= 0) {
        _cache[url] = defaultColor;
        return defaultColor;
      }

      final avg = Color.fromARGB(
        255,
        (sumR / totalWeight).round().clamp(0, 255),
        (sumG / totalWeight).round().clamp(0, 255),
        (sumB / totalWeight).round().clamp(0, 255),
      );

      // Normalize to rich Spotify-style luminance (0.20..0.34) so white lyrics
      // ALWAYS remain crisp and readable with high contrast.
      final hsl = HSLColor.fromColor(avg);
      final tuned = hsl
          .withSaturation(hsl.saturation.clamp(0.32, 0.72))
          .withLightness(hsl.lightness.clamp(0.20, 0.34))
          .toColor();

      if (_cache.length > 80) {
        _cache.remove(_cache.keys.first);
      }
      _cache[url] = tuned;
      return tuned;
    } catch (_) {
      return defaultColor;
    }
  }
}
