import 'package:flutter/material.dart';

/// Keeps two equally important actions accessible when width or text scale
/// cannot accommodate both labels on a single line.
class AdaptiveActionPair extends StatelessWidget {
  const AdaptiveActionPair({super.key, required this.first, required this.second});
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    return LayoutBuilder(builder: (context, constraints) {
      if (largeText || constraints.maxWidth < 340) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 8), second],
        );
      }
      return Row(children: [
        Expanded(child: first),
        const SizedBox(width: 10),
        Expanded(child: second),
      ]);
    });
  }
}
