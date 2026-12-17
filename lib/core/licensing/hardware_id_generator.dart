// توليد معرف فريد وثابت للجهاز (Hardware Fingerprint) - Windows فقط
//
// الطريقة: يحاول عدة مصادر بالترتيب (لأن wmic أصبح مهجورًا في إصدارات ويندوز
// الحديثة لصالح PowerShell، لكنه لا يزال متوفرًا في أغلب الأجهزة الحالية):
// 1) wmic csproduct get uuid (الأكثر شيوعًا وثباتًا عبر إعادة التشغيل)
// 2) PowerShell: Get-CimInstance Win32_ComputerSystemProduct (بديل حديث)
// 3) قراءة MachineGuid من سجل النظام (احتياطي أخير)
//
// ⚠️ ملاحظة صادقة مهمة: لم أتمكن من اختبار هذا الملف على جهاز Windows فعلي
// من هذه المحادثة (لا تتوفر بيئة Windows هنا). إذا فشلت كل الطرق الثلاث على
// جهازك، أخبرني بالضبط بأي خطأ ظهر وسأعدّل الأسلوب بدقة.

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HardwareIdGenerator {
  HardwareIdGenerator._();

  static const String _prefHwIdKey = 'pharmaos_stable_hw_id_v1';
  static String? _cachedId;

  static bool _isValidHardwareUuid(String val) {
    final clean = val.trim().toUpperCase();
    if (clean.length < 6) return false;
    if (clean == 'UUID' ||
        clean == 'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF' ||
        clean == '00000000-0000-0000-0000-000000000000' ||
        clean == '03000200-0400-0500-0006-000700080009') {
      return false;
    }
    return true;
  }

  /// يُرجع معرف الجهاز الثابت بسرعة فائقة مع حفظه دائماً في الملف المحلي وSharedPreferences
  /// لمنع بطء أو تعليق الأجهزة القديمة (رام 2 جيجا) ولمنع تغير البصمة بين مرات التشغيل.
  static Future<String> getHardwareId() async {
    if (_cachedId != null && _cachedId!.isNotEmpty) return _cachedId!;

    // 1. محاولة القراءة الفورية من الملف الدائم بجانب قاعدة البيانات (أسرع وأضمن على الأجهزة القديمة)
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(p.join(dir.path, 'pharmaos_device_id.txt'));
      if (await f.exists()) {
        final saved = (await f.readAsString()).trim();
        if (saved.isNotEmpty) {
          _cachedId = saved;
          return saved;
        }
      }
    } catch (_) {}

    // 2. محاولة القراءة من SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefHwIdKey)?.trim();
      if (saved != null && saved.isNotEmpty) {
        _cachedId = saved;
        await _persistHardwareId(saved);
        return saved;
      }
    } catch (_) {}

    // 3. استخراج البصمة مع مهلة زمنية صارمة لمنع أي تعليق على الأجهزة القديمة
    final id = await _tryWmic() ?? await _tryRegistry() ?? await _tryPowerShell() ?? _fallbackId();

    _cachedId = id;
    await _persistHardwareId(id);
    return id;
  }

  static Future<void> _persistHardwareId(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefHwIdKey, id);
    } catch (_) {}
    try {
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) await dir.create(recursive: true);
      final f = File(p.join(dir.path, 'pharmaos_device_id.txt'));
      await f.writeAsString(id, flush: true);
    } catch (_) {}
  }

  static Future<String?> _tryWmic() async {
    try {
      final result = await Process.run('wmic', ['csproduct', 'get', 'uuid'])
          .timeout(const Duration(seconds: 3));
      if (result.exitCode != 0) return null;
      final lines = (result.stdout as String)
          .split('\n')
          .map((l) => l.trim())
          .where(_isValidHardwareUuid)
          .toList();
      if (lines.isEmpty) return null;
      return 'WMIC-${lines.first}';
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _tryPowerShell() async {
    try {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        '(Get-CimInstance Win32_ComputerSystemProduct).UUID',
      ]).timeout(const Duration(seconds: 4));
      if (result.exitCode != 0) return null;
      final value = (result.stdout as String).trim();
      if (!_isValidHardwareUuid(value)) return null;
      return 'PS-$value';
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _tryRegistry() async {
    try {
      final result = await Process.run('reg', [
        'query',
        r'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Cryptography',
        '/v',
        'MachineGuid',
      ]).timeout(const Duration(seconds: 2));
      if (result.exitCode != 0) return null;
      final output = result.stdout as String;
      final match = RegExp(r'MachineGuid\s+REG_SZ\s+(\S+)').firstMatch(output);
      if (match == null || !_isValidHardwareUuid(match.group(1)!)) return null;
      return 'REG-${match.group(1)}';
    } catch (_) {
      return null;
    }
  }

  /// احتياطي أخير إذا فشلت كل الطرق أعلاه (نادر جدًا) - يعتمد على اسم الجهاز
  /// فقط، وهو أقل دقة (يمكن أن يتشابه بين جهازين بنفس الاسم)، لذا يُستخدم
  /// فقط كملاذ أخير حتى لا يتوقف التطبيق عن العمل نهائيًا.
  static String _fallbackId() {
    final hostname = Platform.localHostname;
    return 'HOST-$hostname';
  }
}
