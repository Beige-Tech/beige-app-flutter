import 'package:beige/features/messages/presentation/screens/widgets/chat_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester, {
  String name = 'Smeet #6008',
  int? count = 5,
  bool isTyping = false,
  VoidCallback? onOpenDetails,
  double textScale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Column(
          children: [
            ChatAppBar(
              contactName: name,
              participantCount: count,
              isTyping: isTyping,
              onOpenDetails: onOpenDetails,
              onSearch: () {},
            ),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('shows the count, singular and while loading', (tester) async {
    await _pump(tester);
    expect(find.text('5 participants'), findsOneWidget);
    await _pump(tester, count: 1);
    expect(find.text('1 participant'), findsOneWidget);
    await _pump(tester, count: null);
    expect(find.text('Participants'), findsOneWidget);
  });

  testWidgets('typing replaces the count', (tester) async {
    await _pump(tester, isTyping: true);

    expect(find.text('typing...'), findsOneWidget);
    expect(find.text('5 participants'), findsNothing);
  });

  testWidgets('tapping the title opens details', (tester) async {
    var opened = false;
    await _pump(tester, onOpenDetails: () => opened = true);
    await tester.tap(find.text('Smeet #6008'));

    expect(opened, isTrue);
  });

  testWidgets('a long name fits 320dp at 200% text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      name: 'Bartholomew Featherstonehaugh-Montgomery #600812',
      textScale: 2,
    );

    expect(tester.takeException(), isNull);
  });
}
