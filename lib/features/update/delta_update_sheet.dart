import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings.dart';
import '../../ui/widgets.dart';
import 'delta_update_service.dart';

/// Arabic RTL update sheet in MangaHub identity: calm blue accent, glass
/// surface (floating chrome only), spring entrance, press scale 0.97, no
/// ripple. Every button is wired: check -> download patch (or full APK on
/// any failure) -> verify -> system installer.
class DeltaUpdateSheet extends ConsumerStatefulWidget {
  const DeltaUpdateSheet({super.key, required this.service});

  final DeltaUpdateService service;

  static Future<void> show(BuildContext context, DeltaUpdateService service) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // الاتجاه يتبع لغة الواجهة (RTL عربي / LTR إنجليزي) من MaterialApp.
      builder: (_) => DeltaUpdateSheet(service: service),
    );
  }

  @override
  ConsumerState<DeltaUpdateSheet> createState() => _DeltaUpdateSheetState();
}

enum _Phase {
  checking,
  upToDate,
  available,
  downloading,
  applying,
  ready,
  error,
}

class _DeltaUpdateSheetState extends ConsumerState<DeltaUpdateSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  _Phase _phase = _Phase.checking;
  UpdateCheck? _check;
  double _progress = 0;
  String? _apkPath;
  String? _error;
  bool get _ar => ref.read(settingsProvider).arabic;
  bool _usedFullFallback = false;

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(vsync: this, value: 0);
    _spring.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 220, damping: 24),
        0,
        1,
        0,
      ),
    );
    _runCheck();
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  Future<void> _runCheck() async {
    setState(() {
      _phase = _Phase.checking;
      _error = null;
    });
    try {
      final check = await widget.service.check();
      if (!mounted) return;
      setState(() {
        _check = check;
        _phase = check.plan == UpdatePlan.none
            ? _Phase.upToDate
            : _Phase.available;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = e is StateError
            ? e.message
            : (_ar
                ? 'تعذّر التحقق من التحديث. تحقق من الاتصال وحاول مرة أخرى.'
                : 'Could not check for updates. Check your connection and retry.');
      });
    }
  }

  Future<void> _startUpdate() async {
    final check = _check!;
    final manifest = check.manifest!;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = null;
      _usedFullFallback = false;
    });
    void onProgress(double v) {
      if (mounted) setState(() => _progress = v);
    }

    try {
      String apkPath;
      if (check.plan == UpdatePlan.patch) {
        try {
          apkPath = await widget.service.downloadPatchAndRebuild(
            manifest,
            onProgress: onProgress,
          );
        } catch (_) {
          // Any patch failure: automatic fallback to the full APK.
          if (!mounted) return;
          setState(() {
            _usedFullFallback = true;
            _progress = 0;
          });
          apkPath = await widget.service.downloadFullApk(
            manifest,
            onProgress: onProgress,
          );
        }
      } else {
        apkPath = await widget.service.downloadFullApk(
          manifest,
          onProgress: onProgress,
        );
      }
      if (!mounted) return;
      setState(() {
        _apkPath = apkPath;
        _phase = _Phase.ready;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = _ar
            ? 'فشل تنزيل التحديث أو التحقق منه. لم يتغيّر شيء في التطبيق.'
            : 'Update download or verification failed. Nothing changed.';
      });
    }
  }

  Future<void> _install() async {
    if (!await widget.service.canInstall()) {
      await widget.service.openInstallSettings();
      return;
    }
    await widget.service.install(_apkPath!);
  }

  String _mb(int bytes) =>
      '${(bytes / 1000000).toStringAsFixed(1)} ${_ar ? 'ميجا' : 'MB'}';

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
    final surface = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.white.withValues(alpha: 0.72);
    final textColor = dark ? Colors.white : Colors.black;

    return AnimatedBuilder(
      animation: _spring,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 48 * (1 - _spring.value)),
        child: Opacity(opacity: _spring.value.clamp(0, 1), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: Colors.white.withValues(alpha: dark ? 0.16 : 0.5),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _ar ? 'تحديث التطبيق' : 'App update',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ..._body(accent, textColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(Color accent, Color textColor) {
    final manifest = _check?.manifest;
    switch (_phase) {
      case _Phase.checking:
        return [
          _hint(_ar ? 'جارٍ التحقق من وجود تحديث…' : 'Checking for updates…', textColor),
          const SizedBox(height: 16),
          LinearProgressIndicator(color: accent),
        ];
      case _Phase.upToDate:
        return [
          _hint(
            _ar
                ? 'أنت على أحدث نسخة (${_check!.installed.versionName}).'
                : 'You are on the latest version (${_check!.installed.versionName}).',
            textColor,
          ),
          const SizedBox(height: 16),
          _button(_ar ? 'تمام' : 'OK', accent, () => Navigator.of(context).pop()),
        ];
      case _Phase.available:
        final isPatch = _check!.plan == UpdatePlan.patch;
        final saving = isPatch
            ? (100 - manifest!.patchSize! / manifest.apkSize * 100)
                  .toStringAsFixed(0)
            : null;
        return [
          _hint(
            '${_ar ? 'نسخة جديدة ${manifest!.versionName} متاحة' : 'New version ${manifest!.versionName} available'}'
            '${manifest.notesAr == null ? '' : '\n${manifest.notesAr}'}',
            textColor,
          ),
          const SizedBox(height: 12),
          _hint(
            isPatch
                ? (_ar
                    ? 'حجم التحديث ${_mb(manifest.patchSize!)} فقط بدل '
                        '${_mb(manifest.apkSize)} كاملة (توفير $saving٪).'
                    : 'Update size is only ${_mb(manifest.patchSize!)} instead of '
                        '${_mb(manifest.apkSize)} full (saving $saving%).')
                : (_ar
                    ? 'حجم التحديث ${_mb(manifest.apkSize)}.'
                    : 'Update size ${_mb(manifest.apkSize)}.'),
            textColor,
          ),
          const SizedBox(height: 16),
          _button(_ar ? 'نزّل التحديث' : 'Download update', accent, _startUpdate),
          const SizedBox(height: 8),
          _button(
            _ar ? 'لاحقًا' : 'Later',
            accent,
            () => Navigator.of(context).pop(),
            filled: false,
          ),
        ];
      case _Phase.downloading:
      case _Phase.applying:
        return [
          _hint(
            _usedFullFallback
                ? (_ar
                    ? 'تعذّر التحديث الصغير، جارٍ تنزيل النسخة الكاملة…'
                    : 'Small update failed, downloading the full version…')
                : (_ar
                    ? 'جارٍ تنزيل التحديث والتحقق منه…'
                    : 'Downloading and verifying the update…'),
            textColor,
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(value: _progress, color: accent),
          const SizedBox(height: 8),
          _hint('${(_progress * 100).toStringAsFixed(0)}٪', textColor),
        ];
      case _Phase.ready:
        return [
          _hint(
            _ar
                ? 'التحديث جاهز وتم التحقق من سلامته وتوقيعه. '
                    'سيطلب أندرويد تأكيد التثبيت.'
                : 'Update is ready and verified. Android will ask to confirm install.',
            textColor,
          ),
          const SizedBox(height: 16),
          _button(_ar ? 'ثبّت الآن' : 'Install now', accent, _install),
          const SizedBox(height: 8),
          _button(
            _ar ? 'لاحقًا' : 'Later',
            accent,
            () => Navigator.of(context).pop(),
            filled: false,
          ),
        ];
      case _Phase.error:
        return [
          _hint(_error ?? (_ar ? 'حدث خطأ.' : 'Something went wrong.'), textColor),
          const SizedBox(height: 16),
          _button(_ar ? 'حاول مرة أخرى' : 'Try again', accent, _runCheck),
          const SizedBox(height: 8),
          _button(
            _ar ? 'إغلاق' : 'Close',
            accent,
            () => Navigator.of(context).pop(),
            filled: false,
          ),
        ];
    }
  }

  Widget _hint(String text, Color color) =>
      Text(text, style: TextStyle(fontSize: 16, height: 1.5, color: color));

  Widget _button(
    String label,
    Color accent,
    VoidCallback onTap, {
    bool filled = true,
  }) {
    return Pressable(
      onTap: onTap,
      child: GlassPill(
        active: filled,
        tint: accent,
        child: SizedBox(
          height: 50,
          child: Align(
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: filled ? Colors.white : accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
