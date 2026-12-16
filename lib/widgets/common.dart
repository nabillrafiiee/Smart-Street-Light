import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Flat surface with a hairline border. The only container style in the app.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.borderColor});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor ?? Palette.line),
      ),
      child: child,
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 28, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(title, style: Txt.title(size: 15)),
          const Spacer(),
          if (trailing != null) Text(trailing!, style: Txt.label(color: Palette.textFaint)),
        ],
      ),
    );
  }
}

/// A value with its unit set smaller, e.g. "12.4 mW".
class Readout extends StatelessWidget {
  const Readout(this.value, this.unit, {super.key, this.size = 22, this.color = Palette.text});

  final String value;
  final String unit;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: value, style: Txt.readout(size, color: color)),
        if (unit.isNotEmpty)
          TextSpan(text: unit == '%' ? unit : ' $unit', style: Txt.readout(unit == '%' ? size * 0.5 : size * 0.55, color: Palette.textMuted, weight: FontWeight.w400)),
      ]),
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
    );
  }
}

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// Rebuilds every second, for "updated 4 s ago" style text.
class EverySecond extends StatefulWidget {
  const EverySecond({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<EverySecond> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, DateTime.now());
}

/// Full-screen message for empty, error and setup states.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.title, required this.body, this.icon, this.action});

  final String title;
  final String body;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null) ...[
                Icon(icon, color: Palette.textFaint, size: 28),
                const SizedBox(height: 16),
              ],
              Text(title, style: Txt.title()),
              const SizedBox(height: 8),
              Text(body, style: Txt.body(color: Palette.textMuted)),
              if (action != null) ...[const SizedBox(height: 20), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps content readable on tablets and desktop.
class ContentWidth extends StatelessWidget {
  const ContentWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: child),
      );
}

/// Marks demo data so it is never mistaken for measurements.
class SimulatedTag extends StatelessWidget {
  const SimulatedTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Palette.textFaint),
      ),
      child: Text('Simulated data', style: Txt.label(color: Palette.textMuted).copyWith(fontSize: 11)),
    );
  }
}
