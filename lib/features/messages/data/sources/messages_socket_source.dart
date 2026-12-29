import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../../../../config/env.dart';
import '../../../../core/network/exceptions/app_exception.dart';
import '../../../../core/session/session_store.dart';
import '../../domain/entities/socket_ticket.dart';
import '../../domain/events/chat_socket_event.dart';
import '../dto/conversation_dto.dart';
import '../dto/message_dto.dart';

/// **Singleton** owner of the single `io.Socket` for the app session.
///
/// Multiplexes server events into per-room broadcast streams. Held alive by
/// the plain (non-`autoDispose`) `_socketMessagesSourceProvider` in
/// `messages_repository_provider.dart` — do not construct directly.
///
/// Transport + event taxonomy mirrors `web-chat-socket-reference.md`.
class MessagesSocketSource {
  MessagesSocketSource(
    this._session, {
    required Future<SocketTicket> Function(String roomId) fetchTicket,
    io.Socket Function(String url, Map<String, dynamic> options)? createSocket,
  }) : _fetchTicket = fetchTicket,
       _createSocket = createSocket ?? io.io;

  final SessionStore _session;

  /// Tickets are issued per user and room, and are never cached or reused.
  final Future<SocketTicket> Function(String roomId) _fetchTicket;

  final io.Socket Function(String url, Map<String, dynamic> options)
  _createSocket;

  io.Socket? _socket;
  UserSnapshot? _user;

  /// Coalesces socket-error emits during reconnect storms. `onConnectError`
  /// + `onError` can fire many times per second while the manager retries —
  /// we surface at most one [SocketErrored] per [_errorThrottleWindow].
  /// Cleared on every successful connect.
  bool _suppressErrors = false;
  Timer? _errorSuppressionTimer;
  static const Duration _errorThrottleWindow = Duration(seconds: 30);

  /// Tracks whether we've seen at least one successful connect. Used to
  /// distinguish "first connect" from "reconnect after drop" so we only
  /// broadcast [SocketReconnected] in the latter case.
  bool _hasConnectedBefore = false;
  bool _wasDisconnected = false;

  /// Per-room broadcast streams. Created by [events], removed when the last
  /// listener cancels. Independent of which room is joined.
  final Map<String, StreamController<ChatSocketEvent>> _roomControllers = {};

  /// The one room this client wants to be in: the server allows a single chat
  /// room per socket. Rejoined after every reconnect.
  ({String id, bool requiresTicket})? _wantedRoom;

  /// Identifies the newest join attempt. A slow ticket for a room the user
  /// has already left must never be sent.
  int _joinSeq = 0;
  int _failedJoins = 0;
  bool _awaitingJoinReply = false;
  Timer? _joinTimer;

  /// True from the start of a join until it is cancelled or gives up, so a
  /// repeated [joinRoom] for the same room does not start another.
  bool _isJoinedOrJoining = false;

  static const int _maxJoinAttempts = 3;
  static const Duration _joinRetryDelay = Duration(seconds: 1);

  /// How long to wait for `roomJoined` before assuming the join worked.
  static const Duration _joinReplyTimeout = Duration(seconds: 5);

  /// Bypasses per-room routing — receives every event regardless of room.
  /// Used by the conversation-list notifier for preview/unread refresh.
  final StreamController<ChatSocketEvent> _globalController =
      StreamController<ChatSocketEvent>.broadcast();

  /// Connect-once. Re-entrant safe — repeated calls after a successful
  /// connect are no-ops. Reads user + token from session on first call.
  Future<void> connect() async {
    if (_socket?.connected == true) return;
    if (_socket != null) {
      // Half-open from a previous failed attempt — clean before retry.
      _socket!.dispose();
      _socket = null;
    }

    final user = await _session.readUser();
    if (user == null) {
      // No session — caller (lifecycle provider) should not have called us.
      // Stay silent rather than throw; lifecycle will retry after login.
      return;
    }
    final token = await _session.readToken();
    _user = user;

    final options = io.OptionBuilder()
        .setPath('/socket.io')
        .setTransports(const ['websocket'])
        .setExtraHeaders({
          if (token != null && token.isNotEmpty) 'Authorization': token,
        })
        .setAuth({
          if (token != null && token.isNotEmpty) 'token': token,
          'userId': user.id,
          if (user.role != null) 'userRole': user.role,
        })
        .enableAutoConnect()
        .enableReconnection()
        .setReconnectionDelay(2000)
        .setReconnectionDelayMax(15000)
        // Force a fresh Manager on every call. `socket_io_client` caches
        // Managers by URL — after user A logout the disposed manager stays in
        // the cache, so user B's `io.io()` returns the broken instance and
        // never reconnects. `forceNew` bypasses the Manager cache.
        .enableForceNew()
        .build();
    final socket = _createSocket(Env.socketUrl, options);

    _socket = socket;
    _bindLifecycle(socket);
    _bindServerEvents(socket);
  }

  /// Makes [conversationId] the joined room, replacing any other. Safe to call
  /// before [connect] resolves: the join runs once the socket connects. Does
  /// nothing if the room is already joined or joining.
  Future<void> joinRoom(
    String conversationId, {
    bool requiresTicket = false,
  }) async {
    final wanted = (id: conversationId, requiresTicket: requiresTicket);
    final previous = _wantedRoom;
    if (previous == wanted && _isJoinedOrJoining) return;
    if (previous != null && previous.id != conversationId) {
      unawaited(leaveRoom(previous.id));
    }
    _wantedRoom = wanted;
    _failedJoins = 0;
    await _join();
  }

  /// Stops live events for the room. Its [events] stream stays open for
  /// listeners whose screen is still on the stack.
  Future<void> leaveRoom(String conversationId) async {
    if (_wantedRoom?.id == conversationId) {
      _wantedRoom = null;
      _cancelJoin();
    }
    _emit('leaveRoom', {'roomId': conversationId});
  }

  void _cancelJoin() {
    _joinSeq++;
    _isJoinedOrJoining = false;
    _awaitingJoinReply = false;
    _joinTimer?.cancel();
    _joinTimer = null;
  }

  Future<void> _join() async {
    _cancelJoin();
    final seq = _joinSeq;
    final room = _wantedRoom;
    final user = _user;
    // Not connected yet: `onConnect` runs this again.
    if (room == null || user == null || _socket?.connected != true) return;

    _isJoinedOrJoining = true;
    try {
      final ticket = room.requiresTicket ? await _fetchTicket(room.id) : null;
      if (seq != _joinSeq || _socket?.connected != true) return;
      _awaitingJoinReply = true;
      _joinTimer = Timer(_joinReplyTimeout, () => _onJoined(room.id));
      _emit('joinRoom', {
        'roomId': room.id,
        'userId': user.id,
        'userName': user.name ?? '',
        if (ticket != null) 'ticket': ticket.value,
      });
    } catch (e) {
      if (seq != _joinSeq) return;
      if (e is ForbiddenException || e is NotFoundException) {
        _wantedRoom = null;
        _cancelJoin();
        _fan(room.id, RoomJoinRefused(room.id));
        return;
      }
      // Type only: never risk logging a ticket.
      debugPrint(
        '[sock] ticket request failed room=${room.id} (${e.runtimeType})',
      );
      _retryJoin(room.id);
    }
  }

  void _onJoined(String roomId) {
    _awaitingJoinReply = false;
    _joinTimer?.cancel();
    _failedJoins = 0;
    _fan(roomId, RoomJoined(roomId));
  }

  /// Tries again with a new ticket, then reports the failure.
  void _retryJoin(String roomId) {
    _cancelJoin();
    _failedJoins++;
    if (_failedJoins >= _maxJoinAttempts) {
      _fan(roomId, RoomJoinFailed(roomId));
      return;
    }
    _isJoinedOrJoining = true;
    _joinTimer = Timer(_joinRetryDelay * _failedJoins, _join);
  }

  /// Sends only while connected. The client library would otherwise queue the
  /// event and replay it on reconnect, by which time it is out of date.
  void _emit(String event, Map<String, dynamic> data) {
    final socket = _socket;
    if (socket != null && socket.connected) socket.emit(event, data);
  }

  /// Per-room event stream. Broadcast so multiple listeners (notifier +
  /// debug overlay) can subscribe.
  Stream<ChatSocketEvent> events(String conversationId) {
    final existing = _roomControllers[conversationId];
    if (existing != null) return existing.stream;
    late final StreamController<ChatSocketEvent> controller;
    controller = StreamController<ChatSocketEvent>.broadcast(
      onCancel: () {
        if (identical(_roomControllers[conversationId], controller)) {
          _roomControllers.remove(conversationId);
        }
      },
    );
    _roomControllers[conversationId] = controller;
    return controller.stream;
  }

  /// Global event firehose for cross-room listeners (conversation list).
  Stream<ChatSocketEvent> globalEvents() => _globalController.stream;

  /// Composer → broadcast typing status to room.
  void emitTyping(String conversationId) {
    final user = _user;
    if (user == null) return;
    _emit('userTyping', {
      'roomId': conversationId,
      'userId': user.id,
      'userName': user.name ?? '',
    });
  }

  void emitStopTyping(String conversationId) {
    final user = _user;
    if (user == null) return;
    _emit('stopTyping', {'roomId': conversationId, 'userId': user.id});
  }

  /// Disconnect + close all per-room streams. Called on logout via
  /// `chatSocketLifecycleProvider`.
  Future<void> disconnect() async {
    _errorSuppressionTimer?.cancel();
    _errorSuppressionTimer = null;
    _suppressErrors = false;
    _socket?.dispose();
    _socket = null;
    _user = null;
    _wantedRoom = null;
    _cancelJoin();
    _hasConnectedBefore = false;
    _wasDisconnected = false;
    final controllers = [..._roomControllers.values];
    _roomControllers.clear();
    for (final controller in controllers) {
      await controller.close();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Internal
  // ═══════════════════════════════════════════════════════════════════════

  void _bindLifecycle(io.Socket socket) {
    socket.onConnect((_) {
      // Healthy connection — reopen the error gate so the next storm can
      // surface a fresh banner.
      _suppressErrors = false;
      _errorSuppressionTimer?.cancel();
      _errorSuppressionTimer = null;

      final user = _user;
      if (user == null) return;
      if (kDebugMode) {
        debugPrint('[sock] CONNECT id=${socket.id} room=${_wantedRoom?.id}');
      }
      // Auto-join notification room on every (re)connect so unread counts
      // resume after transient drops.
      socket.emit('joinNotificationRoom', {
        'userId': user.id,
        if (user.role != null) 'userRole': user.role,
      });
      // Rooms are not restored after a reconnect, and the old ticket may have
      // expired, so join again from scratch.
      _failedJoins = 0;
      unawaited(_join());
      // Broadcast reconnect signal (only after prior successful connect +
      // an intervening disconnect) so the conversation list can force a
      // catch-up refresh for events missed during the outage.
      if (_hasConnectedBefore && _wasDisconnected) {
        _emitGlobal(const SocketReconnected());
      }
      _hasConnectedBefore = true;
      _wasDisconnected = false;
    });

    if (kDebugMode) {
      // Name only: payloads can carry tickets and private messages.
      socket.onAny((event, _) => debugPrint('[sock] ANY event=$event'));
    }

    socket.onConnectError((data) {
      _emitSocketError('Socket connect error: $data');
    });

    socket.onError((data) {
      _emitSocketError('Socket error: $data');
    });

    socket.onDisconnect((reason) {
      _wasDisconnected = true;
      _cancelJoin();
      if (kDebugMode) {
        debugPrint('[MessagesSocketSource] disconnected: $reason');
      }
    });
  }

  /// Coalesced error surface — one emit per [_errorThrottleWindow] until the
  /// next successful connect. Prevents reconnect storms from flooding the UI.
  void _emitSocketError(String message) {
    if (_suppressErrors) return;
    _suppressErrors = true;
    _errorSuppressionTimer?.cancel();
    _errorSuppressionTimer = Timer(_errorThrottleWindow, () {
      _suppressErrors = false;
    });
    _emitGlobal(SocketErrored(message));
  }

  void _bindServerEvents(io.Socket socket) {
    socket.on('roomJoined', (raw) {
      final p = _asMap(raw);
      final wanted = _wantedRoom?.id;
      final roomId = (p?['roomId'] ?? p?['chat_room_id'])?.toString() ?? wanted;
      // A late answer about a room the user already left.
      if (wanted == null || roomId != wanted) return;
      if (p?['success'] == false) {
        // Never log the payload: it may echo the ticket.
        debugPrint('[sock] join rejected room=$wanted');
        _retryJoin(wanted);
      } else if (_awaitingJoinReply) {
        _onJoined(wanted);
      }
    });

    socket.on('message', (raw) {
      final payload = _asMap(raw);
      if (kDebugMode) {
        debugPrint('[sock] RECV message room=${_wantedRoom?.id}');
      }
      if (payload == null) return;
      final roomId = (payload['roomId'] ?? payload['chat_room_id'])?.toString();
      if (kDebugMode) {
        debugPrint(
          '[sock] message resolved roomId=$roomId '
          'hasController=${_roomControllers.containsKey(roomId)}',
        );
      }
      if (roomId == null) return;
      final msg = MessageDto.fromSocketJson(payload);
      _fan(roomId, MessageReceived(roomId, msg));
    });

    socket.on('messageEdited', (raw) {
      final p = _asMap(raw);
      if (p == null) return;
      final roomId = (p['roomId'] ?? p['chat_room_id'])?.toString();
      final messageId = (p['messageId'] ?? p['_id'])?.toString();
      final newBody = (p['message'] ?? p['content']) as String?;
      if (roomId == null || messageId == null || newBody == null) return;
      _fan(roomId, MessageEdited(roomId, messageId, newBody));
    });

    socket.on('messageDeleted', (raw) {
      final p = _asMap(raw);
      if (p == null) return;
      final roomId = (p['roomId'] ?? p['chat_room_id'])?.toString();
      final messageId = (p['messageId'] ?? p['_id'])?.toString();
      if (roomId == null || messageId == null) return;
      _fan(roomId, MessageDeleted(roomId, messageId));
    });

    socket.on('reactionUpdated', (raw) {
      final p = _asMap(raw);
      if (p == null) return;
      final roomId = (p['roomId'] ?? p['chat_room_id'])?.toString();
      final messageId = p['messageId']?.toString();
      final reactionsRaw = p['reactions'];
      if (roomId == null || messageId == null) return;
      final reactions = MessageDto.parseReactions(reactionsRaw);
      _fan(roomId, ReactionUpdated(roomId, messageId, reactions));
    });

    socket.on('updateChatRoom', (raw) {
      final p = _asMap(raw);
      final roomId = p?['roomId']?.toString();
      if (roomId == null) return;
      _fan(roomId, RoomPreviewUpdated(roomId));
    });

    socket.on('chatRoomCreated', (raw) {
      if (kDebugMode) {
        debugPrint('[sock] RECV chatRoomCreated');
      }
      final p = _asMap(raw);
      if (p == null) return;
      final roomRaw = _asMap(p['room']) ?? p;
      final conversation = ConversationDto.fromRestJson(
        roomRaw,
        currentUserId: _user?.id ?? '',
      );
      if (kDebugMode) {
        debugPrint(
          '[sock] chatRoomCreated parsed conversationId=${conversation.id}',
        );
      }
      _fan(conversation.id, ChatRoomCreated(conversation));
    });

    socket.on('participantAdded', (raw) => _participantsChanged(raw));
    socket.on('participantRemoved', (raw) => _participantsChanged(raw));

    socket.on('chatRoomStatusChanged', (raw) {
      final p = _asMap(raw);
      final roomId = p?['roomId']?.toString();
      final status = (p?['status'] ?? '') as String;
      if (roomId == null) return;
      _fan(roomId, RoomStatusChanged(roomId, status));
    });

    socket.on('notification:new', (raw) {
      final p = _asMap(raw);
      final roomId = p?['roomId']?.toString();
      final body = (p?['body'] ?? p?['message'] ?? '') as String;
      _emitGlobal(NotificationReceived(body, conversationId: roomId));
      if (roomId != null) {
        _fan(roomId, NotificationReceived(body, conversationId: roomId));
      }
    });

    socket.on('userTyping', (raw) {
      final p = _asMap(raw);
      final roomId = p?['roomId']?.toString();
      final userId = p?['userId']?.toString();
      final userName = (p?['userName'] ?? '') as String;
      if (roomId == null || userId == null) return;
      // Suppress own-typing echo so the composer doesn't see itself.
      if (userId == _user?.id) return;
      _fan(roomId, TypingStarted(roomId, userId, userName));
    });

    socket.on('stopTyping', (raw) {
      final p = _asMap(raw);
      final roomId = p?['roomId']?.toString();
      final userId = p?['userId']?.toString();
      if (roomId == null || userId == null) return;
      if (userId == _user?.id) return;
      _fan(roomId, TypingStopped(roomId, userId));
    });

    socket.on('socketError', (raw) {
      final p = _asMap(raw);
      final msg = (p?['message'] ?? 'Unknown socket error') as String;
      _emitSocketError(msg);
    });
  }

  void _participantsChanged(dynamic raw) {
    final p = _asMap(raw);
    final roomId = p?['roomId']?.toString();
    if (roomId == null) return;
    _fan(roomId, ParticipantsChanged(roomId));
  }

  /// Routes an event to the per-room stream (if any) AND the global firehose.
  void _fan(String roomId, ChatSocketEvent event) {
    _roomControllers[roomId]?.add(event);
    _emitGlobal(event);
  }

  void _emitGlobal(ChatSocketEvent event) {
    if (_globalController.isClosed) return;
    _globalController.add(event);
  }

  Map<String, dynamic>? _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.cast<String, dynamic>();
    return null;
  }
}
