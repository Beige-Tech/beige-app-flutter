import 'package:beige/core/providers/core_providers.dart';
import 'package:beige/core/session/session_store.dart';
import 'package:beige/features/messages/domain/entities/conversation.dart';
import 'package:beige/features/messages/domain/entities/conversation_page.dart';
import 'package:beige/features/messages/domain/entities/shoot_chat.dart';
import 'package:beige/features/messages/domain/events/chat_socket_event.dart';
import 'package:beige/features/messages/presentation/providers/active_chat_room_provider.dart';
import 'package:beige/features/messages/presentation/providers/conversation_list_providers.dart';
import 'package:beige/features/messages/presentation/providers/messages_repository_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fake_messages_repository.dart';

class _Session extends Mock implements SessionStore {}

final _t0 = DateTime(2026, 12, 28, 10);

Conversation _room(
  String id, {
  String? booking,
  ShootChatType? type,
  ChatRoomStatus status = ChatRoomStatus.active,
  int unread = 0,
  int minute = 0,
  String? last,
}) => Conversation(
  id: id,
  title: switch (type) {
    ShootChatType.cp => 'Smeet #$booking - CP Chat',
    null => id,
    _ => 'Smeet #$booking',
  },
  unreadCount: unread,
  isOnline: false,
  participantIds: const [],
  shootBookingId: booking,
  shootChatType: type,
  status: status,
  updatedAt: _t0.add(Duration(minutes: minute)),
  lastMessageId: last,
);

const _client = ShootChatType.client;
const _cp = ShootChatType.cp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeMessagesRepository repo;
  late ProviderContainer container;

  ConversationListState state() => container.read(conversationListProvider);
  ConversationListNotifier notifier() =>
      container.read(conversationListProvider.notifier);
  Future<void> wait([int ms = 30]) =>
      Future<void>.delayed(Duration(milliseconds: ms));
  final afterThrottle =
      kConversationRefreshThrottle.inMilliseconds + 50;
  final afterDebounce = kConversationSearchDebounce.inMilliseconds + 50;

  Future<void> start({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues(prefs);
    final session = _Session();
    when(
      session.readUser,
    ).thenAnswer((_) async => const UserSnapshot(id: 'me'));
    container = ProviderContainer(
      overrides: [
        messagesRepositoryProvider.overrideWithValue(repo),
        sessionStoreProvider.overrideWithValue(session),
      ],
    );
    addTearDown(container.dispose);
    container.listen(conversationListProvider, (_, _) {});
    await wait();
  }

  void serve(List<Conversation> rooms) =>
      repo.onList = (_, _, _) async => ConversationPage(items: rooms);

  setUp(() => repo = FakeMessagesRepository());

  group('hidden rooms', () {
    test('CP and internal rooms are hidden; untyped shoot rooms stay', () async {
      serve([
        _room('client', booking: '1', type: _client, minute: 4),
        _room('cp', booking: '1', type: _cp, unread: 2, minute: 3),
        _room('internal', booking: '1', type: ShootChatType.other, minute: 2),
        _room('untyped', booking: '2', minute: 1),
        _room('dm'),
      ]);
      await start();

      expect(state().items.map((r) => r.id), ['client', 'untyped', 'dm']);
      expect(repo.count('latest:cp'), 0);
    });

    test('a live CP message adds no row and no count', () async {
      serve([
        _room('client', booking: '1', type: _client),
        _room('cp', booking: '1', type: _cp),
      ]);
      await start();
      repo.emit('cp', MessageReceived('cp', textMessage('m1')));
      await wait(afterThrottle);

      expect(state().items.single.id, 'client');
      expect(state().items.single.unreadCount, 0);
    });

    test('a CP room created live stays hidden', () async {
      serve([]);
      await start();
      repo.global.add(
        ChatRoomCreated(_room('cp', booking: '1', type: _cp)),
      );
      await wait();

      expect(state().items, isEmpty);
    });

    test('a page with only hidden rooms still offers the next page', () async {
      repo.onList = (_, page, _) async => ConversationPage(
        items: [
          page == 1 ? _room('cp', booking: '1', type: _cp) : _room('dm'),
        ],
        hasMore: page == 1,
      );
      await start();
      expect(state().items, isEmpty);
      expect(state().hasMore, isTrue);
      await notifier().loadMore();

      expect(state().items.single.id, 'dm');
    });
  });

  group('paging', () {
    test('a live refresh keeps pages that were already loaded', () async {
      repo.onList = (_, page, _) async =>
          ConversationPage(items: [_room('p$page')], hasMore: page == 1);
      await start();
      await notifier().loadMore();
      repo.emit('p1', const RoomPreviewUpdated('p1'));
      await wait(afterThrottle);

      expect(state().visibleIds, ['p1', 'p2']);
    });

    test('a page for an old view is discarded', () async {
      repo.onList = (_, page, filter) async {
        if (page == 2) await wait(60);
        return ConversationPage(
          items: [
            _room(
              '${filter!.name}$page',
              status: filter == ChatRoomFilter.archived
                  ? ChatRoomStatus.archived
                  : ChatRoomStatus.active,
            ),
          ],
          hasMore: page == 1,
        );
      };
      await start();
      final late = notifier().loadMore();
      notifier().selectFilter(ChatRoomFilter.archived);
      await late;
      await wait();

      expect(state().items.map((r) => r.id), ['archived1']);
      expect(state().isLoadingMore, isFalse);
    });

    test('failure can be retried', () async {
      var fail = true;
      repo.onList = (_, page, _) async {
        if (page == 2 && fail) throw Exception('offline');
        return ConversationPage(items: [_room('p$page')], hasMore: page == 1);
      };
      await start();
      await notifier().loadMore();
      expect(state().loadMoreFailed, isTrue);
      fail = false;
      await notifier().loadMore();

      expect(state().loadMoreFailed, isFalse);
      expect(state().visibleIds, ['p1', 'p2']);
    });
  });

  group('unread', () {
    test('one live message adds exactly one, even after the refresh', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      final message = textMessage(
        'm1',
        sentAt: _t0.add(const Duration(minutes: 1)),
      );
      repo.onLatest = (_) async => message;
      serve([_room('a', minute: 2, last: 'm1')]);

      repo.emit('a', MessageReceived('a', message));
      repo.emit('a', MessageReceived('a', message));
      await wait(afterThrottle);

      expect(state().items.single.unreadCount, 1);
      expect(state().items.single.lastMessage?.preview, 'hi');
    });

    test('a response older than the live message does not count it', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      repo.emit(
        'a',
        MessageReceived(
          'a',
          textMessage('m1', sentAt: _t0.add(const Duration(minutes: 1))),
        ),
      );
      await wait(afterThrottle);

      expect(state().items.single.unreadCount, 1);
      expect(state().items.single.lastMessage?.preview, 'hi');
    });

    test('messages missed offline are counted once', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      repo.onLatest = (_) async => textMessage('m2');
      serve([_room('a', minute: 5, last: 'm2')]);

      repo.global.add(const SocketReconnected());
      await wait();
      expect(state().items.single.unreadCount, 1);
      repo.global.add(const SocketReconnected());
      await wait();

      expect(state().items.single.unreadCount, 1);
    });

    test('own messages and read receipts never add unread', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      repo.onLatest = (_) async => textMessage('m1', senderId: 'me');
      serve([_room('a', minute: 5, last: 'm1')]);
      await notifier().refresh();
      await wait();
      // Only updatedAt moved, as after a mark-read.
      serve([_room('a', minute: 9, last: 'm1')]);
      await notifier().refresh();
      await wait();

      expect(state().items.single.unreadCount, 0);
    });

    test('search and view changes keep counts', () async {
      repo.onList = (query, _, filter) async => ConversationPage(
        items: query == 'zzz' || filter == ChatRoomFilter.archived
            ? const []
            : [_room('a', last: 'm0')],
      );
      await start();
      repo.emit('a', MessageReceived('a', textMessage('m1')));
      expect(state().items, hasLength(1));
      await wait();
      notifier().updateSearch('zzz');
      await wait(afterDebounce);
      expect(state().items, isEmpty);
      notifier().updateSearch('');
      await wait(afterDebounce);
      notifier().selectFilter(ChatRoomFilter.archived);
      await wait();
      notifier().selectFilter(ChatRoomFilter.active);
      await wait();

      expect(state().items.single.unreadCount, 1);
    });

    test('relaunching does not inflate persisted counts', () async {
      serve([_room('a', minute: 1, last: 'm1')]);
      await start(prefs: {'unread_v1:me': '{"a":2}'});
      expect(state().items.single.unreadCount, 2);
      container.invalidate(conversationListProvider);
      await wait();

      expect(state().items.single.unreadCount, 2);
    });

    test('rebuilding right after a message keeps the new count', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      repo.emit('a', MessageReceived('a', textMessage('m1')));
      await wait(1);
      container.invalidate(conversationListProvider);
      await wait();

      expect(state().items.single.unreadCount, 1);
    });

    test('the open room stays at zero', () async {
      serve([_room('a', last: 'm0')]);
      await start();
      container.read(activeChatRoomProvider.notifier).state = 'a';
      repo.emit('a', MessageReceived('a', textMessage('m1')));
      await wait();

      expect(state().items.single.unreadCount, 0);
    });
  });

  group('archived', () {
    test('each view asks for and shows only its own rooms', () async {
      final archived = _room('old', status: ChatRoomStatus.archived);
      // Even if the server ignores the filter.
      serve([_room('a'), archived]);
      await start();
      expect(state().items.single.id, 'a');
      notifier().selectFilter(ChatRoomFilter.archived);
      await wait();

      expect(state().items.single.id, 'old');
      expect(repo.calls, containsAll(['list:1:active:', 'list:1:archived:']));
    });

    test('a live archive moves the room out of Chats', () async {
      serve([_room('client', booking: '1', type: _client), _room('dm')]);
      await start();
      repo.emit('client', const RoomStatusChanged('client', 'archived'));
      await wait(1);

      expect(state().items.single.id, 'dm');
    });

    test('read-only rooms stay in Chats', () async {
      serve([_room('a', status: ChatRoomStatus.readOnly)]);
      await start();

      expect(state().items, hasLength(1));
    });
  });

  test('previews are fetched only for new or changed rooms', () async {
    serve([_room('a', last: 'm0'), _room('b', last: 'n0')]);
    repo.onLatest = (id) async => textMessage('$id-latest');
    await start();
    serve([_room('a', last: 'm0'), _room('b', minute: 1, last: 'n1')]);
    await notifier().refresh();
    await wait();

    expect(repo.count('latest:a'), 1);
    expect(repo.count('latest:b'), 2);
  });

  test('a failed pull to refresh does not block the next page', () async {
    var fail = false;
    repo.onList = (_, page, _) async {
      if (fail && page == 1) throw Exception('offline');
      return ConversationPage(items: [_room('p$page')], hasMore: page == 1);
    };
    await start();
    fail = true;
    await notifier().refresh();
    expect(state().errorMessage, isNotNull);
    await notifier().loadMore();

    expect(state().visibleIds, ['p1', 'p2']);
  });
}
