import 'package:flutter/widgets.dart';

import 'model.dart';

/// Draws one in-app message in its layout. Built only from the widgets library, so it works under
/// MaterialApp, CupertinoApp or a bare WidgetsApp.
class InAppMessageView extends StatelessWidget {
  const InAppMessageView({
    super.key,
    required this.message,
    required this.image,
    required this.onClick,
    required this.onDismiss,
  });

  final InAppMessage message;

  /// The preloaded image, or null when the message has none or it failed to load.
  final ImageProvider? image;
  final void Function(String clickId, InAppAction action) onClick;
  final VoidCallback onDismiss;

  static const closeLabel = 'Close';
  static const dismissLabel = 'Dismiss message';

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final style = message.style.forBrightness(dark: dark);
    final content = _Content(
      message: message,
      style: style,
      image: image,
      onClick: onClick,
      banner: _isBanner,
    );
    return DefaultTextStyle(
      style: TextStyle(color: Color(style.textColor), fontSize: 15),
      child: switch (message.layout) {
        InAppLayout.modal => _modal(context, style, content),
        InAppLayout.fullScreen => _fullScreen(style, content),
        InAppLayout.topBanner => _banner(style, content, top: true),
        InAppLayout.bottomBanner => _banner(style, content, top: false),
      },
    );
  }

  bool get _isBanner =>
      message.layout == InAppLayout.topBanner ||
      message.layout == InAppLayout.bottomBanner;

  Widget _modal(BuildContext context, InAppStyle style, Widget content) {
    final size = MediaQuery.sizeOf(context);
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            label: dismissLabel,
            button: true,
            child: GestureDetector(
              onTap: onDismiss,
              child: const ColoredBox(color: Color(0x99000000)),
            ),
          ),
        ),
        SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 420,
                  maxHeight: size.height * 0.85,
                ),
                child: _Card(
                  style: style,
                  onClose: _close(style),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fullScreen(InAppStyle style, Widget content) => ColoredBox(
    color: Color(style.backgroundColor),
    child: SafeArea(
      child: Stack(
        children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: content,
              ),
            ),
          ),
          if (_close(style) case final close?)
            Positioned(top: 4, right: 4, child: close),
        ],
      ),
    ),
  );

  Widget _banner(InAppStyle style, Widget content, {required bool top}) =>
      SafeArea(
        child: Align(
          alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: GestureDetector(
                onVerticalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (top ? v < -200 : v > 200) onDismiss();
                },
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: _Card(
                    style: style,
                    onClose: _close(style),
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget? _close(InAppStyle style) => style.closeButton
      ? CloseTarget(color: Color(style.textColor), onTap: onDismiss)
      : null;
}

class _Card extends StatelessWidget {
  const _Card({
    required this.style,
    required this.onClose,
    required this.child,
  });

  final InAppStyle style;
  final Widget? onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(style.cornerRadius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color(style.backgroundColor),
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                onClose == null ? 16 : 48,
                16,
              ),
              child: child,
            ),
            if (onClose != null) Positioned(top: 0, right: 0, child: onClose!),
          ],
        ),
      ),
    );
  }
}

/// The blocks in their fixed order: image, title, body, buttons.
class _Content extends StatelessWidget {
  const _Content({
    required this.message,
    required this.style,
    required this.image,
    required this.onClick,
    required this.banner,
  });

  final InAppMessage message;
  final InAppStyle style;
  final ImageProvider? image;
  final void Function(String clickId, InAppAction action) onClick;
  final bool banner;

  @override
  Widget build(BuildContext context) {
    final text = Color(style.textColor);
    final title = message.title;
    final body = message.body;
    final texts = [
      if (title != null)
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              color: text,
              fontSize: banner ? 16 : 20,
              fontWeight: FontWeight.w600,
              height: 1.25,
            ),
          ),
        ),
      if (title != null && body != null) const SizedBox(height: 6),
      if (body != null)
        Text(
          body,
          style: TextStyle(
            color: text,
            fontSize: banner ? 14 : 15,
            height: 1.4,
          ),
        ),
    ];
    final picture = _image(context);
    final buttons = [
      for (final b in message.buttons)
        _ActionButton(
          label: b.text,
          style: style,
          onTap: () => onClick(b.id, b.action),
        ),
    ];
    if (banner) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (picture != null) ...[
                SizedBox.square(dimension: 56, child: picture),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: texts,
                ),
              ),
            ],
          ),
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (final (i, b) in buttons.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: b),
                ],
              ],
            ),
          ],
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (picture != null) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: picture,
          ),
          const SizedBox(height: 16),
        ],
        ...texts,
        for (final b in buttons) ...[const SizedBox(height: 12), b],
      ],
    );
  }

  Widget? _image(BuildContext context) {
    final provider = image;
    if (provider == null) return null;
    final action = message.image?.action;
    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(banner ? 8 : style.cornerRadius / 2),
      child: Image(
        image: provider,
        fit: BoxFit.cover,
        width: double.infinity,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
    final label = message.title ?? message.name;
    if (action == null) {
      return Semantics(image: true, label: label, child: picture);
    }
    return Semantics(
      button: true,
      image: true,
      label: label,
      child: GestureDetector(
        onTap: () => onClick(imageClickId, action),
        child: picture,
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.style,
    required this.onTap,
  });

  final String label;
  final InAppStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color(style.buttonColor),
            borderRadius: BorderRadius.circular(
              style.cornerRadius.clamp(0, 24),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(style.buttonTextColor),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The close button: a 48 by 48 tap target around a drawn cross, so it needs no icon font.
class CloseTarget extends StatelessWidget {
  const CloseTarget({super.key, required this.color, required this.onTap});

  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: InAppMessageView.closeLabel,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          child: CustomPaint(
            size: const Size.square(14),
            painter: _Cross(color),
          ),
        ),
      ),
    ),
  );
}

class _Cross extends CustomPainter {
  const _Cross(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(Offset.zero, Offset(size.width, size.height), p)
      ..drawLine(Offset(size.width, 0), Offset(0, size.height), p);
  }

  @override
  bool shouldRepaint(_Cross old) => old.color != color;
}
