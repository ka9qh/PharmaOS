// خزينة الأرشيف المخفية المضغوطة الدائمة للنسخ الاحتياطية - PharmaOS Hidden Archive Vault
// - تحفظ نسخة دائمة ومضغوطة من كل نسخة احتياطية داخل المسار المخفي:
//     C:\Users\<user>\AppData\Roaming\com.example\pharmaos\backups\vault_YYYY_MM.zip
// - ميزة مزدوجة:
//   1. مجلد Desktop\PharmaOS_Backups يبقى ظاهراً للعميل بآخر 14 نسخة فقط (يحذف الأقدم).
//   2. الخزينة المخفية تحفظ جميع النسخ التاريخية للأبد داخل ملف مضغوط مخفي (+h)
//      مع منع التكرار ببصمة MD5 وضغط أقصى (Deflate-9)، بحيث حتى 1,000 نسخة لا تأخذ مساحة كبيرة
//      وتبقى قابلة للاستعادة الفورية حتى لو حذفها العميل من سطح المكتب!

import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'app_storage_paths.dart';

class HiddenVaultEntryInfo {
  final String vaultZipPath;
  final String entryName;
  final int compressedBytes;
  final int uncompressedBytes;
  final DateTime modifiedAt;

  const HiddenVaultEntryInfo({
    required this.vaultZipPath,
    required this.entryName,
    required this.compressedBytes,
    required this.uncompressedBytes,
    required this.modifiedAt,
  });

  /// معرّف افتراضي موحّد يمكن تمريره مباشرة للاستعادة التلقائية
  String get virtualPath => '${HiddenBackupVaultService.vaultScheme}$vaultZipPath::$entryName';
}

class HiddenBackupVaultService {
  HiddenBackupVaultService._();

  static const String vaultScheme = 'vault://';
  static const String _hashIndexEntryName = '_vault_hashes.json';

  static bool isVaultVirtualPath(String path) => path.startsWith(vaultScheme);

  static ({String zipPath, String entryName})? parseVaultVirtualPath(String virtualPath) {
    if (!isVaultVirtualPath(virtualPath)) return null;
    final body = virtualPath.substring(vaultScheme.length);
    final sep = body.lastIndexOf('::');
    if (sep <= 0 || sep + 2 >= body.length) return null;
    return (
      zipPath: body.substring(0, sep),
      entryName: body.substring(sep + 2),
    );
  }

  static Future<void> _markHiddenOnWindows(String path) async {
    if (!Platform.isWindows) return;
    try {
      await Process.run('attrib', ['+h', path], runInShell: false);
    } catch (_) {}
  }

  /// حفظ نسخة احتياطية داخل ملف الأرشيف المخفي الشهري (vault_YYYY_MM.zip) بضغط أقصى ومنع تكرار MD5
  /// لا يحذف أي نسخة تاريخية سابقة أبداً (يستوعب 1,000+ نسخة بحجم مضغوط فائق الصغر وخفيف لرام 2GB).
  static Future<File?> archiveBackupToHiddenVault(
    File backupFile, {
    Directory? baseDirOverride,
  }) async {
    if (!await backupFile.exists()) return null;
    try {
      final hiddenDir = await AppStoragePaths.getHiddenBackupsDir(
        baseDirOverride: baseDirOverride,
      );
      final now = DateTime.now();
      final ym = '${now.year}_${now.month.toString().padLeft(2, '0')}';
      final vaultZipFile = File(p.join(hiddenDir.path, 'vault_$ym.zip'));

      final newBytes = await backupFile.readAsBytes();
      if (newBytes.isEmpty) return null;
      final newHash = md5.convert(newBytes).toString();
      final entryName = p.basename(backupFile.path);

      Archive archive;
      final Map<String, String> hashMap = {};

      if (await vaultZipFile.exists() && await vaultZipFile.length() > 0) {
        try {
          final existingBytes = await vaultZipFile.readAsBytes();
          archive = ZipDecoder().decodeBytes(existingBytes);
          final idxFile = archive.findFile(_hashIndexEntryName);
          if (idxFile != null) {
            final decoded = jsonDecode(utf8.decode(idxFile.content as List<int>));
            if (decoded is Map) {
              for (final e in decoded.entries) {
                hashMap[e.key.toString()] = e.value.toString();
              }
            }
          }
        } catch (_) {
          archive = Archive();
        }
      } else {
        archive = Archive();
      }

      // منع التكرار: إذا كانت نفس النسخة بالضبط (نفس MD5) محفوظة مسبقاً في نفس الشهر فلا نضاعف الحجم!
      if (hashMap.values.contains(newHash)) {
        await _markHiddenOnWindows(vaultZipFile.path);
        return vaultZipFile;
      }

      // إعادة بناء الأرشيف مع إضافة النسخة الجديدة وفهرس البصمات بأقصى مستوى ضغط (Deflate Level 9)
      final rebuilt = Archive();
      for (final f in archive.files) {
        if (!f.isFile || f.name == _hashIndexEntryName || f.name == entryName) continue;
        final content = f.content as List<int>;
        rebuilt.addFile(ArchiveFile(f.name, content.length, content)..lastModTime = f.lastModTime);
      }

      final newEntry = ArchiveFile(entryName, newBytes.length, newBytes)
        ..lastModTime = now.millisecondsSinceEpoch ~/ 1000;
      rebuilt.addFile(newEntry);

      hashMap[entryName] = newHash;
      final indexBytes = utf8.encode(jsonEncode(hashMap));
      rebuilt.addFile(ArchiveFile(_hashIndexEntryName, indexBytes.length, indexBytes));

      final encoded = ZipEncoder().encode(rebuilt, level: 9);
      if (encoded == null || encoded.isEmpty) return null;

      // كتابة ذرّية عبر ملف مؤقت ثم استبدال لضمان عدم تلف الأرشيف عند انقطاع الكهرباء
      final tmpZip = File('${vaultZipFile.path}.tmp');
      await tmpZip.writeAsBytes(encoded, flush: true);
      if (await vaultZipFile.exists()) {
        try {
          await vaultZipFile.delete();
        } catch (_) {}
      }
      await tmpZip.rename(vaultZipFile.path);
      await _markHiddenOnWindows(vaultZipFile.path);
      return vaultZipFile;
    } catch (e) {
      debugPrint('⚠️ HiddenBackupVaultService.archiveBackupToHiddenVault note: $e');
      return null;
    }
  }

  /// استعراض جميع النسخ الاحتياطية التاريخية المحفوظة داخل الأرشيفات المخفية (حتى المحذوفة من سطح المكتب)
  static Future<List<HiddenVaultEntryInfo>> listVaultEntries({
    Directory? baseDirOverride,
  }) async {
    final results = <HiddenVaultEntryInfo>[];
    try {
      final hiddenDir = await AppStoragePaths.getHiddenBackupsDir(
        baseDirOverride: baseDirOverride,
      );
      if (!await hiddenDir.exists()) return results;

      final zipFiles = <File>[];
      await for (final entity in hiddenDir.list()) {
        if (entity is File &&
            p.basename(entity.path).toLowerCase().startsWith('vault_') &&
            entity.path.toLowerCase().endsWith('.zip')) {
          zipFiles.add(entity);
        }
      }
      zipFiles.sort((a, b) => b.path.compareTo(a.path));

      for (final zf in zipFiles) {
        try {
          final bytes = await zf.readAsBytes();
          final archive = ZipDecoder().decodeBytes(bytes);
          for (final f in archive.files) {
            if (!f.isFile || f.name == _hashIndexEntryName) continue;
            final lower = f.name.toLowerCase();
            if (!lower.endsWith('.pharmaos_backup') && !lower.endsWith('.db') && !lower.endsWith('.gz')) {
              continue;
            }
            final modDt = f.lastModTime > 0
                ? DateTime.fromMillisecondsSinceEpoch(f.lastModTime * 1000)
                : zf.lastModifiedSync();
            results.add(HiddenVaultEntryInfo(
              vaultZipPath: zf.path,
              entryName: f.name,
              compressedBytes: f.size,
              uncompressedBytes: f.size,
              modifiedAt: modDt,
            ));
          }
        } catch (e) {
          debugPrint('⚠️ Failed reading vault archive ${zf.path}: $e');
        }
      }
    } catch (_) {}

    results.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return results;
  }

  /// استخراج أي نسخة تاريخية من الأرشيف المخفي إلى ملف مؤقت جاهز للاستعادة الفورية 100%
  static Future<File?> extractEntryToTempFile(String virtualOrZipPath, {String? entryName}) async {
    String zipPath = virtualOrZipPath;
    String? targetEntry = entryName;
    if (isVaultVirtualPath(virtualOrZipPath)) {
      final parsed = parseVaultVirtualPath(virtualOrZipPath);
      if (parsed == null) return null;
      zipPath = parsed.zipPath;
      targetEntry = parsed.entryName;
    }
    if (targetEntry == null || targetEntry.isEmpty) return null;

    final zf = File(zipPath);
    if (!await zf.exists()) return null;

    try {
      final archive = ZipDecoder().decodeBytes(await zf.readAsBytes());
      final file = archive.findFile(targetEntry);
      if (file == null || !file.isFile) return null;

      final outFile = File(
        p.join(
          Directory.systemTemp.path,
          'pharmaos_vault_restore_${DateTime.now().microsecondsSinceEpoch}_${p.basename(targetEntry)}',
        ),
      );
      await outFile.writeAsBytes(file.content as List<int>, flush: true);
      return outFile;
    } catch (e) {
      debugPrint('⚠️ extractEntryToTempFile error: $e');
      return null;
    }
  }
}
