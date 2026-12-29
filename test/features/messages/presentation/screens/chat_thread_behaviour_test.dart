import 'package:beige/app/theme.dart';
import 'package:beige/core/network/exceptions/app_exception.dart';
import 'package:beige/core/providers/core_providers.dart';
import 'package:beige/core/session/session_store.dart';
import 'package:beige/features/messages/domain/entities/chat_details.dart';
import 'package:beige/features/messages/domain/entities/chat_thread.dart';
import 'package:beige/features/messages/domain/entities/conversation.dart';
import 'package:beige/features/messages/domain/entities/conversation_page.dart';
import 'package:beige/features/messages/domain/entities/message.dart';
import 'package:beige/features/messages/domain/entities/participant.dart';
import 'package:beige/features/messages/domain/entities/shoot_chat.dart';
import 'package:beige/features/messages/domain/events/chat_socket_event.dart';
import 'package:beige/features/messages/presentation/providers/active_chat_room_provider.dart';
import 'package:beige/features/messages/presentation/providers/chat_drafts_provider.dart';
import 'package:beige/features/messages/presentation/providers/messages_repository_provider.dart';
import 'package:beige/features/messages/presentation/screens/chat_thread_screen.dart';
import 'package:beige/features/messages/presentation/screens/widgets/chat_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fake_messages_repository.dart';

class _Session extends Mock implements SessionStore {}

void main() {
  late FakeMessagesRepository repo;
  late ChatDrafts drafts;
  late ChatRoomStatus status;
  late ShootChatType type;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    drafts = ChatDrafts();
    status = ChatRoomStatus.active;
    type = ShootChatType.client;
    repo = FakeMessagesRepository()
      ..onDetails = ((id) async => ChatDetails(
        conversationId: id,
        roomName: 'Smeet #6008',
        contact: const ContactInfo(id: '', name: ''),
        participants: [
          for (var i = 0; i < 5; i++)
            Participant(id: 'p$i', name: 'Person $i', role: ''),
        ],
        sharedFiles: const [],
        notes: '',
        shootBookingId: '6008',
        shootChatType: type,
        status: status,
      ))
      ..onThread = (id, _) async => ChatThread(
        conversationId: id,
        messages: [textMessage('m1', body: 'Hello')],
      );
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    bool inInbox = true,
  }) async {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final session = _Session();
    when(
      session.readUser,
    ).thenAnswer((_) async => const UserSnapshot(id: 'me'));
    if (inInbox) {
      repo.onList = (_, _, _) async => ConversationPage(
        items: [
          Conversation(
            id: 'room',
            title: 'Smeet #6008 - Client Chat',
            unreadCount: 2,
            isOnline: false,
            participantIds: const [],
            shootBookingId: '6008',
            shootChatType: type,
            status: status,
          ),
        ],
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          messagesRepositoryProvider.overrideWithValue(repo),
          sessionStoreProvider.overrideWithValue(session),
          chatDraftsProvider.overrideWithValue(drafts),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ChatThreadScreen(
                    conversationId: 'room',
                    contactName: 'Smeet #6008 - Client Chat',
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ChatAppBar)));

  testWidgets('shows one simple thread without audience labels', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Smeet #6008'), findsOneWidget);
    expect(find.text('5 participants'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.textContaining('Client Chat'), findsNothing);
    expect(find.textContaining('CP Chat'), findsNothing);
    expect(repo.calls, contains('join:room:true'));
    expect(repo.count('markRead:room'), greaterThan(0));
  });

  testWidgets('sending posts once and shows the message', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'On my way');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send message'));
    await tester.pumpAndSettle();
    expect(find.text('On my way'), findsOneWidget);
    expect(repo.count('send:room:On my way:'), 1);
    expect(drafts.read('room'), isEmpty);
  });

  testWidgets('tapping replies; reply and draft survive leaving', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Replying to'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(find.byType(TextField), 'draft');
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(repo.calls, contains('exit:room'));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel reply'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Replying to'), findsNothing);
    expect(drafts.readReply('room'), isNull);
  });

  for (final (value, word) in [
    (ChatRoomStatus.archived, 'archived'),
    (ChatRoomStatus.readOnly, 'read-only'),
  ]) {
    testWidgets('a $word chat is view-only', (tester) async {
      status = value;
      await open(tester);
      expect(find.textContaining('This chat is $word'), findsOneWidget);
      expect(find.text('Hello'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('Hello'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Replying to'), findsNothing);
    });
  }

  testWidgets('archiving while open removes the composer', (tester) async {
    await open(tester);
    repo.emit('room', const RoomStatusChanged('room', 'archived'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This chat is archived'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a CP room opened by id is unavailable', (tester) async {
    type = ShootChatType.cp;
    await open(tester, inInbox: false);
    expect(find.text('Chat unavailable'), findsOneWidget);
    expect(find.text('Hello'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(repo.calls.where((c) => c.startsWith('join')), isEmpty);
  });

  testWidgets('a failed load offers retry', (tester) async {
    final ok = repo.onThread;
    repo.onThread = (_, _) async => throw const ServerException();
    await open(tester);
    expect(find.text('Could not load messages'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    repo.onThread = ok;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets('scrolling up loads older messages once, with retry', (
    tester,
  ) async {
    List<Message> page(int from, int to) => [
      for (var i = from; i < to; i++)
        textMessage(
          'm$i',
          body: 'Message $i',
          sentAt: DateTime(2026, 12, 28).add(Duration(minutes: i)),
        ),
    ];
    var fail = true;
    repo.onThread = (id, cursor) async {
      if (cursor == null) {
        return ChatThread(
          conversationId: id,
          messages: page(30, 60),
          nextCursor: '2',
        );
      }
      if (fail) throw const ServerException();
      return ChatThread(conversationId: id, messages: page(0, 30));
    };
    await open(tester);
    expect(find.text('Message 59'), findsOneWidget);
    expect(repo.count('thread:room:2'), 0);
    Future<void> toTop() async {
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, 500));
        await tester.pumpAndSettle();
      }
    }

    await toTop();
    expect(repo.count('thread:room:2'), 1);
    fail = false;
    await tester.tap(find.textContaining('Retry'));
    await tester.pumpAndSettle();
    await toTop();
    expect(find.text('Message 0'), findsOneWidget);
    expect(repo.count('thread:room:2'), 2);
  });

  testWidgets('background and covering routes stop read receipts', (
    tester,
  ) async {
    await open(tester);
    final container = containerOf(tester);
    expect(container.read(activeChatRoomProvider), 'room');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    // No frame is drawn in between.
    expect(container.read(activeChatRoomProvider), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(container.read(activeChatRoomProvider), 'room');

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(container.read(activeChatRoomProvider), isNull);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(container.read(activeChatRoomProvider), 'room');
    navigator.pop();
    await tester.pumpAndSettle();
    expect(container.read(activeChatRoomProvider), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('fits 320dp at ${scale}x text with reply and keyboard', (
      tester,
    ) async {
      await open(tester, size: const Size(320, 568), textScale: scale);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Hello'));
      await tester.enterText(find.byType(TextField), 'a\nb\nc\nd\ne\nf');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260 * 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
    });
  }
}
