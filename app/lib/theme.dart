import 'package:flutter/material.dart';

class AppColors {
  static const bgTop = Color(0xFF1B0F3B);
  static const bgBottom = Color(0xFF0B0620);
  static const gold = Color(0xFFFFC94A);
  static const goldDark = Color(0xFFE09A1B);
  static const accent = Color(0xFF7C4DFF);
  static const green = Color(0xFF2ECC71);
  static const red = Color(0xFFE74C3C);
  static const card = Color(0xFF2A1A5E);
  static const text = Colors.white;
  static const muted = Color(0xFFB9AEDB);
}

const appGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [AppColors.bgTop, AppColors.bgBottom],
);

ThemeData buildTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bgBottom,
    colorScheme: base.colorScheme.copyWith(primary: AppColors.gold, secondary: AppColors.accent),
    textTheme: base.textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withOpacity(0.08),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.gold, width: 1.6),
      ),
    ),
  );
}

/// Glossy gold / colored game button.
class GameButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final List<Color> colors;
  final bool loading;
  final double height;
  const GameButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.colors = const [AppColors.gold, AppColors.goldDark],
    this.loading = false,
    this.height = 58,
  });

  @override
  State<GameButton> createState() => _GameButtonState();
}

class _GameButtonState extends State<GameButton> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null && !widget.loading;
    return GestureDetector(
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapCancel: () => setState(() => _down = false),
      onTapUp: enabled
          ? (_) {
              setState(() => _down = false);
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? 0.95 : 1,
        duration: const Duration(milliseconds: 90),
        child: Opacity(
          opacity: enabled || widget.loading ? 1 : 0.5,
          child: Container(
            height: widget.height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: widget.colors),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withOpacity(0.35), width: 1.5),
              boxShadow: [
                BoxShadow(color: widget.colors.last.withOpacity(0.5), blurRadius: 16, offset: const Offset(0, 6)),
              ],
            ),
            child: widget.loading
                ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon != null) ...[
                        Icon(widget.icon, color: Colors.white, size: 26),
                        const SizedBox(width: 10),
                      ],
                      Text(
                        widget.label,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1,
                          color: Colors.white,
                          shadows: [Shadow(color: Colors.black38, offset: Offset(0, 2), blurRadius: 3)],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
