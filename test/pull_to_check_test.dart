import 'package:convomail/ui/widgets/pull_to_check.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int checks;

  Future<void> pump(WidgetTester tester, Widget page) async {
    checks = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        checkEverythingNowProvider.overrideWithValue(() async {
          checks++;
        }),
      ],
      child: MaterialApp(home: Scaffold(body: page)),
    ));
    await tester.pump();
  }

  Widget list() => PullToCheck(child: ListView(children: [for (var i = 0; i < 3; i++) ListTile(title: Text('Email $i'))]));

  Future<void> pullDown(WidgetTester tester, Finder from) async {
    await tester.fling(from, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
  }

  testWidgets('on the Android app, pulling a short list down checks for new mail once', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pump(tester, list());
      expect(find.byType(RefreshIndicator), findsOneWidget);
      await pullDown(tester, find.text('Email 0'));
      expect(checks, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('on the Android app, an empty page can be pulled too', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pump(tester, const PullToCheck(fill: true, child: Center(child: Text('All clear'))));
      await pullDown(tester, find.text('All clear'));
      expect(checks, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('on a computer there is no pull; the list is left as it was', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pump(tester, list());
      expect(find.byType(RefreshIndicator), findsNothing);
      await pullDown(tester, find.text('Email 0'));
      expect(checks, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
