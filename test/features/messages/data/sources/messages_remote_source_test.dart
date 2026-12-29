import 'package:beige/core/network/api_endpoints.dart';
import 'package:beige/core/network/dio_client.dart';
import 'package:beige/core/network/exceptions/app_exception.dart';
import 'package:beige/core/session/session_store.dart';
import 'package:beige/features/messages/data/sources/messages_remote_source.dart';
import 'package:beige/features/messages/domain/entities/conversation.dart';
import 'package:beige/features/messages/domain/entities/shoot_chat.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDioClient extends Mock implements DioClient {}

class MockDio extends Mock implements Dio {}

class MockSessionStore extends Mock implements SessionStore {}

Response<dynamic> _ok(dynamic body, {String path = '/'}) => Response<dynamic>(
  requestOptions: RequestOptions(path: path),
  data: body,
  statusCode: 200,
);

DioException _serverError({String path = '/', int statusCode = 500}) {
  final req = RequestOptions(path: path);
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response<dynamic>(requestOptions: req, statusCode: statusCode),
  );
}

void main() {
  late MockDioClient client;
  late MockDio dio;
  late MockSessionStore session;
  late MessagesRemoteSource source;

  const me = UserSnapshot(id: 'user_me', name: 'Me', role: 'crew');

  setUp(() {
    client = MockDioClient();
    dio = MockDio();
    session = MockSessionStore();
    when(() => client.dio).thenReturn(dio);
    when(session.readUser).thenAnswer((_) async => me);
    source = MessagesRemoteSource(client, session);
  });

  group('listConversations', () {
    test(
      'GET /external-chat/rooms — bare list maps to Conversation list',
      () async {
        when(
          () => dio.get<dynamic>(
            ApiEndpoints.chatRooms,
            queryParameters: any(named: 'queryParameters'),
          ),
        ).thenAnswer(
          (_) async => _ok([
            {
              'id': 'room_1',
              'name': 'Angela',
              'unread_counts': {'user_me': 2},
              'is_online': true,
              'updated_at': '2026-06-14T10:00:00.000Z',
              'participants': ['user_me', 'user_angela'],
              'last_message': {
                'message': 'hi',
                'sent_at': '2026-06-14T10:00:00.000Z',
                'sent_by': 'user_angela',
              },
            },
          ]),
        );

        final result = (await source.listConversations()).items;

        expect(result, hasLength(1));
        expect(result.first.id, 'room_1');
        expect(result.first.title, 'Angela');
        expect(result.first.unreadCount, 2);
        expect(result.first.lastMessage?.fromMe, isFalse);
      },
    );

    test('passes search query as `search` param', () async {
      when(
        () => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer((_) async => _ok([]));

      await source.listConversations(query: 'angela');

      final captured =
          verify(
                () => dio.get<dynamic>(
                  ApiEndpoints.chatRooms,
                  queryParameters: captureAny(named: 'queryParameters'),
                ),
              ).captured.single
              as Map;
      expect(captured['search'], 'angela');
    });

    test('DioException 500 → ServerException', () async {
      when(
        () => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenThrow(_serverError(statusCode: 500));

      expect(() => source.listConversations(), throwsA(isA<ServerException>()));
    });
  });

  group('shoot rooms', () {
    Future<Map<dynamic, dynamic>> listParams(
      Future<void> Function() call,
      dynamic body,
    ) async {
      when(
        () => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer((_) async => _ok(body));
      await call();
      return verify(
            () => dio.get<dynamic>(
              ApiEndpoints.chatRooms,
              queryParameters: captureAny(named: 'queryParameters'),
            ),
          ).captured.single
          as Map;
    }

    test('list sends page, sort and status filter', () async {
      final params = await listParams(
        () => source.listConversations(
          page: 2,
          limit: 10,
          filter: ChatRoomFilter.archived,
        ),
        <dynamic>[],
      );

      expect(params, {
        'page': 2,
        'limit': 10,
        'sortBy': 'updatedAt:desc',
        'status': 'archived',
      });
    });

    test('list omits status without a filter', () async {
      final params = await listParams(source.listConversations, <dynamic>[]);

      expect(params.containsKey('status'), isFalse);
      expect(params['page'], 1);
    });

    test('hasMore follows page and totalPages, not page length', () async {
      for (final (page, expected) in [(1, true), (2, false)]) {
        when(
          () => dio.get<dynamic>(
            any(),
            queryParameters: any(named: 'queryParameters'),
          ),
        ).thenAnswer(
          (_) async => _ok({
            'results': [
              {'id': 'r$page', 'name': 'Room'},
            ],
            'page': page,
            'totalPages': 2,
          }),
        );

        final result = await source.listConversations(page: page, limit: 1);

        expect(result.page, page);
        expect(result.hasMore, expected);
      }
    });

    Future<List<Conversation>> parse(List<Map<String, dynamic>> rooms) async {
      when(
        () => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer((_) async => _ok({'success': true, 'data': rooms}));
      return (await source.listConversations()).items;
    }

    test('maps booking id, chat type, status and last message id', () async {
      final rooms = await parse([
        {
          'id': 'client-room',
          'shoot_booking_id': '5841',
          'shoot_chat_type': 'client',
          'status': 'archived',
          'last_message': 'm1',
        },
        {
          'id': 'cp-room',
          'shoot_booking_id': 5841,
          'shoot_chat_type': 'cp',
          'status': 'read_only',
          'external_order_ref': 5841,
        },
      ]);

      expect(rooms.map((r) => r.shootBookingId), ['5841', '5841']);
      expect(rooms.map((r) => r.isVisible), [true, false]);
      expect(rooms.map((r) => r.status), [
        ChatRoomStatus.archived,
        ChatRoomStatus.readOnly,
      ]);
      expect(rooms.first.lastMessageId, 'm1');
      expect(rooms.last.linkedShootId, '5841');
    });

    test('only rooms with a named non-client type are hidden', () async {
      final rooms = await parse([
        {'id': 'direct'},
        {'id': 'blank', 'shoot_booking_id': ' '},
        {'id': 'untyped', 'shoot_booking_id': 1},
        {
          'id': 'internal',
          'shoot_booking_id': 1,
          'shoot_chat_type': 'internal',
        },
        {'id': 'cp-no-booking', 'shoot_chat_type': 'cp'},
      ]);

      expect(rooms.map((r) => r.isShootRoom), [
        false,
        false,
        true,
        true,
        false,
      ]);
      expect(rooms.map((r) => r.isVisible), [true, true, true, false, false]);
    });

    test('details identify the shoot and tab from a room id', () async {
      when(() => dio.get<dynamic>(any())).thenAnswer(
        (_) async => _ok({
          'success': true,
          'data': {
            'room': {'id': 'cp-room', 'shoot_chat_type': 'cp'},
            'linkedShoot': {'bookingId': 5841},
          },
        }),
      );

      final details = await source.fetchDetails('cp-room');

      expect(details.shootBookingId, '5841');
      expect(details.shootChatType, ShootChatType.cp);
    });

    test('details keep a direct chat direct when it links a shoot', () async {
      when(() => dio.get<dynamic>(any())).thenAnswer(
        (_) async => _ok({
          'data': {
            'room': {'id': 'dm'},
            'linkedShoot': {'bookingId': 5841},
          },
        }),
      );

      final details = await source.fetchDetails('dm');

      expect(details.shootBookingId, isNull);
      expect(details.shootChatType, isNull);
    });
  });

  group('fetchSocketTicket', () {
    test('POSTs an empty body and redacts the ticket in toString', () async {
      when(
        () => dio.post<dynamic>(
          any(),
          data: any(named: 'data'),
          options: any(named: 'options'),
        ),
      ).thenAnswer(
        (_) async => _ok({
          'success': true,
          'data': {'ticket': 'secret', 'expires_in': 600},
        }),
      );

      final ticket = await source.fetchSocketTicket('room_1');

      expect(ticket.value, 'secret');
      expect(ticket.expiresIn, const Duration(minutes: 10));
      expect(ticket.toString(), isNot(contains('secret')));
      final body = verify(
        () => dio.post<dynamic>(
          ApiEndpoints.chatSocketTicket('room_1'),
          data: captureAny(named: 'data'),
          options: any(named: 'options'),
        ),
      ).captured.single;
      expect(body, isEmpty);
    });

    test('rejects a response without a ticket', () async {
      when(
        () => dio.post<dynamic>(
          any(),
          data: any(named: 'data'),
          options: any(named: 'options'),
        ),
      ).thenAnswer((_) async => _ok({'success': true, 'data': {}}));

      await expectLater(
        source.fetchSocketTicket('room_1'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('sending', () {
    Object? sentExtra() =>
        (verify(
                  () => dio.post<dynamic>(
                    any(),
                    data: any(named: 'data'),
                    options: captureAny(named: 'options'),
                  ),
                ).captured.single
                as Options)
            .extra?['skipRetry'];

    test('a message is never retried automatically', () async {
      when(
        () => dio.post<dynamic>(
          any(),
          data: any(named: 'data'),
          options: any(named: 'options'),
        ),
      ).thenAnswer(
        (_) async => _ok({
          'data': {
            '_id': 'm1',
            'message': 'hi',
            'createdAt': '2026-12-29T10:00:00.000Z',
          },
        }),
      );

      expect((await source.sendText('room', 'hi')).id, 'm1');
      expect(sentExtra(), isTrue);
    });

    test('a reaction is never retried automatically', () async {
      when(
        () => dio.post<dynamic>(
          any(),
          data: any(named: 'data'),
          options: any(named: 'options'),
        ),
      ).thenAnswer((_) async => _ok({'success': true}));

      await source.sendReaction(messageId: 'm', roomId: 'r', emoji: 'x');
      expect(sentExtra(), isTrue);
    });

    test('a failed send surfaces as a typed error', () async {
      when(
        () => dio.post<dynamic>(
          any(),
          data: any(named: 'data'),
          options: any(named: 'options'),
        ),
      ).thenThrow(_serverError(statusCode: 403));

      await expectLater(
        source.sendText('room', 'hi'),
        throwsA(isA<ForbiddenException>()),
      );
    });
  });
}
