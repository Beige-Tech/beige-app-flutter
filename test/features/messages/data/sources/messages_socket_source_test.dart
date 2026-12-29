import 'dart:async';

import 'package:beige/config/env.dart';
import 'package:beige/core/network/exceptions/app_exception.dart';
import 'package:beige/core/session/session_store.dart';
import 'package:beige/features/messages/data/sources/messages_socket_source.dart';
import 'package:beige/features/messages/domain/entities/socket_ticket.dart';
import 'package:beige/features/messages/domain/events/chat_socket_event.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:socket_io_client/socket_io_client.dart' as sio;
// The error callback binds to the manager, which the package does not export.
// ignore: implementation_imports
import 'package:socket_io_client/src/manager.dart';

class _MockSession extends Mock implements SessionStore {}

class _FakeManager extends Fake implements Manager {
  @override
  Function() on(String event, dynamic handler) => () {};
}

class _FakeSocket extends Fake implements sio.Socket {
  final handlers = <String, List<Function>>{};
  final sent = <(String, Map<String, dynamic>)>[];

  @override
  bool connected = false;
  @override
  String? id = 'socket';
  @override
  Manager get io => _FakeManager();
  @override
  set io(Manager value) {}

  @override
  Function() on(String event, dynamic handler) {
    handlers.putIfAbsent(event, () => []).add(handler as Function);
    return () {};
  }

  @override
  sio.Socket onAny(dynamic handler) {
    any = handler as void Function(String, dynamic);
    return this;
  }

  late void Function(String event, dynamic data) any;

  @override
  void emit(String event, [dynamic data]) =>
      sent.add((event, data as Map<String, dynamic>));

  @override
  void dispose() => connected = false;

  void receive(String event, [Object? data]) {
    for (final handler in handlers[event] ?? const <Function>[]) {
      handler(data);
    }
  }

  void connect_() {
    connected = true;
    receive('connect');
  }

  void drop() {
    connected = false;
    receive('disconnect', 'transport close');
  }

  List<Map<String, dynamic>> get joins => [
    for (final (event, data) in sent)
      if (event == 'joinRoom') data,
  ];
}

void main() {
  late _FakeSocket socket;
  late MessagesSocketSource source;
  late List<String> ticketRequests;
  late List<ChatSocketEvent> events;
  late Future<SocketTicket> Function(String roomId) onTicket;

  setUp(() async {
    Env.socketUrl = 'http://localhost';
    final session = _MockSession();
    when(session.readUser).thenAnswer(
      (_) async => const UserSnapshot(id: 'user_1', name: 'Test User'),
    );
    when(session.readToken).thenAnswer((_) async => 'token');
    socket = _FakeSocket();
    ticketRequests = [];
    onTicket = (room) async => SocketTicket(
      value: '$room-${ticketRequests.length}',
      expiresIn: const Duration(minutes: 10),
    );
    source = MessagesSocketSource(
      session,
      fetchTicket: (room) {
        ticketRequests.add(room);
        return onTicket(room);
      },
      createSocket: (_, _) => socket,
    );
    events = [];
    source.globalEvents().listen(events.add);
  });

  Future<void> connect(WidgetTester tester) async {
    await source.connect();
    socket.connect_();
    await tester.pump();
  }

  testWidgets('shoot room joins with its own ticket and the session user id', (
    tester,
  ) async {
    await connect(tester);
    await source.joinRoom('client', requiresTicket: true);
    expect(socket.joins.single, {
      'roomId': 'client',
      'userId': 'user_1',
      'userName': 'Test User',
      'ticket': 'client-1',
    });
    socket.receive('roomJoined', {'roomId': 'client', 'success': true});
    await tester.pump(const Duration(seconds: 10));
    expect(events.whereType<RoomJoined>(), hasLength(1));
  });

  testWidgets('direct chat joins without a ticket', (tester) async {
    await connect(tester);
    await source.joinRoom('direct');
    expect(ticketRequests, isEmpty);
    expect(socket.joins.single.containsKey('ticket'), isFalse);
    // No confirmation from the server still leads to a catch-up.
    await tester.pump(const Duration(seconds: 6));
    expect(events.whereType<RoomJoined>(), hasLength(1));
  });

  testWidgets('a slow ticket for a room already left is never sent', (
    tester,
  ) async {
    await connect(tester);
    final slow = Completer<SocketTicket>();
    onTicket = (room) => room == 'client'
        ? slow.future
        : Future.value(
            const SocketTicket(value: 'cp', expiresIn: Duration(minutes: 10)),
          );
    final first = source.joinRoom('client', requiresTicket: true);
    await source.leaveRoom('client');
    await source.joinRoom('cp', requiresTicket: true);
    slow.complete(
      const SocketTicket(value: 'late', expiresIn: Duration(minutes: 10)),
    );
    await first;
    expect(socket.joins.map((j) => j['roomId']), ['cp']);
    await source.disconnect();
  });

  testWidgets('waits for the connection, then rejoins with a new ticket', (
    tester,
  ) async {
    await source.joinRoom('client', requiresTicket: true);
    expect(ticketRequests, isEmpty);
    await connect(tester);
    expect(socket.joins.single['ticket'], 'client-1');

    socket.drop();
    await tester.pump();
    socket.connect_();
    await tester.pump();
    expect(socket.joins.last['ticket'], 'client-2');
    expect(events.whereType<SocketReconnected>(), hasLength(1));
    await source.disconnect();
  });

  testWidgets('a rejected join retries with new tickets, then reports', (
    tester,
  ) async {
    await connect(tester);
    await source.joinRoom('client', requiresTicket: true);
    for (var i = 0; i < 3; i++) {
      socket.receive('roomJoined', {'roomId': 'client', 'success': false});
      await tester.pump(const Duration(seconds: 3));
    }
    expect(socket.joins.map((j) => j['ticket']), [
      'client-1',
      'client-2',
      'client-3',
    ]);
    expect(events.whereType<RoomJoinFailed>(), hasLength(1));
    expect(events.whereType<RoomJoined>(), isEmpty);
  });

  testWidgets('a refused ticket reports lost access and does not retry', (
    tester,
  ) async {
    await connect(tester);
    onTicket = (_) async => throw const ForbiddenException();
    await source.joinRoom('client', requiresTicket: true);
    await tester.pump(const Duration(seconds: 10));
    expect(ticketRequests, hasLength(1));
    expect(socket.joins, isEmpty);
    expect(events.whereType<RoomJoinRefused>(), hasLength(1));
  });

  testWidgets('only one room is joined at a time', (tester) async {
    await connect(tester);
    await source.joinRoom('a');
    await source.joinRoom('b');
    expect(
      socket.sent.where((e) => e.$1 != 'joinNotificationRoom').map(
        (e) => '${e.$1}:${e.$2['roomId']}',
      ),
      ['joinRoom:a', 'leaveRoom:a', 'joinRoom:b'],
    );
    // Closing the older screen must not drop the newer room.
    await source.leaveRoom('a');
    socket.drop();
    socket.connect_();
    await tester.pump();
    expect(socket.joins.last['roomId'], 'b');
    await source.disconnect();
  });

  testWidgets('joining a joined room again does nothing', (tester) async {
    await connect(tester);
    await source.joinRoom('client', requiresTicket: true);
    socket.receive('roomJoined', {'roomId': 'client', 'success': true});
    await source.joinRoom('client', requiresTicket: true);
    expect(ticketRequests, hasLength(1));
    await source.disconnect();
  });

  testWidgets('a join that gave up can be started again', (tester) async {
    await connect(tester);
    onTicket = (_) async => throw const ServiceUnavailableException();
    await source.joinRoom('client', requiresTicket: true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    expect(ticketRequests, hasLength(3));
    expect(events.whereType<RoomJoinFailed>(), hasLength(1));

    onTicket = (_) async =>
        const SocketTicket(value: 'new', expiresIn: Duration(minutes: 10));
    await source.joinRoom('client', requiresTicket: true);
    expect(socket.joins.single['ticket'], 'new');
    await source.disconnect();
  });

  testWidgets('a room left while its ticket loads is never joined', (
    tester,
  ) async {
    await connect(tester);
    final slow = Completer<SocketTicket>();
    onTicket = (_) => slow.future;
    final join = source.joinRoom('client', requiresTicket: true);
    await source.leaveRoom('client');
    slow.complete(
      const SocketTicket(value: 'late', expiresIn: Duration(minutes: 10)),
    );
    await join;
    expect(socket.joins, isEmpty);
  });

  testWidgets('logs never contain tickets or message text', (tester) async {
    final logs = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
    try {
      onTicket = (_) async => const SocketTicket(
        value: 'secret-ticket',
        expiresIn: Duration(minutes: 10),
      );
      await connect(tester);
      await source.joinRoom('client', requiresTicket: true);
      socket.any('message', {'message': 'private words'});
      socket.receive('message', {
        'roomId': 'client',
        '_id': 'm1',
        'senderId': 'u2',
        'message': 'private words',
        'createdAt': '2026-12-29T10:00:00.000Z',
      });
      socket.receive('chatRoomCreated', {
        'room': {'id': 'r2', 'name': 'private title', 'last_message': null},
      });
      socket.receive('roomJoined', {
        'roomId': 'client',
        'success': false,
        'ticket': 'secret-ticket',
      });
      await source.disconnect();
    } finally {
      debugPrint = original;
    }
    expect(events.whereType<MessageReceived>(), hasLength(1));
    expect(logs, isNotEmpty);
    expect(
      logs.join(),
      isNot(anyOf(contains('secret-ticket'), contains('private'))),
    );
  });

  testWidgets('leaving keeps the room stream open for other listeners', (
    tester,
  ) async {
    await connect(tester);
    final received = <ChatSocketEvent>[];
    final sub = source.events('client').listen(received.add);
    await source.joinRoom('client', requiresTicket: true);
    await source.leaveRoom('client');
    await source.joinRoom('client', requiresTicket: true);
    socket.receive('roomJoined', {'roomId': 'client', 'success': true});
    await tester.pump();
    expect(received.whereType<RoomJoined>(), hasLength(1));
    unawaited(sub.cancel());
  });
}
