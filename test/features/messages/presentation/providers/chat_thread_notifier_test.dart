import 'dart:async';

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
import 'package:beige/features/messages/presentation/providers/chat_thread_providers.dart';
import 'package:beige/features/messages/presentation/providers/conversation_list_providers.dart';
import 'package:beige/features/messages/presentation/providers/messages_repository_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fake_messages_repository.dart';

class _Session extends Mock implements SessionStore {}

const _room = 'room';
final _t0 = DateTime(2026, 12, 29, 10);

Message _at(String id, int minute, {String senderId = 'other'}) => textMessage(
  id,
  senderId: senderId,
  sentAt: _t0.add(Duration(minutes: minute)),
);

Conversation _known({
  String? booking,
  ShootChatType? type,
  ChatRoomStatus status = ChatRoomStatus.active,
}) => Conversation(
  id: _room,
  title: 'Room',
  unreadCount: 2,
  isOnline: false,
  participantIds: const [],
  shootBookingId: booking,
  shootChatType: type,
  status: status,
);

ChatDetails _details({
  String? booking,
  ShootChatType? type,
  ChatRoomStatus status = ChatRoomStatus.active,
  List<Participant> participants = const [],
}) => ChatDetails(
  conversationId: _room,
  roomName: 'Room',
  contact: const ContactInfo(id: '', name: 'Smeet #1'),
  participants: participants,
  sharedFiles: const [],
  notes: '',
  shootBookingId: booking,
  shootChatType: type,
  status: status,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeMessagesRepository repo;
  late ProviderContainer container;
  late ProviderSubscription<ChatThreadState> screen;

  final provider = chatThreadProvider(_room);
  ChatThreadState state() => container.read(provider);
  ChatThreadNotifier notifier() => container.read(provider.notifier);
  List<String> ids() => [for (final m in state().messages) m.id];
  Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 20));

  /// Opens the thread. With [known] the inbox already lists the room.
  Future<void> open({Conversation? known, bool visible = true}) async {
    repo.onList = (_, _, _) async =>
        ConversationPage(items: [?known]);
    container.listen(conversationListProvider, (_, _) {});
    await wait();
    if (visible) container.read(activeChatRoomProvider.notifier).state = _room;
    repo.calls.clear();
    screen = container.listen(provider, (_, _) {});
    await wait();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({'isLoggedIn': true});
    repo = FakeMessagesRepository();
    repo.onDetails = (_) async => _details();
    repo.onThread = (id, _) async =>
        ChatThread(conversationId: id, messages: [_at('m1', 1)]);
    final session = _Session();
    when(
      session.readUser,
    ).thenAnswer((_) async => const UserSnapshot(id: 'me'));
    container = ProviderContainer(
      overrides: [
        messagesRepositoryProvider.overrideWithValue(repo),
        sessionStoreProvider.overrideWithValue(session),
        chatDraftsProvider.overrideWithValue(ChatDrafts()),
      ],
    );
    addTearDown(container.dispose);
  });

  group('opening', () {
    test('a known shoot room joins at once, with a ticket', () async {
      await open(known: _known(booking: '1', type: ShootChatType.client));

      expect(repo.calls.first, 'join:$_room:true');
      expect(ids(), ['m1']);
      expect(state().currentUserId, 'me');
      expect(state().peerName, 'Smeet #1');
      expect(state().participantsLoaded, isTrue);
      expect(state().canSend, isTrue);
    });

    test('a known direct room joins without a ticket', () async {
      await open(known: _known());

      expect(repo.calls.first, 'join:$_room:false');
    });

    test('by id alone, details are read before anything else', () async {
      final lookup = Completer<ChatDetails>();
      repo.onDetails = (_) => lookup.future;
      await open();
      expect(repo.calls, ['details:$_room']);
      expect(state().isResolvingRoom, isTrue);
      expect(state().canSend, isFalse);

      lookup.complete(_details(booking: '1', type: ShootChatType.client));
      await wait();
      expect(repo.calls[1], 'join:$_room:true');
      expect(ids(), ['m1']);
      expect(state().canSend, isTrue);
      expect(repo.count('details:$_room'), 1);
    });

    for (final type in [ShootChatType.cp, ShootChatType.other]) {
      test('a ${type.name} room is unavailable and untouched', () async {
        repo.onDetails = (_) async => _details(booking: '1', type: type);
        await open();
        repo.emit(_room, MessageReceived(_room, _at('m2', 2)));
        notifier().onVisible();
        await wait();
        screen.close();
        await wait();

        expect(repo.calls, ['details:$_room']);
      });
    }

    test('a hidden room exposes its state', () async {
      repo.onDetails = (_) async =>
          _details(booking: '1', type: ShootChatType.cp);
      await open();

      expect(state().failure, ChatThreadFailure.unavailable);
      expect(state().isUnavailable, isTrue);
      expect(state().canSend, isFalse);
      expect(state().isLoading, isFalse);
    });

    test('a failed lookup can be retried', () async {
      repo.onDetails = (_) async => throw const ServiceUnavailableException();
      await open();
      expect(state().failure, ChatThreadFailure.retryable);
      expect(state().canSend, isFalse);
      expect(repo.calls, ['details:$_room']);

      repo.onDetails = (_) async => _details();
      await notifier().reload();
      expect(state().failure, isNull);
      expect(ids(), ['m1']);
    });

    test('closing during the lookup never joins', () async {
      final lookup = Completer<ChatDetails>();
      repo.onDetails = (_) => lookup.future;
      await open();
      screen.close();
      await wait();
      lookup.complete(_details());
      await wait();

      expect(repo.calls, ['details:$_room']);
    });

    test('a failed first page can be retried', () async {
      final working = repo.onThread;
      repo.onThread = (_, _) async => throw const NoInternetException();
      await open(known: _known());
      expect(state().failure, ChatThreadFailure.retryable);
      expect(repo.count('markRead:$_room'), 0);

      repo.onThread = working;
      await notifier().reload();
      expect(ids(), ['m1']);
      expect(state().failure, isNull);
    });

    test('closing leaves the room', () async {
      await open(known: _known());
      screen.close();
      await wait();

      expect(repo.calls.last, 'exit:$_room');
    });
  });

  group('older messages', () {
    test('adds older pages once, without duplicates', () async {
      repo.onThread = (id, cursor) async => switch (cursor) {
        null => ChatThread(
          conversationId: id,
          messages: [_at('m3', 3), _at('m4', 4)],
          nextCursor: '2',
        ),
        // A new message shifted the pages, so m3 comes back.
        _ => ChatThread(
          conversationId: id,
          messages: [_at('m1', 1), _at('m2', 2), _at('m3', 3)],
        ),
      };
      await open(known: _known());
      expect(state().hasOlder, isTrue);
      await Future.wait([notifier().loadOlder(), notifier().loadOlder()]);

      expect(ids(), ['m1', 'm2', 'm3', 'm4']);
      expect(state().hasOlder, isFalse);
      expect(repo.count('thread:$_room:2'), 1);
    });

    test('a failure is reported and can be retried', () async {
      var fail = true;
      repo.onThread = (id, cursor) async {
        if (cursor == null) {
          return ChatThread(
            conversationId: id,
            messages: [_at('m2', 2)],
            nextCursor: '2',
          );
        }
        if (fail) throw const NoInternetException();
        return ChatThread(conversationId: id, messages: [_at('m1', 1)]);
      };
      await open(known: _known());
      await notifier().loadOlder();
      expect(state().loadOlderFailed, isTrue);
      expect(state().isLoadingOlder, isFalse);
      expect(ids(), ['m2']);

      fail = false;
      await notifier().loadOlder();
      expect(state().loadOlderFailed, isFalse);
      expect(ids(), ['m1', 'm2']);
    });
  });

  group('read receipts', () {
    test('only the visible room is marked read', () async {
      await open(known: _known(), visible: false);
      repo.emit(_room, MessageReceived(_room, _at('m2', 2)));
      await wait();
      expect(repo.count('markRead:$_room'), 0);

      container.read(activeChatRoomProvider.notifier).state = _room;
      notifier().onVisible();
      await wait();
      expect(repo.count('markRead:$_room'), greaterThan(0));
      expect(
        container.read(conversationListProvider).rooms[_room]!.unreadCount,
        0,
      );
    });

    test('an own echo is not marked read again', () async {
      await open(known: _known());
      final before = repo.count('markRead:$_room');
      repo.emit(_room, MessageReceived(_room, _at('m1', 1)));
      await wait();

      expect(repo.count('markRead:$_room'), before);
      expect(state().messages.single.deliveryStatus, DeliveryStatus.delivered);
    });
  });

  group('live updates', () {
    test('rejoining fetches missed messages once', () async {
      await open(known: _known());
      repo.onThread = (id, _) async => ChatThread(
        conversationId: id,
        messages: [_at('m1', 1), _at('m2', 2), _at('m3', 3)],
      );
      repo.emit(_room, MessageReceived(_room, _at('m3', 3)));
      repo.emit(_room, const RoomJoined(_room));
      await wait();

      expect(ids(), ['m1', 'm2', 'm3']);
    });

    test('a gap larger than a page restarts from the newest page', () async {
      repo.onThread = (id, _) async => ChatThread(
        conversationId: id,
        messages: [_at('m1', 1)],
        nextCursor: '2',
      );
      await open(known: _known());
      repo.onThread = (id, _) async => ChatThread(
        conversationId: id,
        messages: [_at('m90', 90)],
        nextCursor: '2',
      );
      repo.emit(_room, const RoomJoined(_room));
      await wait();

      expect(ids(), ['m90']);
      expect(state().hasOlder, isTrue);
    });

    test('a failed join keeps history and sending', () async {
      await open(known: _known());
      repo.emit(_room, const RoomJoinFailed(_room));
      await wait();
      expect(state().liveUpdatesUnavailable, isTrue);
      expect(state().errorMessage, contains('Live updates'));
      expect(ids(), ['m1']);
      await notifier().sendText('hello');
      expect(ids(), ['m1', 'sent_hello']);

      repo.emit(_room, const RoomJoined(_room));
      await wait();
      expect(state().liveUpdatesUnavailable, isFalse);
    });

    test('returning to the screen asks to join again', () async {
      await open(known: _known(booking: '1', type: ShootChatType.client));
      notifier().onVisible();

      expect(repo.count('join:$_room:true'), 2);
    });

    test('lost access closes the chat and drops it from the inbox', () async {
      await open(known: _known());
      container.read(chatDraftsProvider).write(_room, 'draft');
      repo.onDetails = (_) async => throw const ForbiddenException();
      repo.emit(_room, const RoomJoinRefused(_room));
      await wait();

      expect(state().failure, ChatThreadFailure.forbidden);
      expect(state().messages, isEmpty);
      expect(container.read(conversationListProvider).items, isEmpty);
      expect(container.read(chatDraftsProvider).read(_room), isEmpty);
      expect(repo.calls, contains('exit:$_room'));
    });

    test('a refused ticket alone costs only live updates', () async {
      await open(known: _known());
      repo.emit(_room, const RoomJoinRefused(_room));
      await wait();

      expect(state().failure, isNull);
      expect(state().liveUpdatesUnavailable, isTrue);
      expect(state().errorMessage, contains('Live updates'));
      expect(ids(), ['m1']);
      expect(state().canSend, isTrue);

      // Coming back tries again without repeating the message.
      notifier().clearError();
      repo.emit(_room, const RoomJoinRefused(_room));
      await wait();
      expect(state().errorMessage, isNull);
    });

    test('archiving while open stops sending and keeps history', () async {
      await open(known: _known());
      repo.emit(_room, const RoomStatusChanged(_room, 'archived'));
      await wait();
      expect(state().status, ChatRoomStatus.archived);
      expect(state().canSend, isFalse);
      await notifier().sendText('hello');
      expect(ids(), ['m1']);

      repo.emit(_room, const RoomStatusChanged(_room, 'active'));
      await wait();
      expect(state().canSend, isTrue);
    });

    test('reconnecting picks up a status change that was missed', () async {
      await open(known: _known());
      repo.onDetails = (_) async => _details(status: ChatRoomStatus.readOnly);
      repo.global.add(const SocketReconnected());
      await wait();

      expect(state().canSend, isFalse);
    });

    test('edits, deletes and typing apply to this room only', () async {
      await open(known: _known());
      repo
        ..emit(_room, const MessageEdited(_room, 'm1', 'new'))
        ..emit(_room, const MessageDeleted(_room, 'm1'))
        ..emit(_room, const TypingStarted(_room, 'other', 'Other'));
      await wait();
      expect(state().messages.single.body, 'new');
      expect(state().messages.single.isDeleted, isTrue);
      expect(state().peerTyping, isTrue);

      repo
        ..emit(_room, const TypingStopped(_room, 'other'))
        ..emit('x', MessageReceived('x', _at('m9', 9)));
      await wait();
      expect(state().peerTyping, isFalse);
      expect(ids(), ['m1']);
    });
  });

  group('sending', () {
    test('a failed send keeps the text and allows more', () async {
      repo.onSend = (_, _, _) async => throw const NoInternetException();
      await open(known: _known());
      await notifier().sendText('hello');

      final failed = state().messages.last;
      expect(failed.body, 'hello');
      expect(failed.deliveryStatus, DeliveryStatus.failed);
      expect(state().errorMessage, isNotNull);
      expect(state().canSend, isTrue);
      expect(state().accessDenials, 0);

      // A later catch-up must not drop it.
      repo.emit(_room, const RoomJoined(_room));
      await wait();
      expect(state().messages.last.body, 'hello');
    });

    test('a refused send re-checks the room', () async {
      repo.onSend = (_, _, _) async => throw const ForbiddenException();
      await open(known: _known());
      repo.onDetails = (_) async => _details(status: ChatRoomStatus.archived);
      await notifier().sendText('hello');
      await wait();

      expect(state().accessDenials, 1);
      expect(state().status, ChatRoomStatus.archived);
      expect(state().failure, isNull);
    });

    test('a reply is sent once and survives reopening until then', () async {
      await open(known: _known());
      notifier().setReplyTarget(_at('m1', 1));
      screen.close();
      await wait();
      screen = container.listen(provider, (_, _) {});
      await wait();
      expect(state().replyTarget?.id, 'm1');

      await notifier().sendText('hello');
      expect(repo.calls, contains('send:$_room:hello:m1'));
      expect(state().replyTarget, isNull);
      expect(container.read(chatDraftsProvider).readReply(_room), isNull);
    });
  });

  test('a stranger is never mistaken for the user', () async {
    // Participants failed to load and only one person has written.
    repo.onDetails = (_) async => throw const ServiceUnavailableException();
    await open(known: _known());

    expect(state().currentUserId, 'me');
    expect(state().participantsLoaded, isFalse);
  });
}
