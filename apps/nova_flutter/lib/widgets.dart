import 'package:flutter/material.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';

class NovaLogo extends StatelessWidget {
  final double size;
  const NovaLogo({super.key, this.size = 72});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: NovaColors.brandGradient,
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: [
          BoxShadow(color: NovaColors.violet.withValues(alpha: 0.45), blurRadius: size * 0.35, offset: Offset(0, size * 0.12)),
        ],
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(
            'N',
            style: TextStyle(fontSize: size * 0.52, fontWeight: FontWeight.w900, color: Colors.white, height: 1),
          ),
          Positioned(
            right: size * 0.16,
            top: size * 0.18,
            child: Container(
              width: size * 0.14,
              height: size * 0.14,
              decoration: const BoxDecoration(color: NovaColors.cyan, shape: BoxShape.circle),
            ),
          ),
        ],
      ),
    );
  }
}

class AuthBackground extends StatelessWidget {
  final Widget child;
  const AuthBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF050817), NovaColors.navySoft, Color(0xFF1A1650)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -120,
            right: -80,
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [NovaColors.violet.withValues(alpha: 0.35), Colors.transparent]),
              ),
            ),
          ),
          Positioned(
            bottom: -140,
            left: -90,
            child: Container(
              width: 360,
              height: 360,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [NovaColors.cyan.withValues(alpha: 0.18), Colors.transparent]),
              ),
            ),
          ),
          child: SafeArea(child: child),
        ],
      ),
    );
  }
}

class NovaAvatar extends StatelessWidget {
  final String name;
  final String? imageUrl;
  final double size;
  final bool? online;
  const NovaAvatar({super.key, required this.name, this.imageUrl, this.size = 48, this.online});

  @override
  Widget build(BuildContext context) {
    final hue = (name.hashCode.abs() % 360).toDouble();
    final gradient = LinearGradient(
      colors: [HSVColor.fromAHSV(1, (260 + hue * 0.25) % 360, 0.65, 0.9).toColor(), HSVColor.fromAHSV(1, (220 + hue * 0.25) % 360, 0.7, 0.75).toColor()],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );
    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(gradient: gradient, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        avatarInitials(name),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.36),
      ),
    );
    final withOnline = online == null
        ? avatar
        : Stack(
            clipBehavior: Clip.none,
            children: [
              avatar,
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: size * 0.28,
                  height: size * 0.28,
                  decoration: BoxDecoration(
                    color: online! ? NovaColors.success : Colors.grey,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                  ),
                ),
              ),
            ],
          );
    return withOnline;
  }
}

class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  const GradientButton({super.key, required this.label, this.onPressed, this.busy = false});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null || busy ? 0.6 : 1,
      child: Container(
        height: 54,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: NovaColors.brandGradient,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: NovaColors.violet.withValues(alpha: 0.35), blurRadius: 20, offset: const Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onPressed == null || busy ? null : onPressed,
            child: Center(
              child: busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : Text(label, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }
}

class GradientText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  const GradientText(this.text, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (bounds) => NovaColors.accentGradient.createShader(bounds),
      child: Text(text, style: (style ?? const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)).copyWith(color: Colors.white)),
    );
  }
}

class SectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const SectionCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? NovaColors.surfaceDark : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04)),
      ),
      padding: padding,
      child: child,
    );
  }
}

String errorText(Object error, NovaStrings s) {
  if (error is ApiException) {
    if (error.isNetwork) return s.call('networkError');
    return error.message;
  }
  return s.call('error');
}

void showSnack(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  const EmptyState({super.key, required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [NovaColors.violet.withValues(alpha: 0.2), NovaColors.cyan.withValues(alpha: 0.12)]),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 40, color: NovaColors.violet),
          ),
          const SizedBox(height: 16),
          Text(title, style: TextStyle(color: muted, fontSize: 15)),
        ],
      ),
    );
  }
}

class UserTile extends StatelessWidget {
  final User user;
  final VoidCallback? onTap;
  final Widget? trailing;
  final String? subtitle;
  const UserTile({super.key, required this.user, this.onTap, this.trailing, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: NovaAvatar(name: user.displayName, size: 46, online: user.online),
      title: Text(user.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle ?? '@${user.username}'),
      trailing: trailing ?? const Icon(Icons.chevron_right),
    );
  }
}
