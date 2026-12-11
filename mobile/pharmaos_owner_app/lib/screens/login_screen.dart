// شاشة تسجيل الدخول والربط بالصيدلية (تصميم فاتح بسيط بدون شعارات) - PharmaOS Owner App
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../config/supabase_config.dart';
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import 'main_navigation_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _licenseController = TextEditingController();
  final _pharmacyNameController = TextEditingController();
  final _pharmacyIdController = TextEditingController(text: '2');
  final _branchIdController = TextEditingController(text: '2');
  final _supabaseUrlController = TextEditingController(text: SupabaseConfig.url);
  final _supabaseKeyController = TextEditingController(text: SupabaseConfig.anonKey);

  bool _isLoading = false;
  bool _showAdvanced = false;
  String? _errorMsg;

  @override
  void dispose() {
    _licenseController.dispose();
    _pharmacyNameController.dispose();
    _pharmacyIdController.dispose();
    _branchIdController.dispose();
    _supabaseUrlController.dispose();
    _supabaseKeyController.dispose();
    super.dispose();
  }

  Future<void> _openQrScanner() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _QrScannerPage()),
    );
    if (result == null || result.isEmpty || !mounted) return;
    _parseQrPayload(result);
  }

  void _parseQrPayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        setState(() {
          _licenseController.text = decoded['license_key']?.toString() ?? '';
          _pharmacyNameController.text = decoded['pharmacy_name']?.toString() ?? '';
          _pharmacyIdController.text = (decoded['pharmacy_id'] ?? '2').toString();
          _branchIdController.text = (decoded['branch_id'] ?? '2').toString();
          if ((decoded['supabase_url']?.toString() ?? '').isNotEmpty) {
            _supabaseUrlController.text = decoded['supabase_url'].toString();
          }
          if ((decoded['supabase_key']?.toString() ?? '').isNotEmpty) {
            _supabaseKeyController.text = decoded['supabase_key'].toString();
          }
          _errorMsg = null;
        });
        _login();
        return;
      }
    } catch (_) {}

    if (raw.contains('|')) {
      final parts = raw.split('|');
      setState(() {
        _licenseController.text = parts.first.trim();
        if (parts.length > 1) _pharmacyIdController.text = parts[1].trim();
        if (parts.length > 2) _branchIdController.text = parts[2].trim();
        _errorMsg = null;
      });
    } else {
      setState(() {
        _licenseController.text = raw.trim();
        _errorMsg = null;
      });
    }
  }

  Future<void> _login() async {
    final key = _licenseController.text.trim();
    if (key.isEmpty) {
      setState(() => _errorMsg = 'يرجى إدخال رمز الترخيص أو مسح QR من شاشة الإعدادات في النظام');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });

    final cfg = OwnerConfig(
      pharmacyId: int.tryParse(_pharmacyIdController.text.trim()) ?? 2,
      branchId: int.tryParse(_branchIdController.text.trim()) ?? 2,
      pharmacyName: _pharmacyNameController.text.trim().isNotEmpty
          ? _pharmacyNameController.text.trim()
          : 'صيدلية PharmaOS',
      licenseKey: key,
      supabaseUrl: _supabaseUrlController.text.trim(),
      supabaseKey: _supabaseKeyController.text.trim(),
    );

    final check = await OwnerApiService.testConnection(cfg);
    final hydrated = await OwnerApiService.fetchPharmacyProfile(cfg);
    await OwnerApiService.saveConfig(hydrated);
    await OwnerApiService.registerOwnerDevice(hydrated);

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (check != null && check['ok'] == true) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
      );
    } else {
      // نسمح بالدخول بالوضع المحلي مع إظهار حالة الاتصال في الشاشة الرئيسية
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم حفظ الإعدادات والدخول (تعذر الوصول حالياً للسيرفر السحابي: ${check?['error'] ?? ''})',
          ),
          backgroundColor: OwnerTheme.accentAmber,
        ),
      );
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: OwnerTheme.cardDecoration(),
                      child: Column(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: OwnerTheme.primaryTealSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.local_pharmacy_outlined,
                              color: OwnerTheme.primaryTeal,
                              size: 30,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'لوحة إدارة الصيدلية للمدير',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: OwnerTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'اتصال مباشر بالنظام المكتبي، الفواتير، المخزون والبث الحي',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: OwnerTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _isLoading ? null : _openQrScanner,
                              icon: const Icon(Icons.qr_code_scanner_rounded),
                              label: const Text('مسح QR الاقتران من نظام الكمبيوتر'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                foregroundColor: OwnerTheme.primaryTeal,
                                side: const BorderSide(color: OwnerTheme.primaryTeal),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Row(
                            children: [
                              Expanded(child: Divider()),
                              Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                  'أو الإدخال اليدوي',
                                  style: TextStyle(fontSize: 12, color: OwnerTheme.textMuted),
                                ),
                              ),
                              Expanded(child: Divider()),
                            ],
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _licenseController,
                            decoration: const InputDecoration(
                              labelText: 'مفتاح الترخيص (License Key)',
                              prefixIcon: Icon(Icons.vpn_key_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _pharmacyNameController,
                            decoration: const InputDecoration(
                              labelText: 'اسم الصيدلية (اختياري)',
                              prefixIcon: Icon(Icons.store_outlined),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _pharmacyIdController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'رقم الصيدلية',
                                    prefixIcon: Icon(Icons.tag),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _branchIdController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'رقم الفرع',
                                    prefixIcon: Icon(Icons.account_tree_outlined),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () =>
                                  setState(() => _showAdvanced = !_showAdvanced),
                              icon: Icon(
                                _showAdvanced
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                size: 18,
                              ),
                              label: const Text(
                                'إعدادات السيرفر المتقدمة (Supabase)',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          if (_showAdvanced) ...[
                            const SizedBox(height: 6),
                            TextField(
                              controller: _supabaseUrlController,
                              decoration: const InputDecoration(
                                labelText: 'رابط مشروع Supabase',
                                prefixIcon: Icon(Icons.link),
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _supabaseKeyController,
                              decoration: const InputDecoration(
                                labelText: 'مفتاح Anon Key',
                                prefixIcon: Icon(Icons.key),
                              ),
                            ),
                          ],
                          if (_errorMsg != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: OwnerTheme.dangerRed.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: OwnerTheme.dangerRed.withOpacity(0.3)),
                              ),
                              child: Text(
                                _errorMsg!,
                                style: const TextStyle(
                                    color: OwnerTheme.dangerRed, fontSize: 12),
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _isLoading ? null : _login,
                              icon: _isLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.login_rounded),
                              label: Text(_isLoading ? 'جاري التحقق...' : 'دخول وربط النظام'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QrScannerPage extends StatelessWidget {
  const _QrScannerPage();

  @override
  Widget build(BuildContext context) {
    bool popped = false;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('مسح QR الاقتران من النظام')),
        body: MobileScanner(
          onDetect: (capture) {
            if (popped) return;
            for (final barcode in capture.barcodes) {
              final raw = barcode.rawValue;
              if (raw != null && raw.isNotEmpty) {
                popped = true;
                Navigator.of(context).pop(raw);
                break;
              }
            }
          },
        ),
      ),
    );
  }
}
