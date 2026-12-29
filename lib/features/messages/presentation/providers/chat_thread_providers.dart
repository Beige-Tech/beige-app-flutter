import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../config/env.dart';
import '../../../../core/network/exceptions/app_exception.dart';
import '../../../../core/providers/core_providers.dart';
import '../../../../core/session/session_store.dart';
import '../../domain/entities/chat_details.dart';
import '../../domain/entities/chat_thread.dart';
import '../../domain/entities/message.dart';
import '../../domain/entities/participant.dart';
import '../../domain/entities/shoot_chat.dart';
import '../../domain/events/chat_socket_event.dart';
import 'active_chat_room_provider.dart';
import 'chat_drafts_provider.dart';
import 'conversation_list_providers.dart';
import 'messages_repository_provider.dart';

/// Backend `profile_image` may arrive as a CloudFront key (e.g.
/// `profile_photo_5.jpg`) or a fully-qualified URL. Prefix with [Env.imageUrl]
/// only when relative.
String? _absoluteAvatar(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  if (raw.startsWith('http')) return raw;
  return '${Env.imageUrl}$raw';
}

/// Resolves the session user against the room's participant list, falling
/// back to the message thread itself. Tries id match (cheap, exact), then
/// email (unique, stable across name edits), then case-insensitive name —
/// first against [participants], then against [messages] by sender name.
///
/// The message-thread pass is critical for 1-1 rooms where the backend's
/// `participants` block lists only the peer; without it, own messages
/// render on the wrong side until the user sends a new message (which
/// reveals the canonical sender id via `sendText`).
String? _resolveSelfId({
  required List<Participant> participants,
  required List<Message> messages,
  required String? currentUserId,
  required String? email,
  required String? name,
}) {
  if (currentUserId != null && currentUserId.isNotEmpty) {
    for (final p in participants) {
      if (p.id == currentUserId) return p.id;
    }
  }
  final normalizedEmail = email?.trim().toLowerCase();
  if (normalizedEmail != null && normalizedEmail.isNotEmpty) {
    for (final p in participants) {
      if ((p.email?.trim().toLowerCase() ?? '') == normalizedEmail) {
        return p.id;
      }
    }
  }
  final normalizedName = name?.trim().toLowerCase();
  if (normalizedName != null && normalizedName.isNotEmpty) {
    for (final p in participants) {
      if (p.name.trim().toLowerCase() == normalizedName) return p.id;
    }
    for (final m in messages) {
      if (m.senderId.isEmpty) continue;
      if (m.senderName.trim().toLowerCase() == normalizedName) {
        return m.senderId;
      }
    }
  }
  // Last-resort id elimination: backend `participants.items` often lists only
  // the peer in 1-1 rooms. Any senderId in the thread that isn't a known
  // peer is us. Works without trusting session name/email at all.
  // Never guess in a group, where the unlisted sender can be someone who was
  // removed from the room, or when the participants did not load.
  if (participants.length != 1) return null;
  final peerIds = participants.map((p) => p.id).toSet();
  final candidates = <String>{
    for (final m in messages)
      if (m.senderId.isNotEmpty && !peerIds.contains(m.senderId)) m.senderId,
  };
  if (candidates.length == 1) return candidates.first;
  return null;
}

/// Why a thread has nothing to show.
enum ChatThreadFailure {
  /// 403: the user lost access.
  forbidden,

  /// 404: the room is gone.
  notFound,

  /// A CP Chat or internal room, which this app never shows.
  unavailable,

  /// 503, offline and everything else worth retrying.
  retryable,
}

@immutable
class ChatThreadState {
  final List<Message> messages;
  final bool isLoading;
  final String? errorMessage;
  final bool peerTyping;
  final bool peerOnline;
  final bool isRecording;
  final String? currentUserId;

  /// Canonical sender directory keyed by participant id (from
  /// `participants.items` in chat details). Bubbles resolve name, role, and
  /// avatar by matching `message.senderId` against this map — message payloads
  /// may omit/stale these fields, participants are the source of truth.
  final Map<String, Participant> participantsById;
  final String? peerName;
  final String? peerAvatarUrl;
  final String? peerRole;

  /// Message the composer will quote in the next send. Set via
  /// `setReplyTarget`, cleared via `clearReply` or after successful send.
  final Message? replyTarget;

  final ChatThreadFailure? failure;

  /// Page cursor for older messages; null when the start was reached.
  final String? nextCursor;
  final bool isLoadingOlder;

  /// False until participants load, so the UI never shows a wrong count.
  final bool participantsLoaded;

  /// Increments when the server refuses an action. The notifier re-checks
  /// access and [status] by itself.
  final int accessDenials;

  /// The last [ChatThreadNotifier.loadOlder] failed. Offer a retry instead of
  /// loading again on scroll.
  final bool loadOlderFailed;

  /// Live, so it changes if the chat is archived while open.
  final ChatRoomStatus status;

  /// Opened by id alone and not identified yet.
  final bool isResolvingRoom;

  /// Joining failed after every retry. History and sending still work.
  final bool liveUpdatesUnavailable;

  bool get hasOlder => nextCursor != null;

  /// Show the composer only when true. When false and [status] itself cannot
  /// send, show the view-only notice.
  bool get canSend => !isResolvingRoom && failure == null && status.canSend;

  /// The chat is closed to this user, and retrying cannot help.
  bool get isUnavailable =>
      failure != null && failure != ChatThreadFailure.retryable;

  const ChatThreadState({
    this.messages = const [],
    this.isLoading = false,
    this.errorMessage,
    this.peerTyping = false,
    this.peerOnline = false,
    this.isRecording = false,
    this.currentUserId,
    this.participantsById = const {},
    this.peerName,
    this.peerAvatarUrl,
    this.peerRole,
    this.replyTarget,
    this.failure,
    this.nextCursor,
    this.isLoadingOlder = false,
    this.participantsLoaded = false,
    this.accessDenials = 0,
    this.loadOlderFailed = false,
    this.status = ChatRoomStatus.active,
    this.isResolvingRoom = false,
    this.liveUpdatesUnavailable = false,
  });

  ChatThreadState copyWith({
    List<Message>? messages,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
    bool? peerTyping,
    bool? peerOnline,
    bool? isRecording,
    String? currentUserId,
    Map<String, Participant>? participantsById,
    String? peerName,
    String? peerAvatarUrl,
    String? peerRole,
    Message? replyTarget,
    bool clearReplyTarget = false,
    ChatThreadFailure? failure,
    bool clearFailure = false,
    String? nextCursor,
    bool clearNextCursor = false,
    bool? isLoadingOlder,
    bool? participantsLoaded,
    int? accessDenials,
    bool? loadOlderFailed,
    ChatRoomStatus? status,
    bool? isResolvingRoom,
    bool? liveUpdatesUnavailable,
  }) {
    return ChatThreadState(
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      peerTyping: peerTyping ?? this.peerTyping,
      peerOnline: peerOnline ?? this.peerOnline,
      isRecording: isRecording ?? this.isRecording,
      currentUserId: currentUserId ?? this.currentUserId,
      participantsById: participantsById ?? this.participantsById,
      peerName: peerName ?? this.peerName,
      peerAvatarUrl: peerAvatarUrl ?? this.peerAvatarUrl,
      peerRole: peerRole ?? this.peerRole,
      replyTarget: clearReplyTarget ? null : (replyTarget ?? this.replyTarget),
      failure: clearFailure ? null : (failure ?? this.failure),
      nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
      isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
      participantsLoaded: participantsLoaded ?? this.participantsLoaded,
      accessDenials: accessDenials ?? this.accessDenials,
      loadOlderFailed: loadOlderFailed ?? this.loadOlderFailed,
      status: status ?? this.status,
      isResolvingRoom: isResolvingRoom ?? this.isResolvingRoom,
      liveUpdatesUnavailable:
          liveUpdatesUnavailable ?? this.liveUpdatesUnavailable,
    );
  }
}

class ChatThreadNotifier extends Notifier<ChatThreadState> {
  ChatThreadNotifier(this.arg);

  static const String _localPrefix = 'local_';

  final String arg;

  bool _hydrated = false;
  bool _catchingUp = false;

  /// A join was confirmed while a fetch was running, so its result may miss
  /// messages sent just before the join.
  bool _catchUpAgain = false;

  /// Whether this room's join must carry a ticket. Null until the room is
  /// identified; nothing is joined, fetched or marked read before that.
  bool? _requiresTicket;

  /// Sends that failed, by local id. Returned to the
  /// draft when the screen closes, since the message list goes with it.
  final Map<String, ({String body, Message? replyTo})> _unsent = {};

  late ChatDrafts _drafts;

  /// Session identity, read before anything is shown.
  UserSnapshot? _user;

  /// The screen publishes which room is visible; this notifier owns the
  /// socket join for as long as the screen exists.
  @override
  ChatThreadState build() {
    final repo = ref.read(messagesRepositoryProvider);
    _drafts = ref.read(chatDraftsProvider);
    final eventSubs = [
      repo.events(arg).listen(_onEvent),
      // Not tied to a room, so it only arrives on the global stream.
      repo.globalEvents().listen((event) {
        if (event is SocketReconnected && _requiresTicket != null) {
          unawaited(_loadDetails(checkAccess: true));
        }
      }),
    ];
    ref.onDispose(() {
      for (final sub in eventSubs) {
        sub.cancel();
      }
      if (_requiresTicket != null) unawaited(repo.exitRoom(arg));
      _restoreFailed();
    });

    // Also keeps the inbox alive so counts and previews have somewhere to go.
    ref.listen(conversationListProvider.select((s) => s.rooms[arg]?.status), (
      _,
      status,
    ) {
      if (status != null) _setStatus(status);
    });
    final known = ref.read(conversationListProvider).rooms[arg];
    if (known != null) _requiresTicket = known.isShootRoom;

    Future.microtask(_open);
    return ChatThreadState(
      isLoading: true,
      isResolvingRoom: known == null,
      status: known?.status ?? ChatRoomStatus.active,
      replyTarget: _drafts.readReply(arg),
    );
  }

  /// Loads the chat again after a failure.
  Future<void> reload() async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true, clearFailure: true);
    await _open();
  }

  Future<void> _open() async {
    if (!ref.mounted) return;
    // First, so own messages never appear on the other side.
    try {
      _user = await ref.read(sessionStoreProvider).readUser();
    } catch (e) {
      debugPrint('Chat session read failed: ${e.runtimeType}');
    }
    if (!ref.mounted) return;
    if (state.currentUserId == null) {
      state = state.copyWith(currentUserId: _user?.id);
    }
    if (_requiresTicket != null) {
      _join();
      return _hydrate(_loadDetails());
    }
    // Opened by id alone, as from a notification. The type decides whether
    // this user may see the room at all, so nothing else happens before it.
    try {
      final details = await ref
          .read(messagesRepositoryProvider)
          .fetchDetails(arg);
      if (!ref.mounted) return;
      if (!_applyDetails(details)) return;
      _requiresTicket = details.shootBookingId != null;
      state = state.copyWith(isResolvingRoom: false);
    } catch (e) {
      debugPrint('Room lookup failed for $arg: $e');
      _fail(_failureFor(e));
      return;
    }
    _join();
    await _hydrate(Future.value());
  }

  void _join() {
    final requiresTicket = _requiresTicket;
    if (requiresTicket == null) return;
    unawaited(
      ref
          .read(messagesRepositoryProvider)
          .joinConversation(arg, requiresTicket: requiresTicket),
    );
  }

  /// Loads the first page. [detailsFuture] must not fail.
  Future<void> _hydrate(Future<void> detailsFuture) async {
    try {
      final thread = await ref.read(messagesRepositoryProvider).fetchThread(arg);
      if (!ref.mounted || state.isUnavailable) return;
      // Show history before slower details; the merge keeps anything that
      // arrived over the socket meanwhile.
      _mergeLatest(thread, const {});
      _hydrated = true;
      _resolveSelf();
      state = state.copyWith(isLoading: false);
      if (state.messages.isNotEmpty) unawaited(markRead());

      await detailsFuture;
      if (!ref.mounted || state.isUnavailable) return;
      _resolveSelf();
      if (_catchUpAgain) unawaited(_catchUp());
    } catch (e, st) {
      if (!ref.mounted || state.isUnavailable) return;
      debugPrint('Chat thread hydrate failed: $e\n$st');
      _fail(_failureFor(e));
    }
  }

  /// The session may hold a different id than the chat uses, so match it
  /// against what has loaded so far.
  void _resolveSelf() {
    final resolved = _resolveSelfId(
      participants: state.participantsById.values.toList(),
      messages: state.messages,
      currentUserId: _user?.id,
      email: _user?.email,
      name: _user?.name,
    );
    if (resolved != null) state = state.copyWith(currentUserId: resolved);
  }

  /// Being able to send again, for example after an archived chat is
  /// reactivated, is a reason to retry a join that was refused.
  void _setStatus(ChatRoomStatus? status) {
    if (status == null || status == state.status) return;
    final rejoin = status.canSend && state.liveUpdatesUnavailable;
    state = state.copyWith(
      status: status,
      liveUpdatesUnavailable: rejoin ? false : null,
    );
    if (rejoin) _join();
  }

  /// Puts failed messages back into the draft, unless the user has already
  /// typed something else.
  void _restoreFailed() {
    if (_unsent.isEmpty || _drafts.read(arg).isNotEmpty) return;
    final failed = _unsent.values.toList();
    _drafts.write(arg, failed.map((m) => m.body).join('\n'));
    final replyTo = failed.first.replyTo;
    if (replyTo != null && _drafts.readReply(arg) == null) {
      _drafts.writeReply(arg, replyTo);
    }
  }

  static ChatThreadFailure _failureFor(Object error) => switch (error) {
    ForbiddenException() => ChatThreadFailure.forbidden,
    NotFoundException() => ChatThreadFailure.notFound,
    _ => ChatThreadFailure.retryable,
  };

  /// Loads participants and room identity. Best effort: messages still show
  /// without them. With [checkAccess] a refusal closes the chat.
  Future<void> _loadDetails({bool checkAccess = false}) async {
    try {
      final details = await ref
          .read(messagesRepositoryProvider)
          .fetchDetails(arg);
      if (ref.mounted) _applyDetails(details);
    } catch (e) {
      debugPrint('Failed to fetch chat details for $arg: $e');
      final failure = _failureFor(e);
      if (checkAccess && failure != ChatThreadFailure.retryable) _fail(failure);
    }
  }

  /// Returns false when this user must not see the room.
  bool _applyDetails(ChatDetails details) {
    if (!(details.shootChatType?.isVisibleToClient ?? true)) {
      _fail(ChatThreadFailure.unavailable);
      return false;
    }
    final contact = details.contact;
    final hasContact = contact.name.isNotEmpty;
    Participant? peer;
    if (!hasContact) {
      for (final p in details.participants) {
        if (p.id != state.currentUserId) {
          peer = p;
          break;
        }
      }
    }
    _setStatus(details.status);
    state = state.copyWith(
      participantsById: {for (final p in details.participants) p.id: p},
      participantsLoaded: true,
      peerName: hasContact ? contact.name : peer?.name,
      peerAvatarUrl: _absoluteAvatar(
        hasContact ? contact.avatarUrl : peer?.avatarUrl,
      ),
      peerRole: peer?.role,
    );
    return true;
  }

  /// Ends loading with [failure]. When the room is closed to this user, its
  /// history, draft and live updates go too.
  void _fail(ChatThreadFailure failure) {
    if (!ref.mounted) return;
    if (failure == ChatThreadFailure.retryable) {
      state = state.copyWith(isLoading: false, failure: failure);
      return;
    }
    if (_requiresTicket != null) {
      _requiresTicket = null;
      unawaited(ref.read(messagesRepositoryProvider).exitRoom(arg));
    }
    _hydrated = false;
    _unsent.clear();
    _drafts.clear(arg);
    ref.read(conversationListProvider.notifier).removeRoom(arg);
    state = state.copyWith(
      messages: const [],
      clearNextCursor: true,
      isLoading: false,
      isResolvingRoom: false,
      peerTyping: false,
      clearReplyTarget: true,
      failure: failure,
    );
  }

  /// Ids of server messages currently loaded.
  Set<String> get _serverIds => {
    for (final m in state.messages)
      if (!m.id.startsWith(_localPrefix)) m.id,
  };

  /// Merges the newest page, matching by message id. [knownIds] are the server
  /// messages loaded before the request: anything else arrived meanwhile and
  /// is always kept, but says nothing about whether history is continuous.
  void _mergeLatest(ChatThread thread, Set<String> knownIds) {
    final current = state.messages;
    final page = {for (final m in thread.messages) m.id: m};
    final overlaps = knownIds.any(page.containsKey);

    // More than a page was missed. Keeping the old messages would leave an
    // invisible hole, so restart from the newest page.
    final restart =
        _hydrated && knownIds.isNotEmpty && !overlaps && page.isNotEmpty;
    final kept = [
      for (final m in current)
        if (!page.containsKey(m.id) && (!restart || !knownIds.contains(m.id))) m,
    ];
    final merged = [...kept, ...thread.messages]
      ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    final resetCursor = !_hydrated || restart;
    state = state.copyWith(
      messages: merged,
      nextCursor: resetCursor ? thread.nextCursor : null,
      loadOlderFailed: resetCursor ? false : null,
      clearNextCursor: resetCursor && thread.nextCursor == null,
    );
  }

  /// Fetches messages missed while this room was not joined.
  Future<void> _catchUp() async {
    if (state.failure == ChatThreadFailure.retryable) return reload();
    if (!_hydrated || _catchingUp) {
      _catchUpAgain = true;
      return;
    }
    _catchingUp = true;
    _catchUpAgain = false;
    final knownIds = _serverIds;
    try {
      final thread = await ref.read(messagesRepositoryProvider).fetchThread(arg);
      if (!ref.mounted || state.isUnavailable) return;
      _mergeLatest(thread, knownIds);
      unawaited(markRead());
    } on ForbiddenException {
      _fail(ChatThreadFailure.forbidden);
    } on NotFoundException {
      _fail(ChatThreadFailure.notFound);
    } catch (e, st) {
      // Existing history stays usable; the next join or resume tries again.
      debugPrint('Chat catch-up failed: $e\n$st');
    } finally {
      _catchingUp = false;
    }
    if (_catchUpAgain && ref.mounted && _hydrated) await _catchUp();
  }

  /// Loads the previous page of history.
  Future<void> loadOlder() async {
    if (!_hydrated || state.isLoadingOlder || state.nextCursor == null) return;
    state = state.copyWith(isLoadingOlder: true, loadOlderFailed: false);
    try {
      final repo = ref.read(messagesRepositoryProvider);
      var added = 0;
      // Pages shift as messages arrive, so one can be entirely known already.
      while (added == 0 && state.nextCursor != null) {
        final requested = state.nextCursor;
        final thread = await repo.fetchThread(arg, cursor: requested);
        if (!ref.mounted) return;
        // A catch-up restarted the list while this page was loading.
        if (state.nextCursor != requested) break;
        final known = {for (final m in state.messages) m.id};
        final older = [
          for (final m in thread.messages)
            if (!known.contains(m.id)) m,
        ];
        added = older.length;
        state = state.copyWith(
          messages: [...older, ...state.messages],
          nextCursor: thread.nextCursor,
          clearNextCursor: thread.nextCursor == null,
        );
      }
      state = state.copyWith(isLoadingOlder: false);
    } catch (e, st) {
      if (!ref.mounted) return;
      debugPrint('Loading older messages failed: $e\n$st');
      state = state.copyWith(
        isLoadingOlder: false,
        loadOlderFailed: true,
      );
    }
  }

  /// The room came into view: first open, app resume, or return from another
  /// screen. Call after publishing it in [activeChatRoomProvider].
  void onVisible() {
    if (_requiresTicket == null || !_hydrated) {
      // Still opening, or closed. Opening marks the room read by itself.
      if (state.failure == ChatThreadFailure.retryable) unawaited(reload());
      return;
    }
    _clearTyping();
    if (state.messages.isNotEmpty) unawaited(markRead());
    // Another chat may have replaced this room's join, or it may have failed.
    _join();
    unawaited(_catchUp());
  }

  /// The matching "stopped" event is lost if it was sent while this room was
  /// not joined.
  void _clearTyping() {
    if (state.peerTyping) state = state.copyWith(peerTyping: false);
  }

  void _onEvent(ChatSocketEvent event) {
    if (state.isResolvingRoom || state.isUnavailable) return;
    switch (event) {
      case MessageReceived(:final conversationId, :final message)
          when conversationId == arg:
        // Dedupe — backend echoes our own POSTed messages back via socket.
        // `sendText` already swapped the optimistic placeholder with the
        // server's saved Message (same id) before this fires. If the id is
        // present, bump status only.
        final existing = state.messages.indexWhere((m) => m.id == message.id);
        if (existing >= 0) {
          final patched = [...state.messages];
          patched[existing] = patched[existing].copyWith(
            deliveryStatus: DeliveryStatus.delivered,
          );
          state = state.copyWith(messages: patched);
        } else {
          state = state.copyWith(
            messages: [...state.messages, message],
            peerTyping: false,
          );
          // Genuine inbound message (not our own echo) — flush read receipt.
          unawaited(markRead());
        }
      case MessageEdited(
            :final conversationId,
            :final messageId,
            :final newBody,
          )
          when conversationId == arg:
        state = state.copyWith(
          messages: [
            for (final m in state.messages)
              if (m.id == messageId)
                m.copyWith(body: newBody, isEdited: true)
              else
                m,
          ],
        );
      case MessageDeleted(:final conversationId, :final messageId)
          when conversationId == arg:
        state = state.copyWith(
          messages: [
            for (final m in state.messages)
              if (m.id == messageId) m.copyWith(isDeleted: true) else m,
          ],
        );
      case ReactionUpdated(
            :final conversationId,
            :final messageId,
            :final reactions,
          )
          when conversationId == arg:
        state = state.copyWith(
          messages: [
            for (final m in state.messages)
              if (m.id == messageId) m.copyWith(reactions: reactions) else m,
          ],
        );
      case TypingStarted(:final conversationId) when conversationId == arg:
        state = state.copyWith(peerTyping: true);
      case TypingStopped(:final conversationId) when conversationId == arg:
        state = state.copyWith(peerTyping: false);
      case PresenceChanged(:final isOnline):
        state = state.copyWith(peerOnline: isOnline);
      case RoomJoined(:final conversationId) when conversationId == arg:
        _clearTyping();
        state = state.copyWith(liveUpdatesUnavailable: false);
        unawaited(_catchUp());
      case RoomJoinFailed(:final conversationId) when conversationId == arg:
        _reportNoLiveUpdates();
      case ParticipantsChanged(:final conversationId) when conversationId == arg:
        unawaited(_loadDetails(checkAccess: true));
      case RoomJoinRefused(:final conversationId) when conversationId == arg:
        unawaited(_onJoinRefused());
      case RoomStatusChanged(:final conversationId, :final status)
          when conversationId == arg:
        _setStatus(ChatRoomStatus.parse(status));
      case SocketErrored():
        // Throttled at the socket source (≤1 per 30s until reconnect), so
        // surfacing here is a one-shot user-visible banner per outage.
        state = state.copyWith(errorMessage: 'Connection lost. Reconnecting…');
      case _:
        // Other events (read receipts, room preview, etc.) ignored here —
        // conversationListProvider handles preview refresh in its own scope.
        break;
    }
  }

  /// A refused ticket alone does not prove the user lost the room: the backend
  /// may not issue tickets to this account or for an archived chat. The room
  /// itself decides.
  Future<void> _onJoinRefused() async {
    await _loadDetails(checkAccess: true);
    if (ref.mounted && !state.isUnavailable) _reportNoLiveUpdates();
  }

  void _reportNoLiveUpdates() {
    // Once per outage, and not where nothing new can be sent anyway.
    final announce = !state.liveUpdatesUnavailable && state.status.canSend;
    state = state.copyWith(
      liveUpdatesUnavailable: true,
      errorMessage: announce
          ? 'Live updates are unavailable. Reopen the chat to retry.'
          : null,
    );
  }

  /// Sets/replaces the reply target. Composer picks it up via `state.replyTarget`.
  void setReplyTarget(Message m) {
    _drafts.writeReply(arg, m);
    state = state.copyWith(replyTarget: m);
  }

  /// Drops the reply target — called by composer's X button or after send.
  void clearReply() {
    _drafts.writeReply(arg, null);
    state = state.copyWith(clearReplyTarget: true);
  }

  /// Emoji reaction. POSTs `external-chat/messages/:id/reaction` and patches
  /// the target message's reactions map optimistically so the pill appears
  /// before the socket echo lands. On error, rolls back + surfaces a hint.
  Future<void> sendReaction(String messageId, String emoji) async {
    final selfId = state.currentUserId ?? '';
    state = state.copyWith(
      messages: [
        for (final m in state.messages)
          if (m.id == messageId)
            m.copyWith(reactions: _addReactor(m.reactions, emoji, selfId))
          else
            m,
      ],
    );
    try {
      await ref
          .read(messagesRepositoryProvider)
          .sendReaction(
            conversationId: arg,
            messageId: messageId,
            emoji: emoji,
          );
    } catch (e, st) {
      debugPrint('Send reaction failed: $e\n$st');
      if (!ref.mounted) return;
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (m.id == messageId)
              m.copyWith(reactions: _removeReactor(m.reactions, emoji, selfId))
            else
              m,
        ],
        errorMessage: 'Could not add reaction',
        accessDenials: _denialsAfter(e),
      );
    }
  }

  Map<String, Set<String>> _addReactor(
    Map<String, Set<String>> current,
    String emoji,
    String userId,
  ) {
    final next = <String, Set<String>>{
      for (final entry in current.entries) entry.key: {...entry.value},
    };
    next[emoji] = {...?next[emoji], userId};
    return next;
  }

  Map<String, Set<String>> _removeReactor(
    Map<String, Set<String>> current,
    String emoji,
    String userId,
  ) {
    final next = <String, Set<String>>{
      for (final entry in current.entries) entry.key: {...entry.value},
    };
    final set = next[emoji];
    if (set == null) return next;
    set.remove(userId);
    if (set.isEmpty) next.remove(emoji);
    return next;
  }

  Future<void> sendText(String body) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty || !state.canSend) return;

    // Snapshot the reply target so the optimistic bubble + POST use the same
    // id even if the user changes/clears it mid-flight.
    final replyTarget = state.replyTarget;
    final replyToId = replyTarget?.id;
    final replyPreview = replyTarget == null
        ? null
        : MessageReplyPreview(
            id: replyTarget.id,
            senderId: replyTarget.senderId,
            senderName: replyTarget.senderName,
            type: replyTarget.type,
            body: replyTarget.body,
            fileName: replyTarget.file?.name,
          );

    final localId = '$_localPrefix${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = Message(
      id: localId,
      senderId: 'user_me',
      senderName: 'Me',
      type: MessageType.text,
      body: trimmed,
      sentAt: DateTime.now(),
      deliveryStatus: DeliveryStatus.sending,
      replyToId: replyToId,
      replyTo: replyPreview,
    );
    _drafts.writeReply(arg, null);
    state = state.copyWith(
      messages: [...state.messages, optimistic],
      clearReplyTarget: true,
    );

    try {
      final saved = await ref
          .read(messagesRepositoryProvider)
          .sendText(arg, trimmed, replyToId: replyToId);
      if (!ref.mounted) return;
      // Backend's `sent_by` is the canonical sender id. Session may persist a
      // different id (e.g. crew_member_id vs user_id) — adopt the saved id so
      // `isMine` resolves correctly for this and any prior socket-echoed own
      // messages on the next rebuild.
      final selfId = saved.senderId.isNotEmpty
          ? saved.senderId
          : state.currentUserId;
      // Preserve the local reply preview if the server echo dropped it —
      // socket payload sometimes omits the expanded `replyTo` block.
      final merged = (saved.replyTo == null && replyPreview != null)
          ? Message(
              id: saved.id,
              senderId: saved.senderId,
              senderName: saved.senderName,
              type: saved.type,
              sentAt: saved.sentAt,
              body: saved.body,
              file: saved.file,
              isEdited: saved.isEdited,
              isDeleted: saved.isDeleted,
              replyToId: saved.replyToId ?? replyToId,
              replyTo: replyPreview,
              deliveryStatus: saved.deliveryStatus,
              reactions: saved.reactions,
            )
          : saved;
      final alreadyReceived = state.messages.any((m) => m.id == merged.id);
      if (alreadyReceived) {
        state = state.copyWith(
          currentUserId: selfId,
          messages: state.messages.where((m) => m.id != localId).toList(),
        );
      } else {
        state = state.copyWith(
          currentUserId: selfId,
          messages: [
            for (final m in state.messages)
              if (m.id == localId) merged else m,
          ],
        );
      }
    } catch (e, st) {
      debugPrint('Send text failed: $e\n$st');
      _unsent[localId] = (body: trimmed, replyTo: replyTarget);
      if (!ref.mounted) {
        _restoreFailed();
        return;
      }
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (m.id == localId)
              m.copyWith(deliveryStatus: DeliveryStatus.failed)
            else
              m,
        ],
        errorMessage: 'Could not send message',
        accessDenials: _denialsAfter(e),
      );
    }
  }

  /// Composer → backend pulse. Notifier wraps so the screen doesn't need a
  /// direct repository handle.
  void notifyTyping() => ref.read(messagesRepositoryProvider).notifyTyping(arg);

  void notifyStopTyping() =>
      ref.read(messagesRepositoryProvider).notifyStopTyping(arg);

  /// A refused action can mean the room was archived or access was removed, so
  /// look the room up again.
  int _denialsAfter(Object error) {
    if (_failureFor(error) == ChatThreadFailure.retryable) {
      return state.accessDenials;
    }
    unawaited(_loadDetails(checkAccess: true));
    return state.accessDenials + 1;
  }

  /// Marks the room read, but only while the user can actually see it. Called
  /// after async work, so visibility is checked here rather than by callers.
  Future<void> markRead() async {
    if (!ref.mounted ||
        state.isResolvingRoom ||
        state.failure != null ||
        ref.read(activeChatRoomProvider) != arg) {
      return;
    }
    // Clear the badge first; it must not wait for the request.
    final latestId = state.messages
        .where((m) => !m.id.startsWith(_localPrefix))
        .lastOrNull
        ?.id;
    ref
        .read(conversationListProvider.notifier)
        .clearUnread(arg, upToMessageId: latestId);
    try {
      await ref.read(messagesRepositoryProvider).markRead(arg, latestId ?? '');
    } catch (e, st) {
      // Read receipts are best-effort — never bubble to UI.
      debugPrint('Mark read failed: $e\n$st');
    }
  }

  /// Optimistic image/file send. Pipeline mirrors [sendText]: insert a
  /// `sending` placeholder, swap on POST. Backend echo dedupe in `_onEvent`
  /// handles the socket roundtrip.
  Future<void> sendAttachment({
    required String localPath,
    required String name,
    required String mimeType,
    required int sizeBytes,
  }) async {
    final localId = '$_localPrefix${DateTime.now().microsecondsSinceEpoch}';
    final isImage = mimeType.startsWith('image/');
    final optimistic = Message(
      id: localId,
      senderId: 'user_me',
      senderName: 'Me',
      type: isImage ? MessageType.image : MessageType.file,
      sentAt: DateTime.now(),
      file: MessageFile(
        url: localPath,
        name: name,
        mimeType: mimeType,
        sizeBytes: sizeBytes,
      ),
      deliveryStatus: DeliveryStatus.sending,
    );
    state = state.copyWith(messages: [...state.messages, optimistic]);

    try {
      final saved = await ref
          .read(messagesRepositoryProvider)
          .sendAttachment(
            arg,
            localPath: localPath,
            name: name,
            mimeType: mimeType,
            sizeBytes: sizeBytes,
          );
      if (!ref.mounted) return;
      final alreadyReceived = state.messages.any((m) => m.id == saved.id);
      if (alreadyReceived) {
        state = state.copyWith(
          messages: state.messages.where((m) => m.id != localId).toList(),
        );
      } else {
        state = state.copyWith(
          messages: [
            for (final m in state.messages)
              if (m.id == localId) saved else m,
          ],
        );
      }
    } on UnimplementedError {
      if (!ref.mounted) return;
      // Backend endpoint not live — strip the optimistic and surface a
      // user-facing notice without flagging the message as failed (would
      // imply a retry could work).
      state = state.copyWith(
        messages: state.messages.where((m) => m.id != localId).toList(),
        errorMessage: 'Attachments coming soon',
      );
    } catch (e, st) {
      debugPrint('Send attachment failed: $e\n$st');
      if (!ref.mounted) return;
      state = state.copyWith(
        messages: [
          for (final m in state.messages)
            if (m.id == localId)
              m.copyWith(deliveryStatus: DeliveryStatus.failed)
            else
              m,
        ],
        errorMessage: 'Could not send attachment',
      );
    }
  }

  void toggleRecording() {
    state = state.copyWith(isRecording: !state.isRecording);
  }

  Future<void> finishRecording(Duration duration) async {
    state = state.copyWith(isRecording: false);
    try {
      final saved = await ref
          .read(messagesRepositoryProvider)
          .sendAudio(arg, 'local://voice', duration);
      if (!ref.mounted) return;
      state = state.copyWith(messages: [...state.messages, saved]);
    } catch (e, st) {
      debugPrint('Send audio failed: $e\n$st');
      if (!ref.mounted) return;
      state = state.copyWith(errorMessage: 'Could not send voice note');
    }
  }

  void clearError() => state = state.copyWith(clearError: true);
}

final chatThreadProvider =
    NotifierProvider.autoDispose.family<
      ChatThreadNotifier,
      ChatThreadState,
      String
    >(ChatThreadNotifier.new);
