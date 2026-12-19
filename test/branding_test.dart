import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('八种语言包使用 HentaiPark·D 品牌文案', () {
    for (final file in Directory('assets/i18n').listSync().whereType<File>()) {
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(data['HentaiPark·D 已锁定'], contains('HentaiPark·D'), reason: file.path);
      expect(data['不是 HentaiPark·D 备份文件'], contains('HentaiPark·D'), reason: file.path);
      expect(data['验证身份以解锁 HentaiPark·D'], contains('HentaiPark·D'), reason: file.path);
      expect(data['此插件需要 HentaiPark·D {version} 或更高版本'], contains('HentaiPark·D'), reason: file.path);
      for (final oldKey in const ['HentaiPark 已锁定', '不是 HentaiPark 备份文件', '验证身份以解锁 HentaiPark', '此插件需要 HentaiPark {version} 或更高版本']) {
        expect(data.containsKey(oldKey), isFalse, reason: '${file.path}: $oldKey');
      }
      final about = data['HentaiPark·D 是基于开源 Hentai-Park 的第三方增强客户端，提供分作用域站点管理、阅读体验优化与独立 Fork 更新渠道，支持多站点漫画、图集、视频、小说与游戏内容浏览。所有内容均由第三方站点提供，请确认已成年并遵守当地法律法规后使用。'];
      expect(about, isNotNull, reason: file.path);
    }
  });

  test('用户可见界面与导出名称使用 HentaiPark·D', () {
    final checks = <String, List<String>>{
      'lib/ui/updates/update_prompt.dart': ["name: 'HentaiPark·D'"],
      'lib/ui/settings/update_settings.dart': ["Text('HentaiPark·D v"],
      'lib/ui/onboarding/onboarding_page.dart': ["title: 'HentaiPark·D'"],
      'lib/ui/home/home_page.dart': ["measure('HentaiPark·D'", "Text('HentaiPark·D'"],
      'lib/ui/lock/lock_screen.dart': ["tr('HentaiPark·D 已锁定')"],
      'lib/ui/reader/reader_input.dart': ["album: 'HentaiPark·D'"],
      'lib/main.dart': ["'HentaiPark·D (AGPL-3.0-only)'", "title: 'HentaiPark·D'"],
      'lib/library/comic_pdf.dart': ["creator: 'HentaiPark·D'"],
      'lib/library/backup.dart': ["tr('不是 HentaiPark·D 备份文件')"],
      'lib/engine/source_compatibility.dart': ["'此插件需要 HentaiPark·D {version} 或更高版本'"],
      'lib/core/crash_log.dart': ["'HentaiPark·D 诊断日志'"],
      'lib/core/app_lock.dart': ["String reason = '验证身份以解锁 HentaiPark·D'"],
      'android/app/src/main/kotlin/com/hentaipark/hentai_park/VoicePlaybackService.kt': ['.setContentTitle("HentaiPark·D")', 'notificationText = "HentaiPark·D"'],
      'android/app/src/main/kotlin/com/hentaipark/hentai_park/DownloadService.kt': ['title = "HentaiPark·D"', '?: "HentaiPark·D"'],
      'assets/sources/index.json': ['"name": "HentaiPark·D 官方源"'],
    };
    checks.forEach((path, needles) {
      final text = File(path).readAsStringSync();
      for (final needle in needles) {
        expect(text.contains(needle), isTrue, reason: '$path missing $needle');
      }
    });
  });
}
