// شاشة البث المباشر الفوري (شاشة النظام + كاميرا المراقبة بدون تخزين أي صور على اللابتوب)
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import '../widgets/scope_filter_bar.dart';

class LiveScreenCctvScreen extends StatefulWidget {
  final OwnerConfig config;

  const LiveScreenCctvScreen({super.key, required this.config});

  @override
  State<LiveScreenCctvScreen> createState() => _LiveScreenCctvScreenState();
}

class _LiveScreenCctvScreenState extends State<LiveScreenCctvScreen> {
  StreamController<LiveStreamUpdate>? _streamCtrl;
  StreamSubscription<LiveStreamUpdate>? _sub;

  String _channel = 'screen'; // 'screen' | 'camera'
  String _quality = 'auto'; // 'auto' | 'low' | 'medium' | 'high'
  bool _wholeScreen = false;
  bool _isPaused = false;
  bool _isConnected = false;
  String _statusText = 'جاري تجهيز البث المباشر...';

  Uint8List? _currentBytes;
  DateTime? _lastFrameAt;

  // قياسات السرعة الحقيقية (Real FPS & Throughput)
  final List<DateTime> _frameTimes = [];
  int _lastFrameBytes = 0;
  double _measuredFps = 0.0;
  String _activeProfileLabel = 'auto';

  @override
  void initState() {
    super.initState();
    _startConnection();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _streamCtrl?.close();
    super.dispose();
  }

  void _startConnection() {
    _sub?.cancel();
    _streamCtrl?.close();

    _streamCtrl = OwnerApiService.connectLiveStream(
      cfg: widget.config,
      initialChannel: _channel,
      initialQuality: _quality,
      initialWholeScreen: _wholeScreen,
      onStatus: (text, connected) {
        if (!mounted) return;
        setState(() {
          _statusText = text;
          _isConnected = connected;
        });
      },
      onDesktopDataUpdated: (_) {},
    );

    _sub = _streamCtrl!.stream.listen((update) {
      if (!mounted || _isPaused) return;
      if (update.frameType != _channel) return;

      final now = DateTime.now();
      _frameTimes.add(now);
      _frameTimes.removeWhere((t) => now.difference(t).inMilliseconds > 2000);

      setState(() {
        _currentBytes = update.bytes;
        _lastFrameBytes = update.byteLength;
        _lastFrameAt = update.capturedAt;
        _measuredFps = _frameTimes.length / 2.0;
        _activeProfileLabel = update.profile;
      });
    });
  }

  void _switchChannel(String ch) {
    if (_channel == ch) return;
    setState(() {
      _channel = ch;
      _currentBytes = null;
      _frameTimes.clear();
      _measuredFps = 0;
      _isPaused = false;
    });
    OwnerApiService.dispatchActiveStreamControl(
      action: 'switch',
      channel: ch,
      quality: _quality,
      wholeScreen: _wholeScreen,
    );
  }

  void _setQuality(String q) {
    setState(() => _quality = q);
    OwnerApiService.dispatchActiveStreamControl(
      action: _isPaused ? 'stop' : 'start',
      channel: _channel,
      quality: q,
      wholeScreen: _wholeScreen,
    );
  }

  void _togglePause() {
    final next = !_isPaused;
    setState(() => _isPaused = next);
    OwnerApiService.dispatchActiveStreamControl(
      action: next ? 'stop' : 'start',
      channel: _channel,
      quality: _quality,
      wholeScreen: _wholeScreen,
    );
  }

  String _qualityLabel(String q) {
    switch (q) {
      case 'low':
        return 'نت ضعيف جداً (240p)';
      case 'medium':
        return 'متوسط (360p)';
      case 'high':
        return 'عالي (480p)';
      default:
        return 'تلقائي ذكي حسب النت';
    }
  }

  @override
  Widget build(BuildContext context) {
    final kbPerFrame = (_lastFrameBytes / 1024).toStringAsFixed(1);

    return Scaffold(
      backgroundColor: OwnerTheme.lightBg,
      appBar: AppBar(
        title: const Text('البث المباشر والكاميرا الفورية'),
        actions: [
          IconButton(
            tooltip: _isPaused ? 'استئناف البث' : 'إيقاف مؤقت للبث',
            onPressed: _togglePause,
            icon: Icon(_isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
          ),
          IconButton(
            tooltip: 'إعادة الاتصال بالبث',
            onPressed: _startConnection,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScopeFilterBar(
              config: widget.config,
              onScopeChanged: () {
                setState(() => _currentBytes = null);
                _startConnection();
              },
            ),
            const SizedBox(height: 10),
            // اختيار نوع البث (شاشة النظام أو الكاميرا)
            Row(
              children: [
                Expanded(
                  child: _modeButton(
                    icon: Icons.desktop_windows_outlined,
                    label: 'شاشة النظام الحية',
                    active: _channel == 'screen',
                    onTap: () => _switchChannel('screen'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _modeButton(
                    icon: Icons.videocam_outlined,
                    label: 'كاميرا المراقبة',
                    active: _channel == 'camera',
                    onTap: () => _switchChannel('camera'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // شريط التحكم بالجودة والسرعة (يتكيف مع ضعف النت)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: OwnerTheme.cardDecoration(),
              child: Row(
                children: [
                  const Icon(Icons.speed_outlined, size: 18, color: OwnerTheme.primaryTeal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _quality,
                        isDense: true,
                        items: const [
                          DropdownMenuItem(value: 'auto', child: Text('تلقائي حسب سرعة النت', style: TextStyle(fontSize: 12.5))),
                          DropdownMenuItem(value: 'low', child: Text('نت ضعيف جداً (اقتصادي 240p)', style: TextStyle(fontSize: 12.5))),
                          DropdownMenuItem(value: 'medium', child: Text('متوازن (360p)', style: TextStyle(fontSize: 12.5))),
                          DropdownMenuItem(value: 'high', child: Text('جودة عالية (480p)', style: TextStyle(fontSize: 12.5))),
                        ],
                        onChanged: (v) {
                          if (v != null) _setQuality(v);
                        },
                      ),
                    ),
                  ),
                  if (_channel == 'screen')
                    FilterChip(
                      label: const Text('الشاشة كاملة', style: TextStyle(fontSize: 11)),
                      selected: _wholeScreen,
                      onSelected: (val) {
                        setState(() => _wholeScreen = val);
                        OwnerApiService.dispatchActiveStreamControl(
                          action: _isPaused ? 'stop' : 'start',
                          channel: _channel,
                          quality: _quality,
                          wholeScreen: val,
                        );
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // نافذة عرض الفيديو المباشر
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: OwnerTheme.borderColor),
                ),
                clipBehavior: Clip.antiAlias,
                child: _currentBytes != null
                    ? InteractiveViewer(
                        maxScale: 4.0,
                        child: Center(
                          child: Image.memory(
                            _currentBytes!,
                            gaplessPlayback: true,
                            fit: BoxFit.contain,
                          ),
                        ),
                      )
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: 14),
                              Text(
                                _isPaused
                                    ? 'البث متوقف مؤقتاً'
                                    : (_channel == 'camera'
                                        ? 'جاري استلام بث الكاميرا في الذاكرة...'
                                        : 'جاري استلام بث شاشة النظام...'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: OwnerTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _statusText,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: OwnerTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 10),

            // شريط إحصائيات البث الحقيقية أسفل الشاشة
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: OwnerTheme.cardDecoration(),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 10,
                        color: (_isConnected && !_isPaused)
                            ? OwnerTheme.successGreen
                            : OwnerTheme.accentAmber,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _isPaused ? 'متوقف' : (_isConnected ? 'بث حي متصل' : 'قيد الربط'),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Text(
                    'السرعة: ${_measuredFps.toStringAsFixed(1)} FPS • الإطار: $kbPerFrame KB',
                    style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                  ),
                  Text(
                    _lastFrameAt != null
                        ? _qualityLabel(_activeProfileLabel)
                        : 'بدون تخزين ملفات',
                    style: const TextStyle(fontSize: 11, color: OwnerTheme.primaryTeal),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: active ? OwnerTheme.primaryTeal : OwnerTheme.cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? OwnerTheme.primaryTeal : OwnerTheme.borderColor,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 19, color: active ? Colors.white : OwnerTheme.textSecondary),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: active ? Colors.white : OwnerTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
