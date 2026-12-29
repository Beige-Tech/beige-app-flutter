import 'package:beige/app/theme.dart';
import 'package:beige/features/messages/domain/entities/message.dart';
import 'package:beige/features/messages/presentation/screens/widgets/chat_composer.dart';
import 'package:beige/features/messages/presentation/screens/widgets/reply_composer_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late TextEditingController controller;

  setUp(() => controller = TextEditingController());
  tearDown(() => controller.dispose());

  Future<void> pump(
    WidgetTester tester, {
    ValueChanged<String>? onSend,
    VoidCallback? onTyping,
    VoidCallback? onStop,
    FocusNode? focusNode,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: ChatComposer(
          controller: controller,
          onSendText: onSend ?? (_) {},
          onTypingPulse: onTyping,
          onTypingStop: onStop,
          focusNode: focusNode,
        ),
      ),
    ),
  );

  testWidgets('sends trimmed text and clears the field', (tester) async {
    final sent = <String>[];
    await pump(tester, onSend: sent.add);
    await tester.enterText(find.byType(TextField), '  Thanks!  ');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send message'));

    expect(sent, ['Thanks!']);
    expect(controller.text, isEmpty);
  });

  testWidgets('does not send blank text', (tester) async {
    final sent = <String>[];
    await pump(tester, onSend: sent.add);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send message'));

    expect(sent, isEmpty);
  });

  testWidgets('typing starts once and stops after idling', (tester) async {
    var starts = 0;
    var stops = 0;
    await pump(tester, onTyping: () => starts++, onStop: () => stops++);
    await tester.enterText(find.byType(TextField), 'a');
    await tester.enterText(find.byType(TextField), 'ab');
    expect((starts, stops), (1, 0));
    await tester.pump(kComposerTypingIdle);

    expect((starts, stops), (1, 1));
  });

  testWidgets('the owner can focus the field and keeps the node', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    await pump(tester, focusNode: focusNode);
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.pumpWidget(const SizedBox());
    // Throws if the composer disposed it.
    focusNode.addListener(() {});
  });

  testWidgets('composer and reply strip fit 320dp at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Column(
              children: [
                ReplyComposerStrip(
                  target: Message(
                    id: 'm1',
                    senderId: 'u1',
                    senderName: 'Bartholomew Featherstonehaugh',
                    type: MessageType.text,
                    body: 'Call time is 9 AM. Parking is behind the studio.',
                    sentAt: DateTime(2026, 12, 29),
                  ),
                  isTargetMine: false,
                  onClose: () => closed = true,
                ),
                ChatComposer(controller: controller, onSendText: (_) {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'word ' * 60);
    await tester.pump();
    await tester.tap(find.byTooltip('Cancel reply'));

    expect(closed, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pump(kComposerTypingIdle);
  });
}
