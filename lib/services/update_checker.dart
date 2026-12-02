import 'dart:convert';

import 'package:http/http.dart' as http;

/// 当前应用版本号（与 pubspec.yaml 保持一致）
const String appVersion = '1.0.0';

/// 更新检查结果类型
enum UpdateCheckResultType {
  successUpdateAvailable, // 有可用更新
  successNoUpdate, // 无可用更新
  error, // 检查出错
}

/// 更新检查结果
class UpdateCheckResult {
  final UpdateCheckResultType type;
  final UpdateInfo? updateInfo;
  final String? errorMessage;

  const UpdateCheckResult.successUpdateAvailable(this.updateInfo)
    : type = UpdateCheckResultType.successUpdateAvailable,
      errorMessage = null;

  const UpdateCheckResult.successNoUpdate()
    : type = UpdateCheckResultType.successNoUpdate,
      updateInfo = null,
      errorMessage = null;

  const UpdateCheckResult.error(this.errorMessage)
    : type = UpdateCheckResultType.error,
      updateInfo = null;
}

/// GitHub Release 更新检查器（移植自 myune_music）
class UpdateChecker {
  static const String _repoOwner = 'xiaobaimc';
  static const String _repoName = 'tag_flow';
  static const String _apiUrl =
      'https://api.github.com/repos/$_repoOwner/$_repoName/releases/latest';
  static const String _fallbackReleaseUrl =
      'https://github.com/$_repoOwner/$_repoName/releases/latest';

  /// 检查是否有新版本
  static Future<UpdateCheckResult> checkForUpdates(
    String currentVersion,
  ) async {
    try {
      final response = await http
          .get(
            Uri.parse(_apiUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': _repoName,
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        final rawTag = data['tag_name']?.toString().trim() ?? '';
        final latestVersion = _stripPrefix(rawTag);
        if (latestVersion.isEmpty) {
          return const UpdateCheckResult.error('无法解析最新版本号');
        }
        final releaseNotes = data['body'] as String? ?? '';
        final rawHtmlUrl = (data['html_url'] as String?)?.trim() ?? '';
        final htmlUrl = rawHtmlUrl.isNotEmpty
            ? rawHtmlUrl
            : _fallbackReleaseUrl;

        // 比较版本号
        if (_isVersionNewer(latestVersion, currentVersion)) {
          final updateInfo = UpdateInfo(
            latestVersion: latestVersion,
            releaseNotes: releaseNotes,
            downloadUrl: htmlUrl,
          );
          return UpdateCheckResult.successUpdateAvailable(updateInfo);
        } else {
          return const UpdateCheckResult.successNoUpdate();
        }
      }
      // 如果响应状态码不是 200，返回错误
      return UpdateCheckResult.error('服务器响应错误: ${response.statusCode}');
    } catch (e) {
      return UpdateCheckResult.error(e.toString());
    }
  }

  static String _stripPrefix(String version) {
    final trimmed = version.trim();
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      return trimmed.substring(1).trim();
    }
    return trimmed;
  }

  static String _stripPrefixAndBuild(String version) {
    final normalized = _stripPrefix(version);
    final plusIndex = normalized.indexOf('+');
    if (plusIndex != -1) {
      return normalized.substring(0, plusIndex).trim();
    }
    return normalized;
  }

  /// 比较版本号，判断是否有新版本
  static bool _isVersionNewer(String latest, String current) {
    final latestParts = _stripPrefixAndBuild(latest)
        .split('.')
        .map(int.tryParse)
        .toList();
    final currentParts = _stripPrefixAndBuild(current)
        .split('.')
        .map(int.tryParse)
        .toList();

    // 如果解析失败，则认为没有更新
    if (latestParts.isEmpty ||
        currentParts.isEmpty ||
        latestParts.any((element) => element == null) ||
        currentParts.any((element) => element == null)) {
      return false;
    }

    // 按照主版本号.次版本号.修订号的顺序比较
    for (var i = 0; i < latestParts.length && i < currentParts.length; i++) {
      final latestNum = latestParts[i]!;
      final currentNum = currentParts[i]!;

      if (latestNum > currentNum) {
        return true;
      } else if (latestNum < currentNum) {
        return false;
      }
      // 如果相等，继续比较下一个部分
    }

    // 如果所有部分都相等，或者 latest 版本号段更少，则认为没有新版本
    return latestParts.length > currentParts.length;
  }
}

/// 新版本信息模型
class UpdateInfo {
  final String latestVersion;
  final String releaseNotes;
  final String downloadUrl;

  const UpdateInfo({
    required this.latestVersion,
    required this.releaseNotes,
    required this.downloadUrl,
  });
}
