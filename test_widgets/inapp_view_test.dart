// Widget tests for the in-app message view. They live outside test/ because sdk-puretest.sh runs
// test/ on the plain Dart VM, which has no Flutter. Run with: flutter test test_widgets
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/inapp/model.dart';
import 'package:signalpost_flutter/src/inapp/view.dart';

import '../test/inapp_support.dart';

InAppMessage withLayout(
  String layout, {
  Map<String, Object?> style = const {},
}) => InAppMessage.parse({
  ...messageJson(
    layout: layout,
    buttons: [
      {
        'id': 'buy',
        'text': 'Buy now',
        'action': {'type': 'close'},
      },
    ],
  ),
  'content': {
    'title': 'Big news',
    'body': 'Text',
    'buttons': [
      {
        'id': 'buy',
        'text': 'Buy now',
        'action': {'type': 'close'},
      },
    ],
  },
  'style': style,
});

Future<List<String>> pump(
  WidgetTester tester,
  InAppMessage m, {
  Brightness brightness = Brightness.light,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  final taps = <String>[];
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        platformBrightness: brightness,
        padding: padding,
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: InAppMessageView(
          message: m,
          image: null,
          onClick: (id, _) => taps.add('click $id'),
          onDismiss: () => taps.add('dismiss'),
        ),
      ),
    ),
  );
  return taps;
}

void main() {
  for (final layout in [
    'modal',
    'full_screen',
    'top_banner',
    'bottom_banner',
  ]) {
    testWidgets('$layout shows title, body and buttons, and reports taps', (
      tester,
    ) async {
      final taps = await pump(tester, withLayout(layout));
      expect(find.text('Big news'), findsOneWidget);
      expect(find.text('Text'), findsOneWidget);
      await tester.tap(find.text('Buy now'));
      await tester.tap(find.bySemanticsLabel(InAppMessageView.closeLabel));
      expect(taps, ['click buy', 'dismiss']);
    });

    testWidgets('$layout has a close button of at least 48 by 48', (
      tester,
    ) async {
      await pump(tester, withLayout(layout));
      final size = tester.getSize(find.byType(CloseTarget));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('$layout stays inside the safe area', (tester) async {
      await pump(
        tester,
        withLayout(layout),
        padding: const EdgeInsets.only(top: 47, bottom: 34),
      );
      final close = tester.getRect(find.byType(CloseTarget));
      expect(close.top, greaterThanOrEqualTo(47));
      expect(close.bottom, lessThanOrEqualTo(844 - 34));
    });
  }

  testWidgets('without close_button there is no close target', (tester) async {
    await pump(tester, withLayout('modal', style: {'close_button': false}));
    expect(find.byType(CloseTarget), findsNothing);
  });

  testWidgets('a tap on the modal scrim dismisses', (tester) async {
    final taps = await pump(tester, withLayout('modal'));
    await tester.tapAt(const Offset(5, 5));
    expect(taps, ['dismiss']);
  });

  testWidgets('dark mode swaps the default white card for a dark one', (
    tester,
  ) async {
    await pump(tester, withLayout('modal'), brightness: Brightness.dark);
    final boxes = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox));
    final colors = boxes.map((b) => (b.decoration as BoxDecoration).color);
    expect(colors, contains(Color(InAppStyle.standardDark.backgroundColor)));
    expect(colors, isNot(contains(Color(InAppStyle.standard.backgroundColor))));
  });
}
