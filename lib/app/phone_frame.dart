import 'package:flutter/material.dart';

/// Keeps the app phone-sized on wide screens (a desktop browser, a tablet in
/// landscape): the UI is laid out for phones, so stretching it across a
/// 1920 px window spreads cards and chips too thin. Below [breakpoint] the
/// app uses the whole screen as usual.
class PhoneFrame extends StatelessWidget {
  const PhoneFrame({super.key, required this.child});

  final Widget child;

  /// Widest screen that still gets the full-width layout.
  static const breakpoint = 600.0;

  /// Width of the app column on wider screens (a large phone).
  static const phoneWidth = 430.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (media.size.width <= breakpoint) return child;

    final scheme = Theme.of(context).colorScheme;
    final height = media.size.height;
    // Leave a margin around the phone when the window is tall enough.
    final margin = height > 760 ? 16.0 : 0.0;
    final frameHeight = height - margin * 2;
    final radius = BorderRadius.circular(margin > 0 ? 28 : 0);

    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Container(
          width: phoneWidth,
          height: frameHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: radius,
            boxShadow: const [BoxShadow(blurRadius: 32, spreadRadius: -8, color: Color(0x33000000))],
          ),
          // Drawn on top so it doesn't take width from the app inside.
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: scheme.outlineVariant),
          ),
          // Widgets that read the screen size (sheets, dialogs, the map)
          // should see the phone, not the browser window.
          child: MediaQuery(
            data: media.copyWith(size: Size(phoneWidth, frameHeight)),
            child: child,
          ),
        ),
      ),
    );
  }
}
