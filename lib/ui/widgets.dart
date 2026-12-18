import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/network_limits.dart';
import '../sources/source.dart';

/// لون التمييز الحالي — يختاره المستخدم من الإعدادات (الافتراضي أزرق هادئ).
Color calmBlue = const Color(0xFF0A84FF);
Color calmBlueLight = const Color(0xFF007AFF);

const accentPalette = <(String, Color, Color)>[
  ('أزرق هادئ', Color(0xFF0A84FF), Color(0xFF007AFF)),
  ('سماوي', Color(0xFF32ADE6), Color(0xFF0091D9)),
  ('أخضر', Color(0xFF30D158), Color(0xFF1FA84A)),
  ('برتقالي', Color(0xFFFF9F0A), Color(0xFFF08A00)),
  ('وردي', Color(0xFFFF375F), Color(0xFFE0234E)),
  ('بنفسجي', Color(0xFFBF5AF2), Color(0xFF9D3FD1)),
];

const accentNamesEn = ['Calm blue', 'Sky', 'Green', 'Orange', 'Pink', 'Purple'];

String accentName(int index, bool ar) => ar
    ? accentPalette[index.clamp(0, accentPalette.length - 1)].$1
    : accentNamesEn[index.clamp(0, accentNamesEn.length - 1)];

void applyAccent(int index) {
  final entry = accentPalette[index.clamp(0, accentPalette.length - 1)];
  calmBlue = entry.$2;
  calmBlueLight = entry.$3;
}

/// سطح زجاجي: ضبابية خلفية + صبغة + حد شعري + إبراز علوي.
/// بديل معتم عند تقليل الشفافية.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  const Glass({super.key, required this.child, this.radius = 28, this.padding});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduce = MediaQuery.of(context).disableAnimations;
    final tint = dark
        ? Colors.white.withValues(alpha: reduce ? 0.14 : 0.10)
        : Colors.white.withValues(alpha: reduce ? 0.92 : 0.68);
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.16 : 0.82),
            tint,
            calmBlue.withValues(alpha: dark ? 0.07 : 0.10),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.16 : 0.55),
          width: 0.7,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.35 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
    if (reduce) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: content,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: content,
      ),
    );
  }
}

/// كبسولة/دائرة زجاجية موحدة (v1.3.7): نفس عائلة كبسولة الشريط
/// السفلي — تدرج زجاجي شفاف، حد لامع، إبراز علوي، ضبابية خلفية،
/// وبديل معتم عند تقليل الحركة/الشفافية. active = صبغة أقوى.
class GlassPill extends StatelessWidget {
  final Widget child;
  final bool active;
  final Color? tint;
  final EdgeInsetsGeometry? padding;
  final double radius;
  const GlassPill({
    super.key,
    required this.child,
    this.active = false,
    this.tint,
    this.padding,
    this.radius = 999,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduce = MediaQuery.of(context).disableAnimations;
    final base = tint ?? calmBlue;
    final colors = active
        ? [
            Color.lerp(
              base,
              Colors.white,
              0.28,
            )!.withValues(alpha: reduce ? 1 : 0.92),
            base.withValues(alpha: reduce ? 1 : 0.82),
            Color.lerp(
              base,
              Colors.black,
              0.18,
            )!.withValues(alpha: reduce ? 1 : 0.88),
          ]
        : [
            Colors.white.withValues(alpha: dark ? 0.20 : 0.80),
            base.withValues(alpha: dark ? 0.16 : 0.14),
            Colors.white.withValues(alpha: dark ? 0.06 : 0.45),
          ];
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.42 : 0.85),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: base.withValues(alpha: active ? 0.35 : 0.16),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            top: 2,
            left: 12,
            right: 12,
            height: 10,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: dark ? 0.32 : 0.60),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
    if (reduce) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: content,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: content,
      ),
    );
  }
}

/// شريط تنقل سفلي زجاجي عائم بمؤشر كبسولة زجاجية (تأثير فيديو
/// أحمد، v1.3.6): الكبسولة تتزحلق بين التبويبات بنابض فيزيائي
/// (SpringSimulation) وتتمدد أفقيًا وتنكمش عموديًا مطاطيًا بقدر
/// سرعتها اللحظية ثم تستقر، بضبابية خلفية وحد لامع وإبراز علوي.
/// بديل عدم الضبابية/تقليل الحركة: كبسولة ثابتة معتمة بلا نابض.
class GlassBottomBar extends StatefulWidget {
  final int index;
  final List<IconData> icons;
  final List<String> titles;
  final ValueChanged<int> onTap;
  const GlassBottomBar({
    super.key,
    required this.index,
    required this.icons,
    required this.titles,
    required this.onTap,
  });

  @override
  State<GlassBottomBar> createState() => _GlassBottomBarState();
}

class _GlassBottomBarState extends State<GlassBottomBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this)
    ..value = widget.index.toDouble();

  @override
  void didUpdateWidget(GlassBottomBar old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = widget.index.toDouble();
      return;
    }
    // نابض آيفون: صلابة عالية وتخميد ناقص قليلًا لتجاوز مطاطي خفيف.
    _c.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 260, damping: 24),
        _c.value,
        widget.index.toDouble(),
        _c.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduce = MediaQuery.of(context).disableAnimations;
    final inactive = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.55);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Glass(
      radius: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = widget.icons.length;
          final itemWidth = constraints.maxWidth / count;
          return AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final pos = _c.value.clamp(0.0, count - 1.0);
              // التمدد المطاطي من سرعة النابض اللحظية (تبويبات/ثانية).
              final stretch = reduce
                  ? 0.0
                  : (_c.velocity.abs() * 0.055).clamp(0.0, 0.34);
              final capsuleW = itemWidth * (1 + stretch);
              final capsuleH = 1 - stretch * 0.45;
              final start = itemWidth * pos - (capsuleW - itemWidth) / 2;
              final capsule = Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: dark ? 0.30 : 0.75),
                      calmBlue.withValues(alpha: dark ? 0.28 : 0.20),
                      Colors.white.withValues(alpha: dark ? 0.10 : 0.35),
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: dark ? 0.45 : 0.9),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: calmBlue.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.3 : 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    // إبراز لامع علوي كزجاج حقيقي.
                    Positioned(
                      top: 2,
                      left: 10,
                      right: 10,
                      height: 12,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: LinearGradient(
                            colors: [
                              Colors.white.withValues(alpha: 0.0),
                              Colors.white.withValues(
                                alpha: dark ? 0.35 : 0.65,
                              ),
                              Colors.white.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
              return Stack(
                children: [
                  Positioned(
                    left: rtl ? null : start,
                    right: rtl ? start : null,
                    top: 0,
                    bottom: 0,
                    width: capsuleW,
                    child: Transform.scale(
                      scaleY: capsuleH,
                      child: reduce
                          ? capsule
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: BackdropFilter(
                                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                                child: capsule,
                              ),
                            ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: Pressable(
                            onTap: () => widget.onTap(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    widget.icons[i],
                                    size: 24,
                                    color: widget.index == i
                                        ? calmBlue
                                        : inactive,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    widget.titles[i],
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: widget.index == i
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: widget.index == i
                                          ? calmBlue
                                          : inactive,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// تفاعل الضغط الموحد (v1.3.7): عند الضغط ينكمش العنصر، وعند
/// الإفلات يتوسع مجددًا بارتداد نابضي (SpringSimulation بتخميد
/// ناقص يتجاوز الحجم الطبيعي قليلًا ثم يستقر)، بدون Ripple.
/// تقليل الحركة: بلا انكماش ولا ارتداد. الضغطة المطولة تبقى.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
  });
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this)
    ..value = 1.0;

  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.of(context).disableAnimations;
  }

  void _shrink() {
    if (_reduce) return;
    _c.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 460, damping: 30),
        _c.value,
        0.93,
        _c.velocity,
      ),
    );
  }

  void _bounce() {
    if (_reduce) {
      _c.value = 1.0;
      return;
    }
    // تخميد ناقص = ارتداد يتجاوز 1 ثم يستقر (bounce).
    _c.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 340, damping: 13),
        _c.value,
        1.0,
        _c.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Listener للانكماش الفوري دون انتظار حسم إيماءة الضغطة المطولة.
    return Listener(
      onPointerDown: (_) => _shrink(),
      onPointerUp: (_) => _bounce(),
      onPointerCancel: (_) => _bounce(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => Transform.scale(scale: _c.value, child: child),
          child: widget.child,
        ),
      ),
    );
  }
}

/// دخول بطاقات متدرج (stagger) بانزلاق + تلاشي بنابض.
class StaggerIn extends StatefulWidget {
  final int index;
  final Widget child;
  const StaggerIn({super.key, required this.index, required this.child});
  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  @override
  void initState() {
    super.initState();
    final delay = Duration(milliseconds: (widget.index % 12) * 45);
    Future.delayed(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    final curve = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}

class CoverImage extends StatelessWidget {
  final String? url;
  final String? referer;
  final double? width;
  const CoverImage({super.key, this.url, this.referer, this.width});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final placeholder = Container(
      color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFE9EDF3),
      alignment: Alignment.center,
      child: Icon(
        Icons.menu_book_rounded,
        color: calmBlue.withValues(alpha: 0.55),
        size: 34,
      ),
    );
    if (url == null || url!.isEmpty) return placeholder;
    if (!url!.startsWith('http')) {
      return Image.file(
        File(url!),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    final dpr = MediaQuery.of(context).devicePixelRatio;
    return CachedNetworkImage(
      imageUrl: url!,
      cacheManager: MangaHubCacheManager(),
      httpHeaders: {
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131 Mobile Safari/537.36',
        'Referer': ?referer,
      },
      memCacheWidth: width == null ? 480 : (width! * dpr).round(),
      fit: BoxFit.cover,
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
    );
  }
}

class MangaCard extends StatelessWidget {
  final MangaItem item;
  final VoidCallback onTap;
  final String? badge;
  final double? progress; // 0..1
  const MangaCard({
    super.key,
    required this.item,
    required this.onTap,
    this.badge,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverImage(url: item.coverUrl, referer: item.url),
                  if (badge != null)
                    PositionedDirectional(
                      top: 8,
                      start: 8,
                      child: GlassPill(
                        active: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          badge!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (progress != null)
                    PositionedDirectional(
                      start: 0,
                      end: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress!.clamp(0, 1),
                        minHeight: 4,
                        backgroundColor: Colors.black38,
                        valueColor: AlwaysStoppedAnimation(calmBlue),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: dark ? Colors.white : const Color(0xFF111318),
            ),
          ),
          if (item.latestChapter != null && item.latestChapter!.isNotEmpty)
            Text(
              item.latestChapter!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: dark ? Colors.white60 : Colors.black54,
              ),
            ),
        ],
      ),
    );
  }
}

/// خلفية توهّج زرقاء هادئة خلف الزجاج.
class GlowBackground extends StatelessWidget {
  final Widget child;
  const GlowBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(-0.7, -1.0),
          radius: 1.6,
          colors: dark
              ? [const Color(0xFF0B2A4A), const Color(0xFF05070C)]
              : [const Color(0xFFDCEEFF), const Color(0xFFF2F2F7)],
        ),
      ),
      child: child,
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String text;
  const EmptyState({super.key, required this.icon, required this.text});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: calmBlue.withValues(alpha: 0.6)),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// أيقونة المصدر الحقيقية (favicon الموقع) مع بديل حرفي ملوّن عند الفشل.
class SourceIcon extends StatelessWidget {
  final SourceConfig config;
  final double size;
  const SourceIcon({super.key, required this.config, this.size = 54});

  static const _palette = [
    Color(0xFF0A84FF),
    Color(0xFF64D2FF),
    Color(0xFF30D158),
    Color(0xFFFF9F0A),
    Color(0xFFFF453A),
    Color(0xFFBF5AF2),
    Color(0xFFFF375F),
    Color(0xFF5E5CE6),
    Color(0xFFAC8E68),
    Color(0xFFFFD60A),
  ];

  @override
  Widget build(BuildContext context) {
    final baseUri = Uri.parse(config.baseUrl);
    final color = _palette[config.id.hashCode.abs() % _palette.length];
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, color.withValues(alpha: 0.55)],
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      alignment: Alignment.center,
      child: Text(
        config.name.characters.first,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: CachedNetworkImage(
        imageUrl:
            // أيقونة الموقع مباشرة من نطاقه — لا خدمة وسيطة (Google)
            // تعرف مصادرك.
            config.iconUrl ?? '${baseUri.scheme}://${baseUri.host}/favicon.ico',
        cacheManager: MangaHubCacheManager(),
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}

/// إعداد مصدر بالمعرف من مصادر المستخدم.
SourceConfig? sourceConfigById(List<SourceConfig> sources, String id) {
  for (final c in sources) {
    if (c.id == id) return c;
  }
  return null;
}
