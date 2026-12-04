import 'dart:async';

import 'package:flutter/widgets.dart';

import 'controller.dart';
import 'model.dart';
import 'view.dart';

/// Puts messages over the host app with no setup: it finds the app's root [Navigator] in the
/// element tree. A modal or full screen message is a transparent route on it, so the back button
/// and screen readers treat it like a dialog. A banner is an overlay entry that leaves the app
/// usable beneath it.
class OverlaySurface implements InAppSurface {
  OverlaySurface({
    this.imageTimeout = const Duration(seconds: 5),
    this.navigatorTimeout = const Duration(seconds: 10),
  });

  /// How long to wait for the image before showing the message without it.
  final Duration imageTimeout;

  /// How long to wait for the app's first frame to build a navigator.
  final Duration navigatorTimeout;

  static const _transition = Duration(milliseconds: 220);

  _Shown? _shown;

  @override
  Future<bool> show(
    InAppMessage message, {
    required void Function(String clickId, InAppAction action) onClick,
    required void Function() onDismiss,
  }) async {
    final navigator = await _waitForNavigator();
    if (navigator == null || !navigator.mounted) return false;
    final image = await _preload(message.image?.url);
    if (!navigator.mounted) return false;
    Widget view() => InAppMessageView(
      message: message,
      image: image,
      onClick: onClick,
      onDismiss: onDismiss,
    );
    switch (message.layout) {
      case InAppLayout.modal || InAppLayout.fullScreen:
        final route = PageRouteBuilder<void>(
          opaque: false,
          transitionDuration: _transition,
          reverseTransitionDuration: _transition,
          pageBuilder: (_, _, _) => view(),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        );
        final shown = _ShownRoute(route);
        _shown = shown;
        unawaited(
          navigator.push(route).then((_) {
            if (!shown.closing) onDismiss();
          }),
        );
      case InAppLayout.topBanner || InAppLayout.bottomBanner:
        final key = GlobalKey<_SlideInState>();
        final entry = OverlayEntry(
          builder: (_) => _SlideIn(
            key: key,
            fromTop: message.layout == InAppLayout.topBanner,
            duration: _transition,
            child: view(),
          ),
        );
        navigator.overlay!.insert(entry);
        _shown = _ShownEntry(entry, key);
    }
    await WidgetsBinding.instance.endOfFrame;
    return true;
  }

  @override
  Future<void> hide() async {
    final shown = _shown;
    _shown = null;
    switch (shown) {
      case null:
        return;
      case _ShownRoute(:final route):
        shown.closing = true;
        final navigator = route.navigator;
        if (navigator == null || !route.isActive) return;
        if (route.isCurrent) {
          navigator.pop();
        } else {
          navigator.removeRoute(route);
        }
        await route.completed.timeout(_transition * 3, onTimeout: () {});
      case _ShownEntry(:final entry, :final key):
        await key.currentState?.reverse();
        entry.remove();
    }
  }

  @override
  bool get isShowing => switch (_shown) {
    null => false,
    _ShownRoute(:final route) => route.isActive,
    _ShownEntry(:final entry) => entry.mounted,
  };

  Future<NavigatorState?> _waitForNavigator() async {
    final deadline = DateTime.now().add(navigatorTimeout);
    while (true) {
      final found = _rootNavigator();
      if (found != null) return found;
      if (DateTime.now().isAfter(deadline)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// The first navigator in a depth-first walk is the outermost one, which every route of the app
  /// sits under.
  static NavigatorState? _rootNavigator() {
    NavigatorState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is NavigatorState) {
        found = e.state as NavigatorState;
        return;
      }
      e.visitChildElements(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildElements(visit);
    return found;
  }

  /// Downloads and decodes the image before the message appears, so it never pops in or shifts the
  /// layout. A failure or timeout shows the message without the image. Decoding is capped at
  /// 1080 pixels on the long side so a huge upload cannot exhaust memory.
  Future<ImageProvider?> _preload(Uri? url) async {
    if (url == null) return null;
    final provider = ResizeImage(
      NetworkImage(url.toString()),
      width: 1080,
      height: 1080,
      policy: ResizeImagePolicy.fit,
    );
    final loaded = Completer<bool>();
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (_, _) {
        if (!loaded.isCompleted) loaded.complete(true);
      },
      onError: (_, _) {
        if (!loaded.isCompleted) loaded.complete(false);
      },
    );
    stream.addListener(listener);
    final ok = await loaded.future.timeout(
      imageTimeout,
      onTimeout: () => false,
    );
    stream.removeListener(listener);
    return ok ? provider : null;
  }
}

sealed class _Shown {}

class _ShownRoute extends _Shown {
  _ShownRoute(this.route);
  final PageRoute<void> route;

  /// Set when the SDK closes the route, so only a user's back gesture counts as a dismissal.
  bool closing = false;
}

class _ShownEntry extends _Shown {
  _ShownEntry(this.entry, this.key);
  final OverlayEntry entry;
  final GlobalKey<_SlideInState> key;
}

class _SlideIn extends StatefulWidget {
  const _SlideIn({
    super.key,
    required this.fromTop,
    required this.duration,
    required this.child,
  });

  final bool fromTop;
  final Duration duration;
  final Widget child;

  @override
  State<_SlideIn> createState() => _SlideInState();
}

class _SlideInState extends State<_SlideIn>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..forward();
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  Future<void> reverse() => _controller.reverse().orCancel.catchError((_) {});

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: SlideTransition(
      position: Tween(
        begin: Offset(0, widget.fromTop ? -0.3 : 0.3),
        end: Offset.zero,
      ).animate(_curve),
      child: widget.child,
    ),
  );
}
