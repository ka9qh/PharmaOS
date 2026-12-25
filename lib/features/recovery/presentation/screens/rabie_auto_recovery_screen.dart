// شاشة الاسترداد التلقائي الفوري (Zero-Click Auto-Recovery) لـ «صيدلية الربيع العربي» (466)
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/services/rabie_auto_recovery_service.dart';

class RabieAutoRecoveryScreen extends StatefulWidget {
  const RabieAutoRecoveryScreen({super.key});

  @override
  State<RabieAutoRecoveryScreen> createState() => _RabieAutoRecoveryScreenState();
}

class _RabieAutoRecoveryScreenState extends State<RabieAutoRecoveryScreen> {
  String _statusText = 'جاري البحث عن بيانات صيدلية الربيع العربي واستعادتها تلقائياً... يرجى الانتظار';
  double _progress = 0.08;
  bool _isRunning = true;
  RabieRecoveryResult? _result;

  @override
  void initState() {
    super.initState();
    _startRecovery();
  }

  Future<void> _startRecovery() async {
    if (mounted) {
      setState(() {
        _isRunning = true;
        _progress = 0.08;
        _statusText = 'جاري البحث عن بيانات صيدلية الربيع العربي واستعادتها تلقائياً... يرجى الانتظار';
      });
    }

    final res = await RabieAutoRecoveryService.runZeroClickRecovery(
      onProgress: (status, prog) {
        if (mounted) {
          setState(() {
            _statusText = status;
            _progress = prog;
          });
        }
      },
    );

    if (mounted) {
      setState(() {
        _isRunning = false;
        _result = res;
        _progress = 1.0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF0A1628),
        body: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 640),
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF111D35),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: res == null
                    ? const Color(0xFF0D9488).withValues(alpha: 0.5)
                    : (res.success ? Colors.greenAccent.withValues(alpha: 0.6) : Colors.redAccent),
                width: 1.5,
              ),
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 30, offset: Offset(0, 12)),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 40,
                  backgroundColor: res == null
                      ? const Color(0xFF0D9488).withValues(alpha: 0.2)
                      : (res.success ? Colors.green.withValues(alpha: 0.2) : Colors.red.withValues(alpha: 0.2)),
                  child: Icon(
                    res == null
                        ? Icons.health_and_safety_rounded
                        : (res.success ? Icons.verified_rounded : Icons.error_outline_rounded),
                    size: 44,
                    color: res == null
                        ? const Color(0xFF2DD4BF)
                        : (res.success ? Colors.greenAccent : Colors.redAccent),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'صيدلية الربيع العربي — الاسترداد الذكي الآمن',
                  style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                if (_isRunning) ...[
                  Text(
                    _statusText,
                    style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.6),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: LinearProgressIndicator(
                      value: _progress,
                      minHeight: 10,
                      backgroundColor: Colors.white12,
                      valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF14B8A6)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'يعمل الاسترداد تلقائياً بالكامل (حتى بدون إنترنت) مع حفظ نسخة أمان أولاً.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ] else if (res != null && res.success) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF064E3B).withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.4)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          res.arabicSummaryNumbers,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            height: 1.7,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'المصدر المعتمد: ${res.winningSource}  •  إصدار القاعدة: v${res.schemaVersion}',
                          style: const TextStyle(color: Colors.greenAccent, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          '✅ تم تثبيت تفعيل «صيدلية الربيع العربي» مباشرة بدون الحاجة لإدخال رمز التفعيل.',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      icon: const Icon(Icons.login_rounded, size: 26),
                      label: const Text('دخول إلى النظام الآن'),
                      onPressed: () => context.go('/login'),
                    ),
                  ),
                ] else if (res != null) ...[
                  Text(
                    res.message,
                    style: const TextStyle(color: Colors.orangeAccent, fontSize: 14, height: 1.6),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: _startRecovery,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                        onPressed: () => context.go('/login'),
                        child: const Text('متابعة إلى الدخول'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
