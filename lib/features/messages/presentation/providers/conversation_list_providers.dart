import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/core_providers.dart';
import '../../data/local/unread_store.dart';
import '../../domain/entities/conversation.dart';
import '../../domain/entities/message.dart';
import '../../domain/entities/shoot_chat.dart';
import '../../domain/events/chat_socket_event.dart';
import '../../domain/util/conversation_sort.dart';
import 'active_chat_room_provider.dart';
import 'messages_repository_provider.dart';

const Duration kConversationSearchDebounce = Duration(milliseconds: 250);

/// Coalesces bursts of socket-driven list refreshes (e.g. many messages
/// arriving back-to-back). 500ms is short enough to feel live but long
/// enough to batch chatter.
const Duration kConversationRefreshThrottle = Duration(milliseconds: 500);

@immutable
class ConversationListState {
  final String query;
  final ChatRoomFilter filter;

  /// Every room seen this session, across views, pages and searches.
  final Map<String, Conversation> rooms;

  /// Rooms returned for the current view and query, in server order.
  final List<String> visibleIds;
  final bool isLoading;
  final bool isLoadingMore;
  final bool loadMoreFailed;
  final bool hasMore;
  final String? errorMessage;

  const ConversationListState({
    this.query = '',
    this.filter = ChatRoomFilter.active,
    this.rooms = const {},
    this.visibleIds = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.loadMoreFailed = false,
    this.hasMore = false,
    this.errorMessage,
  });

  /// Inbox rows for the current view, newest activity first.
  List<Conversation> get items => sortConversationsByActivityDesc([
    for (final id in visibleIds)
      if (rooms[id] case final room? when filter.matches(room.status)) room,
  ]);

  ConversationListState copyWith({
    String? query,
    ChatRoomFilter? filter,
    Map<String, Conversation>? rooms,
    List<String>? visibleIds,
    bool? isLoading,
    bool? isLoadingMore,
    bool? loadMoreFailed,
    bool? hasMore,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ConversationListState(
      query: query ?? this.query,
      filter: filter ?? this.filter,
      rooms: rooms ?? this.rooms,
      visibleIds: visibleIds ?? this.visibleIds,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
      hasMore: hasMore ?? this.hasMore,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ConversationListNotifier extends Notifier<ConversationListState>
    with WidgetsBindingObserver {
  Timer? _debounce;
  Timer? _refreshThrottle;
  StreamSubscription<ChatSocketEvent>? _eventsSub;

  String? _selfUserId;

  /// Client-owned unread counts, persisted via [_store]. Never pruned when a
  /// response omits a room: searches, pages and the other view all do that.
  final Map<String, int> _localUnread = {};

  /// Newest message already reflected in [_localUnread], per room.
  final Map<String, String> _countedMessageId = {};

  /// Rooms whose server count has been taken into account this session. A live
  /// message can arrive for a room before the list has loaded it.
  final Set<String> _serverSeen = {};

  /// Newest live message per room. Lets a refresh that started before the
  /// message be recognised as stale.
  final Map<String, Message> _lastInbound = {};

  /// Rooms whose newest message changed without a live event. Resolved once
  /// the message is fetched and its sender is known.
  final Set<String> _uncountedRooms = {};

  /// CP and internal rooms the backend returned. Their live messages must not
  /// create counts.
  final Set<String> _hiddenRoomIds = {};

  /// Message id (or timestamp) each preview was fetched for.
  final Map<String, String> _previewKeys = {};

  bool _hydratedFromDisk = false;
  UnreadStore? _store;

  /// Latest-wins token for page-1 requests.
  int _refreshRequest = 0;

  /// Bumped whenever the visible list is replaced; cancels pending pages.
  int _listVersion = 0;
  int _nextPage = 2;

  /// The next successful refresh replaces the list instead of merging page 1.
  bool _replaceOnRefresh = true;

  @override
  ConversationListState build() {
    final repo = ref.read(messagesRepositoryProvider);
    ref.onDispose(() {
      _debounce?.cancel();
      _refreshThrottle?.cancel();
      _eventsSub?.cancel();
      _store?.dispose();
      WidgetsBinding.instance.removeObserver(this);
    });
    _eventsSub = repo.globalEvents().listen(_onGlobalEvent);
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_bootstrap);
    return const ConversationListState(isLoading: true);
  }

  /// Persisted counts must be in memory before the first [_reconcile].
  Future<void> _bootstrap() async {
    try {
      final user = await ref.read(sessionStoreProvider).readUser();
      _selfUserId = user?.id;
      if (_selfUserId?.isNotEmpty ?? false) {
        final store = UnreadStore(_selfUserId!);
        _localUnread.addAll(await store.load());
        if (!ref.mounted) return;
        _store = store;
      }
    } catch (e) {
      debugPrint('conv bootstrap session read failed: $e');
    }
    if (!ref.mounted) return;
    _hydratedFromDisk = true;
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The socket may still be reconnecting, so catch up over REST.
    if (state == AppLifecycleState.resumed) {
      unawaited(refresh(replace: false));
    }
  }

  bool _isMine(Message message) {
    final self = _selfUserId;
    return self != null && self.isNotEmpty && message.senderId == self;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Socket events
  // ═══════════════════════════════════════════════════════════════════════

  void _onGlobalEvent(ChatSocketEvent event) {
    switch (event) {
      case ChatRoomCreated(:final conversation):
        _handleChatRoomCreated(conversation);
      case MessageReceived(:final conversationId, :final message):
        _handleInbound(conversationId, message);
        _scheduleRefresh();
      case MessageEdited(:final conversationId):
      case MessageDeleted(:final conversationId):
        _previewKeys.remove(conversationId);
        _scheduleRefresh();
      case RoomStatusChanged(:final conversationId, :final status):
        final room = state.rooms[conversationId];
        if (room != null) {
          _putRoom(room.copyWith(status: ChatRoomStatus.parse(status)));
        }
        _scheduleRefresh();
      case RoomPreviewUpdated():
      case ParticipantsChanged():
      case NotificationReceived():
        _scheduleRefresh();
      case SocketReconnected():
        // Bypass the throttle so messages missed offline surface at once.
        unawaited(refresh(replace: false));
      case SocketErrored():
        // Throttled at the socket source, so this is one banner per outage.
        state = state.copyWith(errorMessage: 'Connection lost. Reconnecting…');
      case _:
        break;
    }
  }

  void _handleChatRoomCreated(Conversation created) {
    final reconciled = _reconcile([created]).firstOrNull;
    if (reconciled == null) {
      if (state.rooms.containsKey(created.id)) removeRoom(created.id);
      return;
    }
    state = state.copyWith(
      rooms: {...state.rooms, reconciled.id: reconciled},
      visibleIds:
          state.query.isEmpty && !state.visibleIds.contains(reconciled.id)
          ? [reconciled.id, ...state.visibleIds]
          : null,
    );
    _persist();
  }

  void _handleInbound(String roomId, Message message) {
    if (_hiddenRoomIds.contains(roomId)) return;
    // A refresh may have listed this message first without counting it yet.
    final alreadyCounted =
        _countedMessageId[roomId] == message.id &&
        !_uncountedRooms.contains(roomId);
    final isMine = _isMine(message);
    if (!alreadyCounted &&
        !isMine &&
        ref.read(activeChatRoomProvider) != roomId) {
      _localUnread[roomId] = (_localUnread[roomId] ?? 0) + 1;
    }
    _countedMessageId[roomId] = message.id;
    _lastInbound[roomId] = message;
    _uncountedRooms.remove(roomId);

    final room = state.rooms[roomId];
    if (room != null) {
      _previewKeys[roomId] = message.id;
      _putRoom(
        room.copyWith(
          unreadCount: _localUnread[roomId] ?? 0,
          lastMessage: _preview(message),
          updatedAt: message.sentAt,
          lastMessageId: message.id,
        ),
      );
    }
    _persist();
  }

  void _putRoom(Conversation room) {
    state = state.copyWith(rooms: {...state.rooms, room.id: room});
  }

  void _scheduleRefresh() {
    if (_refreshThrottle?.isActive ?? false) return;
    _refreshThrottle = Timer(
      kConversationRefreshThrottle,
      () => refresh(replace: false),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Loading
  // ═══════════════════════════════════════════════════════════════════════

  /// Reloads page 1. With [replace] the list restarts from that page;
  /// otherwise it is merged on top so scrolled pages stay in place.
  Future<void> refresh({bool replace = true}) async {
    _refreshThrottle?.cancel();
    _refreshThrottle = null;
    if (replace) _replaceOnRefresh = true;
    final request = ++_refreshRequest;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final page = await ref
          .read(messagesRepositoryProvider)
          .listConversations(query: state.query, filter: state.filter);
      if (!ref.mounted || request != _refreshRequest) return;

      final fetched = _reconcile(page.items);
      final pageIds = [for (final room in fetched) room.id];
      // A room can turn out to be hidden after it was first listed.
      final rooms = {...state.rooms}
        ..removeWhere((id, _) => _hiddenRoomIds.contains(id));
      final complete = !page.hasMore;
      if (complete && state.query.isEmpty) {
        // The whole view fits in this response, so anything missing from it
        // was removed or moved to the other view.
        rooms.removeWhere(
          (id, room) =>
              state.filter.matches(room.status) && !pageIds.contains(id),
        );
      }
      for (final room in fetched) {
        rooms[room.id] = room;
      }

      if (_replaceOnRefresh || complete) {
        _replaceOnRefresh = false;
        _listVersion++;
        _nextPage = 2;
        state = state.copyWith(
          rooms: rooms,
          visibleIds: pageIds,
          hasMore: page.hasMore,
          isLoading: false,
          isLoadingMore: false,
          loadMoreFailed: false,
        );
      } else {
        final seen = pageIds.toSet();
        state = state.copyWith(
          rooms: rooms,
          visibleIds: [
            ...pageIds,
            for (final id in state.visibleIds)
              if (!seen.contains(id) && rooms.containsKey(id)) id,
          ],
          isLoading: false,
        );
      }
      _persist();
      unawaited(_hydratePreviews(fetched));
    } catch (e, st) {
      if (!ref.mounted || request != _refreshRequest) return;
      debugPrint('Conversations refresh failed: $e\n$st');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load conversations',
      );
    }
  }

  /// Appends the next page of the current view.
  Future<void> loadMore() async {
    if (!state.hasMore || state.isLoadingMore) return;
    // The list is about to restart from page 1.
    if (_replaceOnRefresh && state.isLoading) return;
    final version = _listVersion;
    state = state.copyWith(isLoadingMore: true, loadMoreFailed: false);
    try {
      final page = await ref
          .read(messagesRepositoryProvider)
          .listConversations(
            query: state.query,
            page: _nextPage,
            filter: state.filter,
          );
      if (!ref.mounted || version != _listVersion) return;
      _nextPage++;
      final fetched = _reconcile(page.items);
      final seen = state.visibleIds.toSet();
      state = state.copyWith(
        rooms: {
          for (final MapEntry(key: id, value: room) in state.rooms.entries)
            if (!_hiddenRoomIds.contains(id)) id: room,
          for (final room in fetched) room.id: room,
        },
        visibleIds: [
          for (final id in state.visibleIds)
            if (!_hiddenRoomIds.contains(id)) id,
          for (final room in fetched)
            if (seen.add(room.id)) room.id,
        ],
        hasMore: page.hasMore,
        isLoadingMore: false,
      );
      _persist();
      unawaited(_hydratePreviews(fetched));
    } catch (e, st) {
      if (!ref.mounted || version != _listVersion) return;
      debugPrint('Conversations next page failed: $e\n$st');
      state = state.copyWith(isLoadingMore: false, loadMoreFailed: true);
    }
  }

  /// Drops rooms this user must not see, then overlays client-owned unread
  /// counts and known previews onto the rest.
  List<Conversation> _reconcile(List<Conversation> serverRooms) {
    final active = ref.read(activeChatRoomProvider);
    final result = <Conversation>[];
    for (final room in serverRooms) {
      final id = room.id;
      if (!room.isVisible) {
        _hiddenRoomIds.add(id);
        _localUnread.remove(id);
        continue;
      }
      _hiddenRoomIds.remove(id);
      final local = _localUnread[id];
      final counted = _countedMessageId[id];
      final newestId = room.lastMessageId;
      final inboundAt = _lastInbound[id]?.sentAt;
      // Requested before the latest live message arrived.
      final isStale =
          inboundAt != null &&
          room.updatedAt != null &&
          room.updatedAt!.isBefore(inboundAt);

      if (active == id) {
        _localUnread[id] = 0;
      } else if (local == null) {
        _localUnread[id] = room.unreadCount;
      } else if (!_serverSeen.contains(id)) {
        // First sight since launch: the local count may miss messages that
        // arrived while the app was closed.
        _localUnread[id] = math.max(local, room.unreadCount);
      } else if (!isStale && newestId != null && newestId != counted) {
        _uncountedRooms.add(id);
      }
      _serverSeen.add(id);
      if (!isStale && newestId != null) {
        _countedMessageId[id] = newestId;
      } else {
        // Marks the room as seen even when the server omits the message id.
        _countedMessageId.putIfAbsent(id, () => newestId ?? '');
      }

      final known = state.rooms[id];
      final keepPreview =
          (room.lastMessage?.preview.isEmpty ?? true) &&
          (known?.lastMessage?.preview.isNotEmpty ?? false);
      result.add(
        room.copyWith(
          unreadCount: _localUnread[id],
          lastMessage: keepPreview ? known!.lastMessage : null,
        ),
      );
    }
    return result;
  }

  /// `/rooms` returns the last message as an id only, so fetch its text for
  /// rooms that are new or whose last message changed.
  Future<void> _hydratePreviews(List<Conversation> rooms) async {
    final repo = ref.read(messagesRepositoryProvider);
    final pending = <(Conversation, String)>[
      for (final room in rooms)
        if (room.lastMessageId ?? room.updatedAt?.toIso8601String() ?? ''
            case final key when _previewKeys[room.id] != key)
          (room, key),
    ];
    if (pending.isEmpty) return;
    for (final (room, key) in pending) {
      _previewKeys[room.id] = key;
    }

    final messages = <String, Message>{};
    await Future.wait([
      for (final (room, key) in pending)
        () async {
          try {
            final message = await repo.fetchLatestMessage(room.id);
            if (message != null) messages[room.id] = message;
          } catch (e, st) {
            debugPrint('Latest message failed for ${room.id}: $e\n$st');
            // Forget the key so the next refresh tries again.
            if (_previewKeys[room.id] == key) _previewKeys.remove(room.id);
          }
        }(),
    ]);
    if (!ref.mounted || messages.isEmpty) return;

    final active = ref.read(activeChatRoomProvider);
    final next = {...state.rooms};
    for (final MapEntry(key: id, value: message) in messages.entries) {
      final room = next[id];
      if (room == null) continue;
      final inbound = _lastInbound[id];
      final superseded =
          inbound != null &&
          inbound.id != message.id &&
          !message.sentAt.isAfter(inbound.sentAt);

      if (_uncountedRooms.remove(id) &&
          !superseded &&
          inbound?.id != message.id &&
          active != id &&
          !_isMine(message)) {
        final serverCount = rooms
            .firstWhere((r) => r.id == id, orElse: () => room)
            .unreadCount;
        _localUnread[id] = math.max(serverCount, (_localUnread[id] ?? 0) + 1);
      }
      next[id] = room.copyWith(
        unreadCount: _localUnread[id],
        lastMessage: superseded ? null : _preview(message),
      );
    }
    state = state.copyWith(rooms: next);
    _persist();
  }

  ConversationPreview _preview(Message message) => ConversationPreview(
    preview: _previewText(message),
    sentAt: message.sentAt,
    fromMe: _isMine(message),
  );

  String _previewText(Message m) {
    if (m.isDeleted) return 'This message was deleted';
    switch (m.type) {
      case MessageType.text:
        return (m.body ?? '').trim();
      case MessageType.image:
        return 'Photo';
      case MessageType.file:
        if (m.file?.isAudio ?? false) return 'Voice message';
        if (m.file?.isImage ?? false) return 'Photo';
        final name = m.file?.name ?? '';
        return name.isNotEmpty ? name : 'Attachment';
      case MessageType.system:
        return m.body ?? '';
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Commands
  // ═══════════════════════════════════════════════════════════════════════

  void updateSearch(String query) {
    // Set isLoading now so the empty state does not flash during the debounce.
    _replaceOnRefresh = true;
    _listVersion++;
    _refreshRequest++;
    state = state.copyWith(
      query: query,
      isLoading: true,
      isLoadingMore: false,
      loadMoreFailed: false,
      hasMore: false,
    );
    _debounce?.cancel();
    _debounce = Timer(kConversationSearchDebounce, refresh);
  }

  /// Switches between Chats and Archived chats, keeping the search text.
  void selectFilter(ChatRoomFilter filter) {
    if (filter == state.filter) return;
    _debounce?.cancel();
    _listVersion++;
    state = state.copyWith(
      filter: filter,
      // Show what is already known while the view loads.
      visibleIds: state.query.isEmpty ? state.rooms.keys.toList() : const [],
      hasMore: false,
      isLoadingMore: false,
      loadMoreFailed: false,
    );
    unawaited(refresh());
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  /// Zeroes one room's badge. [upToMessageId] is the newest message read, so
  /// a later refresh does not count it as new.
  void clearUnread(String roomId, {String? upToMessageId}) {
    _localUnread[roomId] = 0;
    _uncountedRooms.remove(roomId);
    _serverSeen.add(roomId);
    if (upToMessageId != null) _countedMessageId[roomId] = upToMessageId;
    final room = state.rooms[roomId];
    if (room != null && room.unreadCount != 0) {
      _putRoom(room.copyWith(unreadCount: 0));
    }
    _persist();
  }

  /// Drops a room the user can no longer access.
  void removeRoom(String roomId) {
    _localUnread.remove(roomId);
    _serverSeen.remove(roomId);
    _countedMessageId.remove(roomId);
    _lastInbound.remove(roomId);
    _uncountedRooms.remove(roomId);
    _previewKeys.remove(roomId);
    state = state.copyWith(
      rooms: {...state.rooms}..remove(roomId),
      visibleIds: [
        for (final id in state.visibleIds)
          if (id != roomId) id,
      ],
    );
    _persist();
  }

  void _persist() {
    if (!_hydratedFromDisk) return;
    _store?.save(_localUnread);
  }
}

final conversationListProvider =
    NotifierProvider.autoDispose<
      ConversationListNotifier,
      ConversationListState
    >(ConversationListNotifier.new);
