import 'package:beige/app/colors.dart';
import 'package:beige/features/messages/domain/entities/message.dart';
import 'package:beige/features/messages/presentation/screens/widgets/audio_bubble.dart';
import 'package:beige/features/messages/presentation/screens/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _frame(Widget child) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      backgroundColor: AppColors.background,
      body: Center(child: child),
    ),
  );
}

void main() {
  group('MessageBubble System Notice Tests', () {
    testWidgets('displays normal system message unchanged', (tester) async {
      final message = Message(
        id: 'sys_1',
        senderId: 'system',
        senderName: 'System',
        type: MessageType.system,
        body: 'This is a normal system alert',
        sentAt: DateTime.now(),
      );

      await tester.pumpWidget(
        _frame(MessageBubble(message: message, isMine: false)),
      );

      expect(find.text('This is a normal system alert'), findsOneWidget);
    });

    testWidgets('strips the trailing " as <role>" suffix', (tester) async {
      final message = Message(
        id: 'sys_2',
        senderId: 'system',
        senderName: 'System',
        type: MessageType.system,
        body: 'Krunal added John as Admin',
        sentAt: DateTime.now(),
      );

      await tester.pumpWidget(
        _frame(MessageBubble(message: message, isMine: false)),
      );

      expect(find.text('Krunal added John'), findsOneWidget);
      expect(find.text('Krunal added John as Admin'), findsNothing);
    });

    testWidgets('strips another role format e.g. " as Participant"', (
      tester,
    ) async {
      final message = Message(
        id: 'sys_3',
        senderId: 'system',
        senderName: 'System',
        type: MessageType.system,
        body: 'Alice added Bob as Participant',
        sentAt: DateTime.now(),
      );

      await tester.pumpWidget(
        _frame(MessageBubble(message: message, isMine: false)),
      );

      expect(find.text('Alice added Bob'), findsOneWidget);
      expect(find.text('Alice added Bob as Participant'), findsNothing);
    });
  });

  group('chat messages', () {
    Message text(
      String body, {
      MessageReplyPreview? replyTo,
      bool isDeleted = false,
      DeliveryStatus status = DeliveryStatus.sent,
      MessageType type = MessageType.text,
    }) => Message(
      id: 'm1',
      senderId: 'u1',
      senderName: 'Priya',
      type: type,
      body: body,
      replyTo: replyTo,
      isDeleted: isDeleted,
      deliveryStatus: status,
      sentAt: DateTime(2026, 12, 29, 17, 5),
    );

    testWidgets('received message shows sender, role and time', (tester) async {
      await tester.pumpWidget(
        _frame(
          MessageBubble(
            message: text('Call time is 9 AM.'),
            isMine: false,
            senderRole: 'sales_rep',
          ),
        ),
      );

      expect(find.text('PRIYA'), findsOneWidget);
      expect(find.text('Sales Rep'), findsOneWidget);
      expect(find.text('5:05 PM'), findsOneWidget);
    });

    testWidgets('own message hides the sender and shows its status', (
      tester,
    ) async {
      await tester.pumpWidget(
        _frame(
          MessageBubble(
            message: text('Hi', status: DeliveryStatus.failed),
            isMine: true,
          ),
        ),
      );

      expect(find.text('PRIYA'), findsNothing);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
    });

    testWidgets('tapping the bubble starts a reply', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _frame(
          MessageBubble(
            message: text('Hi'),
            isMine: false,
            onTap: () => taps++,
          ),
        ),
      );
      await tester.tap(find.text('Hi'));

      expect(taps, 1);
    });

    testWidgets('deleted message hides its body and quote', (tester) async {
      await tester.pumpWidget(
        _frame(
          MessageBubble(
            message: text(
              'secret',
              isDeleted: true,
              replyTo: const MessageReplyPreview(
                id: 'm0',
                senderId: 'u2',
                senderName: 'Sam',
                type: MessageType.text,
                body: 'quoted',
              ),
            ),
            isMine: false,
          ),
        ),
      );

      expect(find.text('This message was deleted'), findsOneWidget);
      expect(find.text('secret'), findsNothing);
      expect(find.text('quoted'), findsNothing);
    });

    testWidgets('text and voice bubbles fit 320dp at 200% text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const longName = 'Bartholomew Featherstonehaugh-Montgomery';
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 1600),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: ListView(
                children: [
                  for (final isMine in [true, false]) ...[
                    MessageBubble(
                      message: text('Lovely, thanks. See you there'),
                      isMine: isMine,
                      senderName: longName,
                      senderRole: 'pm',
                    ),
                    AudioBubble(
                      message: text('', type: MessageType.file),
                      isMine: isMine,
                      senderName: longName,
                      senderRole: 'pm',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.byType(AudioBubble), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    test('only saved, visible messages can be replied to', () {
      expect(text('a').canBeRepliedTo, isTrue);
      expect(text('a', isDeleted: true).canBeRepliedTo, isFalse);
      expect(text('a', status: DeliveryStatus.sending).canBeRepliedTo, isFalse);
      expect(text('a', status: DeliveryStatus.failed).canBeRepliedTo, isFalse);
      expect(text('a', type: MessageType.system).canBeRepliedTo, isFalse);
    });
  });
}
