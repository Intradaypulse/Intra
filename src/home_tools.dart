import 'package:flutter/material.dart';

/// Responsive, content-sized cards: no fixed grid aspect ratio or clipped
/// labels, with fewer columns on narrow screens and at large font sizes.
class ResponsiveToolGrid extends StatelessWidget {
  const ResponsiveToolGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      const spacing = 12.0;
      final width = constraints.maxWidth;
      final largeText = MediaQuery.textScalerOf(context).scale(16) > 21;
      final minCardWidth = largeText ? 250.0 : 140.0;
      final columns = ((width + spacing) / (minCardWidth + spacing))
          .floor().clamp(1, 4).toInt();
      final cardWidth = (width - (columns - 1) * spacing) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          for (final child in children)
            SizedBox(width: cardWidth, child: child),
        ],
      );
    });
  }
}

class HomeToolCard extends StatelessWidget {
  const HomeToolCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = onTap == null
        ? colors.onSurface.withValues(alpha: 0.38)
        : colors.onSurface;
    final borderRadius = BorderRadius.circular(20);
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
        color: colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: borderRadius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 120),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 28,
                    color: onTap == null ? foreground : colors.primary),
                  const SizedBox(height: 10),
                  Text(title, style: theme.textTheme.titleSmall?.copyWith(
                    color: foreground, fontWeight: FontWeight.w700,
                  )),
                  const SizedBox(height: 4),
                  Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(
                    color: onTap == null ? foreground : colors.onSurfaceVariant,
                  )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
