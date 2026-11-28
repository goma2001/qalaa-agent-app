import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// In-app update (v1.1.4): the app checks a small JSON file on the Qalaa
/// server (`/static/agent-app-version.json`), and if the server's build
/// number is newer it downloads the signed APK from the server and opens
/// the system installer — no APK-in-chat needed any more.
///
/// The server file is updated by the maintainer on every release:
/// `{ "version": "1.1.4", "build": 6,
///   "apkUrl": "https://qalaa.ap-vpn.com/static/agent-app.apk", "notes": "..." }`
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.notes,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    return UpdateInfo(
      version: (json['version'] ?? '').toString(),
      build: int.tryParse((json['build'] ?? 0).toString()) ?? 0,
      apkUrl: (json['apkUrl'] ?? '').toString(),
      notes: (json['notes'] ?? '').toString(),
    );
  }

  final String version;
  final int build;
  final String apkUrl;
  final String notes;

  bool get valid => version.isNotEmpty && build > 0 && apkUrl.isNotEmpty;

  bool isNewerThan(int localBuild) => build > localBuild;
}

class UpdateService {
  UpdateService(this.baseUrl);

  final String baseUrl;

  static const _versionPath = '/static/agent-app-version.json';

  Future<int> localBuild() async {
    final pkg = await PackageInfo.fromPlatform();
    return int.tryParse(pkg.buildNumber) ?? 0;
  }

  Future<String> localVersionLabel() async {
    final pkg = await PackageInfo.fromPlatform();
    return '${pkg.version} (${pkg.buildNumber})';
  }

  /// Returns the server's [UpdateInfo] if it is newer than the installed
  /// build, null when up to date. Throws on network / server errors so the
  /// UI can tell "couldn't check" apart from "up to date".
  Future<UpdateInfo?> checkForUpdate() async {
    final res = await http
        .get(Uri.parse('$baseUrl$_versionPath'))
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('تعذّر التحقق من التحديث (${res.statusCode})');
    }
    final info =
        UpdateInfo.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    if (!info.valid) return null;
    final local = await localBuild();
    return info.isNewerThan(local) ? info : null;
  }

  /// Downloads the APK to a temp file and opens the system installer.
  /// [onProgress] receives 0.0–1.0 while downloading.
  Future<void> downloadAndInstall(
    UpdateInfo info,
    void Function(double) onProgress,
  ) async {
    final client = http.Client();
    try {
      // v1.2.1: the server's version.json once carried a RELATIVE apkUrl
      // ("/static/agent-app.apk") — Uri.parse has no host, so the
      // download failed instantly and the button looked dead. Resolve
      // against the base URL so a relative URL works too.
      final uri = Uri.parse(info.apkUrl);
      final resolved =
          uri.hasScheme ? uri : Uri.parse(baseUrl).resolveUri(uri);
      final req = http.Request('GET', resolved);
      final streamed = await client.send(req).timeout(
        const Duration(seconds: 20),
      );
      if (streamed.statusCode != 200) {
        throw Exception('فشل تحميل التحديث (${streamed.statusCode})');
      }
      final total = streamed.contentLength ?? 0;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/qalaa-agent-update.apk');
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in streamed.stream) {
          received += chunk.length;
          sink.add(chunk);
          if (total > 0) onProgress(received / total);
        }
      } finally {
        await sink.close();
      }
      onProgress(1);
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) {
        throw Exception('تعذّر فتح ملف التحديث للتثبيت');
      }
    } finally {
      client.close();
    }
  }
}
