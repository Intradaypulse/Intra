import 'package:flutter/material.dart';

import 'adaptive_action_pair.dart';

/// Keeps status text and file controls within the available width at large
/// text sizes, where intrinsic Material button widths can overflow a Row.
class ToolActionHeader extends StatelessWidget {
  const ToolActionHeader({
    super.key,
    required this.status,
    required this.primary,
    this.secondary,
  });

  final Widget status;
  final Widget primary;
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    final second = secondary;
    return LayoutBuilder(builder: (context, constraints) {
      if (largeText || constraints.maxWidth < 340) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            status,
            const SizedBox(height: 8),
            if (second == null) primary
            else AdaptiveActionPair(first: primary, second: second),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: status),
          const SizedBox(width: 8),
          primary,
          if (second != null) ...[const SizedBox(width: 8), second],
        ],
      );
    });
  }
}
