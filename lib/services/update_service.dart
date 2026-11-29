import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releaseNotes,
    required this.downloadUrl,
  });

  final String latestVersion;
  final String releaseNotes;
  final String downloadUrl;
}

/// Checks GitHub Releases for a newer DocScanning APK on app launch.
class UpdateService {
  static const String currentVersion = '1.1.5';
  static const String _latestReleaseApi =
      'https://api.github.com/repos/PoppyCat1665/DocScanning/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/PoppyCat1665/DocScanning/releases';

  static const MethodChannel _platformChannel =
      MethodChannel('com.cleanscan.app/updater');

  /// Returns [AppUpdateInfo] if a newer release exists on GitHub, or null if up to date / offline.
  static Future<AppUpdateInfo?> checkForUpdate() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(Uri.parse(_latestReleaseApi));
      request.headers.set('Accept', 'application/vnd.github+json');
      request.headers.set('User-Agent', 'DocScanning-App');

      final response = await request.close().timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;

      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (tag.isEmpty || !_isNewer(tag, currentVersion)) return null;

      String downloadUrl = json['html_url'] as String? ?? releasesPageUrl;
      final assets = json['assets'] as List<dynamic>? ?? [];
      for (final asset in assets) {
        final aMap = asset as Map<String, dynamic>;
        final name = aMap['name'] as String? ?? '';
        if (name.endsWith('.apk')) {
          downloadUrl = aMap['browser_download_url'] as String? ?? downloadUrl;
          break;
        }
      }

      return AppUpdateInfo(
        latestVersion: tag,
        releaseNotes: (json['body'] as String? ?? '').trim(),
        downloadUrl: downloadUrl,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> openDownloadUrl(String url) async {
    try {
      await _platformChannel.invokeMethod('openUrl', {'url': url});
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _isNewer(String candidate, String current) {
    final a = candidate.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final b = current.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av > bv) return true;
      if (av < bv) return false;
    }
    return false;
  }
}
