import 'dart:async';
import 'package:beige/core/providers/auth_state_provider.dart';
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
import 'package:beige/features/messages/presentation/providers/chat_thread_providers.dart';
import 'package:beige/features/messages/presentation/providers/conversation_list_providers.dart';
import 'package:beige/features/messages/presentation/providers/messages_repository_provider.dart';
import 'package:beige/features/messages/presentation/screens/chat_thread_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fake_messages_repository.dart';

class _S extends Mock implements SessionStore {}

class _Auth extends AuthStateNotifier {
  @override
  bool build() => true;
  void set(bool v) => state = v;
}

final t0 = DateTime(2026, 12, 28, 10);
Conversation room(
  String id, {
  int unread = 0,
  int minute = 0,
  String? last,
  ShootChatType? type,
}) => Conversation(
  id: id,
  title: id,
  unreadCount: unread,
  isOnline: false,
  participantIds: const [],
  updatedAt: t0.add(Duration(minutes: minute)),
  lastMessageId: last,
  shootChatType: type,
  shootBookingId: type == null ? null : '1',
);
Message msg(String id, int minute, {String sender = 'other'}) => textMessage(
  id,
  senderId: sender,
  sentAt: t0.add(Duration(minutes: minute)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMessagesRepository repo;
  late ProviderContainer c;
  Future<void> wait([int ms = 30]) =>
      Future<void>.delayed(Duration(milliseconds: ms));
  _S session() {
    final s = _S();
    when(s.readUser).thenAnswer((_) async => const UserSnapshot(id: 'me'));
    return s;
  }

  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    c = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith(_Auth.new),
        messagesRepositoryProvider.overrideWithValue(repo),
        sessionStoreProvider.overrideWithValue(session()),
      ],
    );
    addTearDown(c.dispose);
    c.listen(conversationListProvider, (_, _) {});
    await wait();
  }

  List<Conversation> items() => c.read(conversationListProvider).items;
  setUp(() => repo = FakeMessagesRepository());

  test('a live message before the list loads keeps the server count', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('a', last: 'x')], hasMore: true);
    await start();
    repo.onLatest = (_) async => msg('m6', 6);
    repo.onList = (_, _, _) async => ConversationPage(
      items: [
        room('b', last: 'm6', unread: 6, minute: 6),
        room('a', last: 'x'),
      ],
      hasMore: true,
    );
    repo.emit('b', MessageReceived('b', msg('m6', 6)));
    await wait(600);
    expect(items().firstWhere((r) => r.id == 'b').unreadCount, 6);
  });
  test('a message listed before its live event counts once', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('a', last: 'm0')]);
    await start();
    final gate = Completer<Message?>();
    repo.onLatest = (_) => gate.future;
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('a', last: 'm1', minute: 5, unread: 1)]);
    await c.read(conversationListProvider.notifier).refresh();
    repo.emit('a', MessageReceived('a', msg('m1', 5)));
    await wait();
    gate.complete(msg('m1', 5));
    await wait(700);
    expect(items().single.unreadCount, 1);
  });
  test('a room later identified as CP disappears', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('a'), room('x')], hasMore: true);
    await start();
    repo.onList = (_, _, _) async => ConversationPage(
      items: [
        room('a'),
        room('x', type: ShootChatType.cp),
      ],
      hasMore: true,
    );
    await c.read(conversationListProvider.notifier).refresh(replace: false);
    await wait();
    expect(items().map((r) => r.id), ['a']);
  });
  test('a message read in the chat is not counted afterwards', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')], hasMore: true);
    await start();
    repo.onThread = (id, _) async =>
        ChatThread(conversationId: id, messages: [msg('m1', 1), msg('m2', 2)]);
    c.read(activeChatRoomProvider.notifier).state = 'room';
    final sub = c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    expect(repo.count('markRead:room'), greaterThan(0));
    sub.close();
    c.read(activeChatRoomProvider.notifier).state = null;
    await wait();
    repo.onLatest = (_) async => msg('m2', 2);
    repo.onList = (_, _, _) async => ConversationPage(
      items: [room('room', last: 'm2', minute: 3)],
      hasMore: true,
    );
    await c.read(conversationListProvider.notifier).refresh();
    await wait();
    expect(items().single.unreadCount, 0);
  });
  test('a send that fails after leaving returns to the draft', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    await start();
    final gate = Completer<Message>();
    repo.onSend = (_, _, _) => gate.future;
    final sub = c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    unawaited(
      c.read(chatThreadProvider('room').notifier).sendText('important'),
    );
    sub.close();
    await wait();
    gate.completeError(Exception('offline'));
    await wait();
    c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    final s = c.read(chatThreadProvider('room'));
    expect(
      s.messages.any((m) => m.body == 'important') ||
          c.read(chatDraftsProvider).read('room') == 'important',
      isTrue,
    );
  });
  test('a failed send on screen returns to the draft on leaving', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    await start();
    repo.onSend = (_, _, _) async => throw Exception('offline');
    final sub = c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    await c.read(chatThreadProvider('room').notifier).sendText('important');
    expect(c.read(chatDraftsProvider).read('room'), isEmpty);
    sub.close();
    await wait();
    expect(c.read(chatDraftsProvider).read('room'), 'important');
  });
  test('reactivating a chat retries a refused join', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    await start();
    c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    repo.emit('room', const RoomStatusChanged('room', 'archived'));
    repo.emit('room', const RoomJoinRefused('room'));
    await wait();
    final joins = repo.count('join:room:false');
    repo.emit('room', const RoomStatusChanged('room', 'active'));
    await wait();
    expect(repo.count('join:room:false'), joins + 1);
  });
  test('own messages are recognised before details load', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    await start();
    final gate = Completer<ChatDetails>();
    repo.onDetails = (_) => gate.future;
    repo.onThread = (id, _) async => ChatThread(
      conversationId: id,
      messages: [msg('m1', 1, sender: 'me')],
    );
    c.listen(chatThreadProvider('room'), (_, _) {});
    await wait(100);
    final s = c.read(chatThreadProvider('room'));
    expect(s.messages, hasLength(1));
    expect(s.currentUserId, 'me');
  });
  test('the user is never taken for the peer', () async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    await start();
    repo.onDetails = (id) async => ChatDetails(
      conversationId: id,
      roomName: '',
      contact: const ContactInfo(id: '', name: ''),
      participants: const [
        Participant(id: 'me', name: 'Myself', role: 'client'),
        Participant(id: 'o', name: 'Other', role: 'cp'),
      ],
      sharedFiles: const [],
      notes: '',
    );
    c.listen(chatThreadProvider('room'), (_, _) {});
    await wait();
    expect(c.read(chatThreadProvider('room')).peerName, 'Other');
  });
  test('signing out drops drafts', () {
    final k = ProviderContainer(
      overrides: [authStateProvider.overrideWith(_Auth.new)],
    );
    addTearDown(k.dispose);
    k.listen(authStateProvider, (_, _) {});
    k.read(chatDraftsProvider).write('a', 'secret');
    final a = k.read(authStateProvider.notifier) as _Auth;
    a.set(false);
    a.set(true);
    expect(k.read(chatDraftsProvider).read('a'), isEmpty);
  });
  testWidgets('reopening a closing chat keeps it visible', (tester) async {
    SharedPreferences.setMockInitialValues({});
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    repo.onThread = (id, _) async =>
        ChatThread(conversationId: id, messages: [msg('m1', 1)]);
    final nav = GlobalKey<NavigatorState>();
    final k = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith(_Auth.new),
        messagesRepositoryProvider.overrideWithValue(repo),
        sessionStoreProvider.overrideWithValue(session()),
      ],
    );
    addTearDown(k.dispose);
    k.listen(conversationListProvider, (_, _) {});
    Route<void> r() => MaterialPageRoute(
      builder: (_) =>
          const ChatThreadScreen(conversationId: 'room', contactName: 'R'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: k,
        child: MaterialApp(
          navigatorKey: nav,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(ctx).push(r()),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(k.read(activeChatRoomProvider), 'room');
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('open'), warnIfMissed: true);
    await tester.pumpAndSettle();
    expect(find.byType(ChatThreadScreen), findsOneWidget);
    final before = repo.count('markRead:room');
    repo.emit('room', MessageReceived('room', msg('m9', 9)));
    await tester.pumpAndSettle();
    expect(k.read(activeChatRoomProvider), 'room');
    expect(repo.count('markRead:room'), greaterThan(before));
    // Lets the inbox refresh throttle finish.
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('a new message does not move history being read', (tester) async {
    SharedPreferences.setMockInitialValues({});
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [room('room', last: 'm1')]);
    repo.onThread = (id, _) async => ChatThread(
      conversationId: id,
      messages: [
        for (var i = 0; i < 40; i++)
          textMessage(
            'm$i',
            body: 'body$i',
            sentAt: t0.add(Duration(minutes: i)),
          ),
      ],
    );
    final k = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith(_Auth.new),
        messagesRepositoryProvider.overrideWithValue(repo),
        sessionStoreProvider.overrideWithValue(session()),
      ],
    );
    addTearDown(k.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: k,
        child: const MaterialApp(
          home: ChatThreadScreen(conversationId: 'room', contactName: 'R'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    final f = find.text('body30');
    final y = tester.getTopLeft(f).dy;
    repo.emit('room', MessageReceived('room', msg('new', 90)));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(f).dy, y);
    // Lets the inbox refresh throttle finish.
    await tester.pump(const Duration(seconds: 1));
  });
}
