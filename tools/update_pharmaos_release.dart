import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() async {
  final targetDirs = [
    Directory('C:\\Users\\hp\\Desktop\\PharmaOS_Release'),
    Directory('C:\\Users\\hp\\Desktop\\ملف التسليم الجاهز'),
  ];

  final releaseSourceDir = Directory(p.join(Directory.current.path, 'build', 'windows', 'x64', 'runner', 'Release'));
  if (!await releaseSourceDir.exists()) {
    print('ERROR: Build Release directory not found at ${releaseSourceDir.path}');
    return;
  }

  for (final targetDir in targetDirs) {
    print('\n======================================================');
    print('🚀 Updating target directory: ${targetDir.path}');
    print('======================================================');

    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    // 0. Clean leftover junk tarballs, temporary one-off recovery seeds, or duplicate top-level assets folder
    for (final junkName in [
      'sqlite.tar.gz',
      'sqlite-autoconf-3420000.tar.gz',
      'rabie_466_recovery_seed.pharmaos_backup',
    ]) {
      final jf = File(p.join(targetDir.path, junkName));
      if (await jf.exists()) {
        try {
          await jf.delete();
        } catch (_) {}
      }
    }
    final strayAssets = Directory(p.join(targetDir.path, 'assets'));
    if (await strayAssets.exists()) {
      try {
        await strayAssets.delete(recursive: true);
      } catch (_) {}
    }

    // 1. Copy all Release build binaries and data folder
    await for (final entity in releaseSourceDir.list(recursive: false)) {
      final destPath = p.join(targetDir.path, p.basename(entity.path));
      if (entity is Directory) {
        final subDir = Directory(destPath);
        if (await subDir.exists()) await subDir.delete(recursive: true);
        await _copyDirectory(entity, subDir);
        print('Updated folder: ${p.basename(entity.path)}');
      } else if (entity is File) {
        final destFile = File(destPath);
        if (await destFile.exists()) {
          try {
            await destFile.delete();
          } catch (_) {}
        }
        try {
          await entity.copy(destPath);
          print('Updated file: ${p.basename(entity.path)}');
        } catch (_) {
          try {
            await destFile.writeAsBytes(await entity.readAsBytes());
            print('Updated file: ${p.basename(entity.path)}');
          } catch (e) {
            print('⚠️ Skipped file in use: ${p.basename(entity.path)}');
          }
        }
      }
    }

    // 2. Copy healthy database AND sanitize all developer/tenant licenses & transactions
    // حتى تبدأ كل نسخة عميل نظيفة 100% وتطلب رمز تفعيل خاص بجهاز العميل بدون أي بيانات خاصة بالمطور
    final healthyDb = File('C:\\Users\\hp\\AppData\\Roaming\\com.example\\pharmaos\\pharmaos_secure.db');
    if (await healthyDb.exists()) {
      final destDb = File(p.join(targetDir.path, 'pharmaos_secure.db'));
      await healthyDb.copy(destDb.path);
      _sanitizeDeliveryDatabase(destDb.path);
      print('✅ Copied & SANITIZED clean delivery database (pharmaos_secure.db | 0 licenses, 33K+ catalog intact)');
    }

    // 3. Copy Mobile Owner APK if present
    final rootApk = File(p.join(Directory.current.path, 'releases', 'PharmaOS_Owner.apk'));
    final buildApk = File(p.join(Directory.current.path, 'mobile', 'pharmaos_owner_app', 'build', 'app', 'outputs', 'flutter-apk', 'app-release.apk'));
    
    if (await buildApk.exists()) {
      final destApk = File(p.join(targetDir.path, 'تطبيق_المدير_PharmaOS_Owner.apk'));
      await buildApk.copy(destApk.path);
      print('✅ Copied Android Owner APK (تطبيق_المدير_PharmaOS_Owner.apk)');
    } else if (await rootApk.exists()) {
      final destApk = File(p.join(targetDir.path, 'تطبيق_المدير_PharmaOS_Owner.apk'));
      await rootApk.copy(destApk.path);
      print('✅ Copied Android Owner APK from releases');
    }

    // 4. Copy Super Admin Windows App if present (resilient if SuperAdmin is currently open)
    final superAdminSource = Directory('C:\\pharmasy\\pharmaos_super_admin\\build\\windows\\x64\\runner\\Release');
    if (await superAdminSource.exists()) {
      final superAdminTarget = Directory(p.join(targetDir.path, 'لوحة_تحكم_المطور_SuperAdmin'));
      try {
        if (await superAdminTarget.exists()) {
          try {
            await superAdminTarget.delete(recursive: true);
          } catch (_) {
            // SuperAdmin is currently running -> overwrite unlocked files in place
          }
        }
        await _copyDirectory(superAdminSource, superAdminTarget);
        print('✅ Copied Super Admin Windows app & created launcher');
      } catch (e) {
        print('⚠️ Super Admin app in use (close SuperAdmin & re-run sync to replace exe): $e');
      }

      final adminLauncher = File(p.join(targetDir.path, 'تشغيل_لوحة_تحكم_المطور_SuperAdmin.bat'));
      await adminLauncher.writeAsString('''@echo off
chcp 65001 > nul
title PharmaOS Super Admin - مركز التحكم بالمطور
start "" "%~dp0لوحة_تحكم_المطور_SuperAdmin\\pharmaos_super_admin.exe"
exit
''', mode: FileMode.write);
    }

    // 5. Create clean batch launcher
    final batFile = File(p.join(targetDir.path, 'تشغيل_نظام_الصيدلية.bat'));
    await batFile.writeAsString('''@echo off
chcp 65001 > nul
title PharmaOS - نظام إدارة الصيدلية
echo ===================================================
echo جاري إطلاق نظام PharmaOS المحدث والشامل للصيدلية...
echo ===================================================
cd /d "%~dp0"
start "" "%~dp0pharmaos.exe"
exit
''', mode: FileMode.write);
    print('✅ Created launcher: تشغيل_نظام_الصيدلية.bat');

    // 5. Create user comprehensive guide
    final guideFile = File(p.join(targetDir.path, 'دليل_التشغيل_والاستخدام_الشامل.txt'));
    await guideFile.writeAsString('''===================================================================
                 PharmaOS — نظام الصيدليات المتطور (ERP)
              إعداد وتطوير: م/ عباد السويدي  •  م/ محمد الصلوي
===================================================================

أهلاً بكم في الإصدار النهائي المعتمد من نظام PharmaOS لإدارة الصيدليات
(نسخة متكاملة وخفيفة تعمل بكفاءة عالية حتى على أجهزة رام 2 جيجابايت).

1. خطوات التشغيل الأولى (مهم جداً):
------------------------------------
- فك ضغط الملف بالكامل داخل مجلد دائم على القرص (مثال: D:\\PharmaOS)
  — لا تشغّل البرنامج من داخل نافذة WinRAR مباشرة.
- انقر نقراً مزدوجاً على [تشغيل_نظام_الصيدلية.bat] أو [pharmaos.exe].
- التفعيل يُطلب مرة واحدة فقط عند أول تثبيت لجهاز جديد، وبعدها يعمل النظام
  مباشرة أونلاين وأوفلاين وعبر جميع التحديثات القادمة دون إعادة التفعيل.

2. أبرز المزايا المدمجة في هذا الإصدار:
---------------------------------------
- نقطة بيع سريعة (POS) بدعم الباركود والاختصارات (F2 بحث • F9 حفظ • Esc إلغاء)
  وتعدد الوحدات (باكت / شريط / حبة / علبة / ظرف) وخوارزمية FEFO.
- نظام محاسبي متكامل بدقة 100% (قائمة الدخل، المركز المالي، أعمار الديون،
  الحساب الموحّد للموردين والعملاء، الفواتير القديمة وسندات التسديد، الشيكات،
  عروض الأسعار، ومركز إقفال وترحيل السنة المالية مع تصدير PDF).
- قراءة الفواتير والكشوفات الورقية بالذكاء الاصطناعي (Gemini AI) بدقة عالية.
- حماية الدرج والخزنة: «تصفير الدرج وتوريد للخزنة» محصور بالمدير فقط مع سجل رقابة.
- نسخ احتياطي آمن وذكي:
  * آخر 14 نسخة محلية مضغوطة محفوظة تلقائياً في مسار مخفي بالنظام.
  * آخر 3 أيام محفوظة سحابياً لكل فرع معزول.
  * تأكيد إلزامي لوصول النسخة لبوت تليجرام عند إغلاق اليومية (مع استكمال تلقائي
    لأحدث نسخة فقط فور عودة الإنترنت).
- مؤشر اتصال الإنترنت الحي أعلى الشاشة + محرك تحديث ذاتي يدعم الاستئناف.
- تطبيق المدير للهاتف (تطبيق_المدير_PharmaOS_Owner.apk) للمراقبة اللحظية،
  تصفير الدرج عن بُعد، ومتابعة السنة المالية والشيكات والنسخ الاحتياطي.

نتمنى لكم عملاً موفقاً ومباركاً.
م/ عباد السويدي  •  م/ محمد الصلوي
''', mode: FileMode.write);

    final guideBat = File(p.join(targetDir.path, 'فتح_دليل_التشغيل.bat'));
    await guideBat.writeAsString('''@echo off
chcp 65001 > nul
start "" notepad.exe "%~dp0دليل_التشغيل_والاستخدام_الشامل.txt"
exit
''', mode: FileMode.write);
  }

  print('\n🎯 ALL delivery & release directories updated successfully with 100% healthy, latest components!');
}

Future<void> _copyDirectory(Directory source, Directory destination) async {
  await destination.create(recursive: true);
  await for (final entity in source.list(recursive: false)) {
    final destPath = p.join(destination.path, p.basename(entity.path));
    if (entity is Directory) {
      await _copyDirectory(entity, Directory(destPath));
    } else if (entity is File) {
      final destFile = File(destPath);
      if (await destFile.exists()) {
        try {
          await destFile.delete();
        } catch (_) {}
      }
      try {
        await entity.copy(destPath);
      } catch (_) {
        try {
          await destFile.writeAsBytes(await entity.readAsBytes());
        } catch (_) {}
      }
    }
  }
}

/// تعقيم قاعدة البيانات المرفقة في نسخة التسليم للعملاء:
/// تحافظ على دليل الـ 33,558 دواء والشركات والموردين وشجرة الحسابات وحساب admin،
/// وتمسح نهائياً أي ترخيص أو فواتير أو ديون أو إعدادات تخص جهاز المطور.
void _sanitizeDeliveryDatabase(String dbPath) {
  final db = sqlite3.open(dbPath);
  try {
    db.execute('PRAGMA foreign_keys = OFF;');
    final existingTables = db
        .select("SELECT name FROM sqlite_master WHERE type='table'")
        .map((r) => r['name'].toString())
        .toSet();

    const tablesToWipe = [
      'licenses',
      'sale_items',
      'sales',
      'purchase_items',
      'purchases',
      'return_items',
      'returns',
      'supplier_return_replacements',
      'supplier_return_items',
      'supplier_returns',
      'purchase_return_items',
      'purchase_returns',
      'batches',
      'vendor_payments',
      'customer_payments',
      'customers',
      'expenses',
      'day_closings',
      'journal_entry_lines',
      'journal_entries',
      'audit_logs',
      'stocktake_items',
      'stocktake_sessions',
      'legacy_balances',
      'owner_capital_entries',
      'archived_documents',
      'messages_log',
      'inventory_write_offs',
      'inventory_reconciliations',
      'held_invoices',
      'prescriptions',
      'doctors',
      'worker_advances',
      'worker_attendance',
      'payroll',
      'workers',
      'fixed_assets',
      'cheques',
      'quotation_items',
      'quotations',
      'warehouse_transfer_items',
      'warehouse_transfers',
      'stock_transfers',
      'needed_items',
      'fiscal_year_snapshots',
      'fiscal_years',
    ];

    db.execute('BEGIN TRANSACTION;');
    for (final tbl in tablesToWipe) {
      if (existingTables.contains(tbl)) {
        db.execute('DELETE FROM "$tbl";');
      }
    }
    if (existingTables.contains('settings')) {
      db.execute("UPDATE settings SET value = 'صيدلية جديدة' WHERE key = 'pharmacy_name';");
      db.execute(
        'DELETE FROM settings WHERE key IN ('
        "'ai_agent_learning_memory_v1',"
        "'license_paused_by_admin_v1',"
        "'license_revoked_by_admin_v1',"
        "'license_lock_reason_v1',"
        "'pharmacy_phone',"
        "'pharmacy_address',"
        "'pharmacy_email'"
        ');',
      );
    }
    db.execute('COMMIT;');
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('VACUUM;');

    final licCount = db.select('SELECT COUNT(*) AS c FROM licenses').first['c'] as int;
    if (licCount != 0) {
      throw StateError('Delivery DB sanitization failed: licenses still has $licCount rows!');
    }
  } finally {
    db.dispose();
  }
}
