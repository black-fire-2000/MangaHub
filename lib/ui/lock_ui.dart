import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
import '../data/app_lock.dart';
import '../data/services.dart';
import 'widgets.dart';

/// لوحة أرقام PIN بهوية MangaHub.
class PinPad extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  final int length;
  const PinPad(
      {super.key,
      required this.value,
      required this.onChanged,
      this.length = AppLockService.maxPinLength});

  @override
  Widget build(BuildContext context) {
    Widget key(String label, VoidCallback onTap, {IconData? icon}) {
      return Pressable(
        onTap: onTap,
        child: Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: calmBlue.withValues(alpha: 0.10),
            shape: BoxShape.circle,
          ),
          child: icon != null
              ? Icon(icon, size: 28, color: calmBlue)
              : Text(label,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w700)),
        ),
      );
    }

    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < length; i++)
            Container(
              width: 16,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < value.length
                    ? calmBlue
                    : calmBlue.withValues(alpha: 0.20),
              ),
            ),
        ],
      ),
      const SizedBox(height: 28),
      for (final row in const [
        ['1', '2', '3'],
        ['4', '5', '6'],
        ['7', '8', '9'],
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final d in row) ...[
                key(d, () {
                  if (value.length < length) onChanged(value + d);
                }),
                const SizedBox(width: 22),
              ],
            ]..removeLast(),
          ),
        ),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const SizedBox(width: 72),
        const SizedBox(width: 22),
        key('0', () {
          if (value.length < length) onChanged('${value}0');
        }),
        const SizedBox(width: 22),
        key('', () {
          if (value.isNotEmpty) {
            onChanged(value.substring(0, value.length - 1));
          }
        }, icon: Icons.backspace_outlined),
      ]),
    ]);
  }
}

/// شاشة إدخال PIN كاملة: عنوان، لوحة، وزر نسيان اختياري.
/// [onComplete] ترجع true عند قبول الرقم.
class PinEntryView extends ConsumerStatefulWidget {
  final String title;
  final String? subtitle;
  final Future<bool> Function(String pin) onComplete;
  final VoidCallback? onForgot;
  final String? forgotLabel;
  /// وضع الإعداد: 4-8 أرقام بزر تأكيد صريح وتشجيع للأطول.
  final bool setupMode;
  /// طول متوقع معروف (تأكيد PIN جديد) للإرسال التلقائي.
  final int? expectedLength;
  const PinEntryView({
    super.key,
    required this.title,
    this.subtitle,
    required this.onComplete,
    this.onForgot,
    this.forgotLabel,
    this.setupMode = false,
    this.expectedLength,
  });

  @override
  ConsumerState<PinEntryView> createState() => _PinEntryViewState();
}

class _PinEntryViewState extends ConsumerState<PinEntryView> {
  String _pin = '';
  String? _error;
  bool _busy = false;
  int? _expected;

  @override
  void initState() {
    super.initState();
    _expected = widget.expectedLength;
    if (_expected == null && !widget.setupMode) {
      // طول PIN الحالي (القديم 4) للإرسال التلقائي عند اكتماله.
      AppLockService.pinLength().then((len) {
        if (mounted) setState(() => _expected = len);
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || !AppLockService.isValidPinFormat(_pin)) return;
    _busy = true;
    final ok = await widget.onComplete(_pin);
    _busy = false;
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _pin = '';
        _error = ref.read(settingsProvider).arabic
            ? 'الرقم غير صحيح، حاول تاني'
            : 'Incorrect PIN, try again';
      });
    }
  }

  Future<void> _changed(String v) async {
    setState(() {
      _pin = v;
      _error = null;
    });
    if (!widget.setupMode &&
        _expected != null &&
        v.length == _expected) {
      await _submit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = ref.watch(settingsProvider).arabic;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.lock_rounded, size: 44, color: calmBlue),
      const SizedBox(height: 16),
      Text(widget.title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      if (widget.subtitle != null) ...[
        const SizedBox(height: 8),
        Text(widget.subtitle!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade500, height: 1.5)),
      ],
      const SizedBox(height: 28),
      PinPad(value: _pin, onChanged: _changed),
      if (widget.setupMode) ...[
        const SizedBox(height: 14),
        Text(
            _pin.length < AppLockService.minPinLength
                ? (ar
                    ? 'من 4 إلى 8 أرقام — الأطول أقوى، جرّب 6 أو أكثر'
                    : '4 to 8 digits — longer is stronger, try 6 or more')
                : _pin.length < 6
                    ? (ar
                        ? 'مقبول، لكن 6 أرقام أو أكثر أقوى بكثير'
                        : 'Acceptable, but 6+ digits is much stronger')
                    : (ar
                        ? 'طول ممتاز — هذا أصعب في التخمين'
                        : 'Great length — much harder to guess'),
            textAlign: TextAlign.center,
            style: TextStyle(
                color: _pin.length >= 6
                    ? calmBlue
                    : Colors.grey.shade500,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: AppLockService.isValidPinFormat(_pin) && !_busy
              ? _submit
              : null,
          child: Text(ar ? 'متابعة' : 'Continue'),
        ),
      ],
      const SizedBox(height: 18),
      if (_error != null)
        Text(_error!,
            style: const TextStyle(
                color: Colors.redAccent, fontWeight: FontWeight.w600))
      else
        const SizedBox(height: 20),
      if (widget.onForgot != null)
        TextButton(
          onPressed: widget.onForgot,
          child: Text(widget.forgotLabel ??
              (ar ? 'نسيت الرقم السري؟' : 'Forgot your PIN?')),
        ),
    ]);
  }
}

Future<void> _showRecoveryCode(BuildContext context, String code, bool ar) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(ar ? 'كود الاسترجاع' : 'Recovery code'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
            ar
                ? 'احفظ هذا الكود في مكان آمن خارج الهاتف. به تستعيد الدخول لو نسيت الرقم السري، دون فقدان أي بيانات. لن يظهر مرة أخرى.'
                : 'Keep this code somewhere safe outside the phone. It restores access if you forget the PIN, without losing data. It will not be shown again.',
            style: const TextStyle(height: 1.6)),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: calmBlue.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: SelectableText(code,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2)),
        ),
      ]),
      actions: [
        TextButton(
          onPressed: () =>
              SystemBridge.shareText(code, subject: 'MangaHub recovery'),
          child: Text(ar ? 'مشاركة/حفظ' : 'Share/save'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ar ? 'حفظته' : 'Saved it'),
        ),
      ],
    ),
  );
}

/// إعداد PIN جديد (إدخال + تأكيد) وتفعيل القفل وعرض كود الاسترجاع.
Future<bool> showPinSetup(BuildContext context, WidgetRef ref) async {
  final ar = ref.read(settingsProvider).arabic;
  String? first;
  final pin = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        content: PinEntryView(
          key: ValueKey(first == null),
          title: first == null
              ? (ar ? 'اختر رقمًا سريًا' : 'Choose a PIN')
              : (ar ? 'أكّد الرقم السري' : 'Confirm the PIN'),
          setupMode: first == null,
          expectedLength: first?.length,
          subtitle: ar
              ? 'من 4 إلى 8 أرقام تقفل التطبيق والمكتبة المخفية — الأطول أقوى'
              : '4 to 8 digits lock the app and the hidden library — longer is stronger',
          onComplete: (v) async {
            if (first == null) {
              first = v;
              setLocal(() {});
              return true;
            }
            if (v == first) {
              Navigator.pop(ctx, v);
              return true;
            }
            first = null;
            setLocal(() {});
            return false;
          },
        ),
      ),
    ),
  );
  if (pin == null || !context.mounted) return false;
  final code = await AppLockService.setPin(pin);
  ref
      .read(settingsProvider.notifier)
      .update((st) => st.copyWith(appLockEnabled: true));
  if (context.mounted) await _showRecoveryCode(context, code, ar);
  return true;
}

/// استرجاع بكود الاسترجاع ثم PIN جديد، دون فقدان البيانات.
Future<bool> showPinRecovery(BuildContext context, WidgetRef ref) async {
  final ar = ref.read(settingsProvider).arabic;
  final controller = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ar ? 'استرجاع الدخول' : 'Recover access'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
            ar
                ? 'أدخل كود الاسترجاع الذي حفظته عند إعداد القفل. بياناتك ومكتبتك لن تُمس.'
                : 'Enter the recovery code you saved when setting up the lock. Your data stays untouched.',
            style: const TextStyle(height: 1.6)),
        const SizedBox(height: 16),
        TextField(
          controller: controller,
          textAlign: TextAlign.center,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
              hintText: 'XXXX-XXXX-XXXX', border: OutlineInputBorder()),
        ),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'إلغاء' : 'Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(ar ? 'تحقق' : 'Verify')),
      ],
    ),
  );
  if (code == null || code.isEmpty || !context.mounted) return false;
  if (!await AppLockService.verifyRecoveryCode(code)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ar
              ? 'كود الاسترجاع غير صحيح'
              : 'Recovery code is incorrect')));
    }
    return false;
  }
  if (!context.mounted) return false;
  // PIN جديد بعد كود صحيح؛ يُولَّد كود استرجاع جديد.
  String? first;
  final pin = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        content: PinEntryView(
          key: ValueKey(first == null),
          setupMode: first == null,
          expectedLength: first?.length,
          title: first == null
              ? (ar ? 'رقم سري جديد' : 'New PIN')
              : (ar ? 'أكّد الرقم الجديد' : 'Confirm the new PIN'),
          onComplete: (v) async {
            if (first == null) {
              first = v;
              setLocal(() {});
              return true;
            }
            if (v == first) {
              Navigator.pop(ctx, v);
              return true;
            }
            first = null;
            setLocal(() {});
            return false;
          },
        ),
      ),
    ),
  );
  if (pin == null || !context.mounted) return false;
  final newCode = await AppLockService.resetPinWithRecovery(code, pin);
  ref
      .read(settingsProvider.notifier)
      .update((st) => st.copyWith(appLockEnabled: true));
  if (context.mounted) await _showRecoveryCode(context, newCode, ar);
  return true;
}

/// تحقق هوية المستخدم: بصمة إن فعّلها ومتاحة، وإلا PIN.
/// إن لم يُعدّ PIN بعد، يُعرض إعداده أولًا.
Future<bool> authenticateUser(BuildContext context, WidgetRef ref,
    {String? title}) async {
  final settings = ref.read(settingsProvider);
  final ar = settings.arabic;
  if (!await AppLockService.hasPin()) {
    if (!context.mounted) return false;
    return showPinSetup(context, ref);
  }
  if (settings.lockUseBiometric &&
      await SystemBridge.biometricAvailable()) {
    final ok = await SystemBridge.authenticateBiometric(
        title ?? (ar ? 'افتح MangaHub' : 'Unlock MangaHub'));
    if (ok) return true;
    if (!context.mounted) return false;
  }
  if (!context.mounted) return false;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: PinEntryView(
        title: title ?? (ar ? 'أدخل الرقم السري' : 'Enter your PIN'),
        onComplete: (v) async {
          final ok = await AppLockService.verifyPin(v);
          if (ok && ctx.mounted) Navigator.pop(ctx, true);
          return ok;
        },
        onForgot: () async {
          Navigator.pop(ctx, false);
          if (context.mounted) await showPinRecovery(context, ref);
        },
        forgotLabel: ar ? 'نسيت الرقم السري؟' : 'Forgot PIN?',
      ),
    ),
  );
  return result ?? false;
}

/// بوابة قفل التطبيق: تقفل عند الفتح وبعد الخروج بالمدة المختارة.
class LockGate extends ConsumerStatefulWidget {
  final Widget child;
  const LockGate({super.key, required this.child});
  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate>
    with WidgetsBindingObserver {
  bool _locked = false;
  bool _checkedInitial = false;
  bool _initialResolved = false;
  DateTime? _leftAt;
  bool _authenticating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = ref.read(settingsProvider);
    if (!settings.appLockEnabled) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      if (_authenticating || _locked) {
        _leftAt = null;
        return;
      }
      final left = _leftAt;
      _leftAt = null;
      if (left == null) return;
      final elapsed = DateTime.now().difference(left);
      if (elapsed >= Duration(minutes: settings.lockTimeoutMinutes)) {
        setState(() => _locked = true);
        _tryBiometric();
      }
    }
  }

  Future<void> _tryBiometric() async {
    final settings = ref.read(settingsProvider);
    if (!settings.lockUseBiometric || _authenticating) return;
    if (!await SystemBridge.biometricAvailable()) return;
    _authenticating = true;
    final ok = await SystemBridge.authenticateBiometric(
        settings.arabic ? 'افتح MangaHub' : 'Unlock MangaHub');
    _authenticating = false;
    if (ok && mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    if (!_checkedInitial && settings.loaded) {
      _checkedInitial = true;
      if (settings.appLockEnabled) {
        AppLockService.hasPin().then((has) {
          if (!mounted) return;
          setState(() {
            _locked = has;
            _initialResolved = true;
          });
          if (has) _tryBiometric();
        });
      } else {
        _initialResolved = true;
      }
    }
    if (!_initialResolved) {
      // لا تومض المكتبة قبل معرفة حالة القفل.
      return Scaffold(
        body: GlowBackground(
          child: Center(
            child: CircularProgressIndicator(color: calmBlue),
          ),
        ),
      );
    }
    if (!_locked) return widget.child;
    final ar = settings.arabic;
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(ar ? 'MangaHub' : 'MangaHub',
                    style: const TextStyle(
                        fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(height: 36),
                PinEntryView(
                  title: ar ? 'التطبيق مقفل' : 'App locked',
                  subtitle: ar
                      ? 'أدخل الرقم السري أو استخدم بصمتك'
                      : 'Enter your PIN or use your fingerprint',
                  onComplete: (v) async {
                    final ok = await AppLockService.verifyPin(v);
                    if (ok && mounted) setState(() => _locked = false);
                    return ok;
                  },
                  onForgot: () async {
                    final ok = await showPinRecovery(context, ref);
                    if (ok && mounted) setState(() => _locked = false);
                  },
                  forgotLabel: ar ? 'نسيت الرقم السري؟' : 'Forgot PIN?',
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _tryBiometric,
                  icon: const Icon(Icons.fingerprint_rounded),
                  label: Text(ar ? 'فتح بالبصمة' : 'Unlock with fingerprint'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
