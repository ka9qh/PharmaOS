import 'package:flutter/material.dart';
import '../../../../core/services/google_drive_service.dart';

class GoogleDriveOAuthDialog {
  static Future<bool> show(BuildContext context) async {
    final saved = await GoogleDriveService.getSavedOAuthCredentials();
    final idCtrl = TextEditingController(text: saved.clientId);
    final secretCtrl = TextEditingController(text: saved.clientSecret);
    String? errorMsg;

    if (!context.mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: const Row(
              children: [
                Icon(Icons.add_to_drive_rounded, color: Colors.lightBlueAccent),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'إعداد مفاتيح تسجيل الدخول الرسمي لـ Google Drive (OAuth2)',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.lightBlueAccent.withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'لفتح شاشة تسجيل دخول Google الرسمية والرفع المباشر إلى Google Drive:',
                            style: TextStyle(color: Colors.lightBlueAccent, fontWeight: FontWeight.bold, fontSize: 12.5),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '1. افتح Google Cloud Console وفعّل "Google Drive API".\n'
                            '2. من Credentials ← Create Credentials ← OAuth client ID ← اختر "Desktop app".\n'
                            '3. الصق Client ID و Client Secret أدناه مرة واحدة فقط.',
                            style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.cyanAccent,
                              side: const BorderSide(color: Colors.cyanAccent),
                            ),
                            icon: const Icon(Icons.open_in_new_rounded, size: 17),
                            label: const Text('فتح صفحة Google Cloud Console في المتصفح'),
                            onPressed: GoogleDriveService.openGoogleCloudConsole,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: idCtrl,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12.5),
                      decoration: InputDecoration(
                        labelText: 'Google OAuth Client ID',
                        hintText: 'xxxxxxxx.apps.googleusercontent.com',
                        labelStyle: const TextStyle(color: Colors.white70),
                        hintStyle: const TextStyle(color: Colors.white30),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: secretCtrl,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12.5),
                      decoration: InputDecoration(
                        labelText: 'Google OAuth Client Secret',
                        hintText: 'GOCSPX-...',
                        labelStyle: const TextStyle(color: Colors.white70),
                        hintStyle: const TextStyle(color: Colors.white30),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 10),
                      Text(errorMsg!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.blue.shade700),
                icon: const Icon(Icons.save_rounded),
                label: const Text('حفظ المفاتيح والمتابعة'),
                onPressed: () async {
                  final cid = idCtrl.text.trim();
                  final csec = secretCtrl.text.trim();
                  if (cid.isEmpty || !cid.contains('.apps.googleusercontent.com') || csec.isEmpty) {
                    setS(() => errorMsg = 'يرجى إدخال Client ID صحيح (ينتهي بـ .apps.googleusercontent.com) و Client Secret.');
                    return;
                  }
                  await GoogleDriveService.saveOAuthCredentials(
                    clientId: cid,
                    clientSecret: csec,
                  );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      ),
    );

    idCtrl.dispose();
    secretCtrl.dispose();
    return ok == true;
  }
}

