// سكريبت تصدير كتالوج الأدوية الكامل (33,558+ صنف، الشركات 856+، الموردين 275+، التصنيفات 58+)
// لدمجه داخل تطبيق المدير (pharmaos_owner_app/assets/data/pharmaos_catalog.db.gz)
// التشغيل: dart --packages=.dart_tool/package_config.json tools/export_owner_catalog.dart

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

Future<void> main(List<String> args) async {
  final sourceCandidates = <String>[
    if (args.isNotEmpty) args.first,
    p.join(
      Platform.environment['APPDATA'] ?? r'C:\Users\hp\AppData\Roaming',
      'com.example',
      'pharmaos',
      'pharmaos_secure.db',
    ),
    r'C:\Users\hp\Desktop\PharmaOS_Release\pharmaos_secure.db',
  ];

  String? sourcePath;
  for (final candidate in sourceCandidates) {
    if (File(candidate).existsSync()) {
      sourcePath = candidate;
      break;
    }
  }

  if (sourcePath == null) {
    stderr.writeln('❌ لم يتم العثور على قاعدة البيانات المحلية في المسارات: $sourceCandidates');
    exit(1);
  }

  final outDir = Directory(p.join(Directory.current.path, 'mobile', 'pharmaos_owner_app', 'assets', 'data'));
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }

  final rawOutDbPath = p.join(Directory.systemTemp.path, 'pharmaos_catalog_build_${DateTime.now().millisecondsSinceEpoch}.db');
  final gzOutPath = p.join(outDir.path, 'pharmaos_catalog.db.gz');

  print('📖 القراءة من قاعدة النظام: $sourcePath');
  final src = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
  final dst = sqlite3.open(rawOutDbPath);

  try {
    dst.execute('PRAGMA journal_mode = OFF;');
    dst.execute('PRAGMA synchronous = OFF;');
    dst.execute('PRAGMA temp_store = MEMORY;');

    dst.execute('''
      CREATE TABLE catalog_categories (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        name_en TEXT,
        name_ar TEXT
      );
      CREATE TABLE catalog_companies (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        name_en TEXT,
        name_ar TEXT,
        country_ar TEXT,
        country_en TEXT
      );
      CREATE TABLE catalog_suppliers (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        name_en TEXT,
        name_ar TEXT,
        short_name TEXT,
        represented_companies TEXT,
        contact_info TEXT,
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1
      );
      CREATE TABLE catalog_medicines (
        id INTEGER PRIMARY KEY,
        name_ar TEXT NOT NULL,
        name_en TEXT NOT NULL,
        name_scientific TEXT NOT NULL DEFAULT '',
        category_id INTEGER,
        category_name TEXT,
        company_id INTEGER,
        company_name TEXT,
        supplier_id INTEGER,
        supplier_name TEXT,
        sku TEXT,
        barcode TEXT NOT NULL,
        unit TEXT NOT NULL,
        medicine_type TEXT NOT NULL,
        purchase_price REAL NOT NULL DEFAULT 0,
        selling_price REAL NOT NULL DEFAULT 0,
        qty_per_strip INTEGER NOT NULL DEFAULT 1,
        strip_purchase_price REAL NOT NULL DEFAULT 0,
        strip_selling_price REAL NOT NULL DEFAULT 0,
        qty_per_pack INTEGER NOT NULL DEFAULT 1,
        pack_purchase_price REAL NOT NULL DEFAULT 0,
        pack_selling_price REAL NOT NULL DEFAULT 0,
        qty_per_carton INTEGER NOT NULL DEFAULT 1,
        carton_purchase_price REAL NOT NULL DEFAULT 0,
        carton_selling_price REAL NOT NULL DEFAULT 0,
        reserve_field1 TEXT,
        reserve_field2 TEXT,
        reserve_field3 TEXT,
        reorder_level INTEGER NOT NULL DEFAULT 10,
        is_active INTEGER NOT NULL DEFAULT 1
      );
      CREATE TABLE catalog_meta (
        k TEXT PRIMARY KEY,
        v TEXT NOT NULL
      );
    ''');

    // 1) التصنيفات
    final cats = src.select('SELECT id, name, name_en, name_ar FROM categories ORDER BY id');
    final catStmt = dst.prepare('INSERT INTO catalog_categories (id, name, name_en, name_ar) VALUES (?, ?, ?, ?)');
    for (final r in cats) {
      catStmt.execute([r['id'], r['name'] ?? '', r['name_en'], r['name_ar']]);
    }
    catStmt.dispose();

    // 2) الشركات
    final comps = src.select('SELECT id, name, name_en, name_ar, country_ar, country_en FROM companies ORDER BY id');
    final compStmt = dst.prepare(
      'INSERT INTO catalog_companies (id, name, name_en, name_ar, country_ar, country_en) VALUES (?, ?, ?, ?, ?, ?)',
    );
    for (final r in comps) {
      compStmt.execute([r['id'], r['name'] ?? '', r['name_en'], r['name_ar'], r['country_ar'], r['country_en']]);
    }
    compStmt.dispose();

    // 3) الموردين
    final sups = src.select(
      'SELECT id, name, name_en, name_ar, short_name, represented_companies, contact_info, notes, is_active FROM suppliers ORDER BY id',
    );
    final supStmt = dst.prepare(
      'INSERT INTO catalog_suppliers (id, name, name_en, name_ar, short_name, represented_companies, contact_info, notes, is_active) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    );
    for (final r in sups) {
      supStmt.execute([
        r['id'],
        r['name'] ?? '',
        r['name_en'],
        r['name_ar'],
        r['short_name'],
        r['represented_companies'],
        r['contact_info'],
        r['notes'],
        r['is_active'] ?? 1,
      ]);
    }
    supStmt.dispose();

    // 4) الأدوية كاملة مع أسماء الشركة والمورد والتصنيف عبر JOIN
    final meds = src.select('''
      SELECT
        m.id, m.name_ar, m.name_en, m.name_scientific,
        m.category_id, COALESCE(NULLIF(c.name_ar, ''), c.name) AS category_name,
        m.company_id, COALESCE(NULLIF(co.name_ar, ''), co.name) AS company_name,
        m.supplier_id, COALESCE(NULLIF(s.name_ar, ''), s.name) AS supplier_name,
        m.sku, m.barcode, m.unit, m.medicine_type,
        m.purchase_price, m.selling_price,
        m.qty_per_strip, m.strip_purchase_price, m.strip_selling_price,
        m.qty_per_pack, m.pack_purchase_price, m.pack_selling_price,
        m.qty_per_carton, m.carton_purchase_price, m.carton_selling_price,
        m.reserve_field1, m.reserve_field2, m.reserve_field3,
        m.reorder_level, m.is_active
      FROM medicines m
      LEFT JOIN categories c ON c.id = m.category_id
      LEFT JOIN companies co ON co.id = m.company_id
      LEFT JOIN suppliers s ON s.id = m.supplier_id
      ORDER BY m.id
    ''');

    dst.execute('BEGIN TRANSACTION;');
    final medStmt = dst.prepare('''
      INSERT INTO catalog_medicines (
        id, name_ar, name_en, name_scientific,
        category_id, category_name, company_id, company_name, supplier_id, supplier_name,
        sku, barcode, unit, medicine_type,
        purchase_price, selling_price,
        qty_per_strip, strip_purchase_price, strip_selling_price,
        qty_per_pack, pack_purchase_price, pack_selling_price,
        qty_per_carton, carton_purchase_price, carton_selling_price,
        reserve_field1, reserve_field2, reserve_field3,
        reorder_level, is_active
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    for (final r in meds) {
      medStmt.execute([
        r['id'],
        r['name_ar'] ?? '',
        r['name_en'] ?? '',
        r['name_scientific'] ?? '',
        r['category_id'],
        r['category_name'],
        r['company_id'],
        r['company_name'],
        r['supplier_id'],
        r['supplier_name'],
        r['sku'],
        r['barcode'] ?? '',
        r['unit'] ?? 'علبة',
        r['medicine_type'] ?? 'أدوية أخرى',
        r['purchase_price'] ?? 0.0,
        r['selling_price'] ?? 0.0,
        r['qty_per_strip'] ?? 1,
        r['strip_purchase_price'] ?? 0.0,
        r['strip_selling_price'] ?? 0.0,
        r['qty_per_pack'] ?? 1,
        r['pack_purchase_price'] ?? 0.0,
        r['pack_selling_price'] ?? 0.0,
        r['qty_per_carton'] ?? 1,
        r['carton_purchase_price'] ?? 0.0,
        r['carton_selling_price'] ?? 0.0,
        r['reserve_field1'],
        r['reserve_field2'],
        r['reserve_field3'],
        r['reorder_level'] ?? 10,
        r['is_active'] ?? 1,
      ]);
    }
    medStmt.dispose();
    dst.execute('COMMIT;');

    dst.execute('''
      CREATE INDEX idx_cat_med_name_ar ON catalog_medicines(name_ar);
      CREATE INDEX idx_cat_med_name_en ON catalog_medicines(name_en);
      CREATE INDEX idx_cat_med_sci ON catalog_medicines(name_scientific);
      CREATE INDEX idx_cat_med_barcode ON catalog_medicines(barcode);
      CREATE INDEX idx_cat_med_type ON catalog_medicines(medicine_type);
      CREATE INDEX idx_cat_med_company ON catalog_medicines(company_id);
      CREATE INDEX idx_cat_med_supplier ON catalog_medicines(supplier_id);
      CREATE INDEX idx_cat_comp_name ON catalog_companies(name);
      CREATE INDEX idx_cat_sup_name ON catalog_suppliers(name);
    ''');

    final metaStmt = dst.prepare('INSERT INTO catalog_meta (k, v) VALUES (?, ?)');
    metaStmt.execute(['version', '20261201']);
    metaStmt.execute(['medicines_count', meds.length.toString()]);
    metaStmt.execute(['companies_count', comps.length.toString()]);
    metaStmt.execute(['suppliers_count', sups.length.toString()]);
    metaStmt.execute(['categories_count', cats.length.toString()]);
    metaStmt.execute(['exported_at', DateTime.now().toIso8601String()]);
    metaStmt.dispose();

    dst.execute('VACUUM;');

    print('✅ تم تصدير الكتالوج:');
    print('   - الأدوية: ${meds.length}');
    print('   - الشركات: ${comps.length}');
    print('   - الموردين: ${sups.length}');
    print('   - التصنيفات: ${cats.length}');
  } finally {
    src.dispose();
    dst.dispose();
  }

  final rawBytes = File(rawOutDbPath).readAsBytesSync();
  final compressed = gzip.encode(rawBytes);
  File(gzOutPath).writeAsBytesSync(compressed);
  try {
    File(rawOutDbPath).deleteSync();
  } catch (_) {}

  final rawMb = (rawBytes.length / (1024 * 1024)).toStringAsFixed(2);
  final gzMb = (compressed.length / (1024 * 1024)).toStringAsFixed(2);
  print('📦 الملف الخام: $rawMb MB  -->  المضغوط: $gzMb MB ($gzOutPath)');
}

