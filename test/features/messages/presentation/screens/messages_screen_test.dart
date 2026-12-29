import 'package:beige/core/providers/core_providers.dart';
import 'package:beige/core/session/session_store.dart';
import 'package:beige/features/messages/domain/entities/conversation.dart';
import 'package:beige/features/messages/domain/entities/conversation_page.dart';
import 'package:beige/features/messages/domain/entities/shoot_chat.dart';
import 'package:beige/features/messages/presentation/providers/messages_repository_provider.dart';
import 'package:beige/features/messages/presentation/screens/messages_screen.dart';
import 'package:beige/features/messages/presentation/screens/widgets/chat_filter_bar.dart';
import 'package:beige/features/messages/presentation/screens/widgets/conversation_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fake_messages_repository.dart';

class _Session extends Mock implements SessionStore {}

Conversation _room(
  String title, {
  ChatRoomStatus status = ChatRoomStatus.active,
}) => Conversation(
  id: title,
  title: title,
  unreadCount: 0,
  isOnline: false,
  participantIds: const [],
  status: status,
);

void main() {
  late FakeMessagesRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = FakeMessagesRepository();
  });

  Future<void> pump(WidgetTester tester) async {
    final session = _Session();
    when(
      session.readUser,
    ).thenAnswer((_) async => const UserSnapshot(id: 'me'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          messagesRepositoryProvider.overrideWithValue(repo),
          sessionStoreProvider.overrideWithValue(session),
        ],
        child: const MaterialApp(home: MessagesScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('toggle switches between chats and archived chats', (
    tester,
  ) async {
    repo.onList = (_, _, filter) async => ConversationPage(
      items: [
        filter == ChatRoomFilter.archived
            ? _room('Old #1', status: ChatRoomStatus.archived)
            : _room('Smeet #6008 - Client Chat'),
      ],
    );
    await pump(tester);
    expect(find.text('Smeet #6008'), findsOneWidget);

    await tester.tap(find.text('Archived chats'));
    await tester.pumpAndSettle();

    expect(find.text('Old #1'), findsOneWidget);
    expect(find.text('Smeet #6008'), findsNothing);
  });

  testWidgets('archived chats stay reachable when there are no chats', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('No conversations'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('Archived chats'));
    await tester.pumpAndSettle();

    expect(find.text('No archived chats'), findsOneWidget);
  });

  testWidgets('loads further pages, with retry after a failure', (
    tester,
  ) async {
    var fail = true;
    repo.onList = (_, page, _) async {
      if (page == 2 && fail) throw Exception('offline');
      return ConversationPage(items: [_room('p$page')], hasMore: page == 1);
    };
    await pump(tester);
    expect(find.text('Could not load more. Retry'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('Could not load more. Retry'));
    await tester.pumpAndSettle();

    expect(find.byType(ConversationTile), findsNWidgets(2));
  });

  testWidgets('toggle fits a small phone with very large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: ChatFilterBar(
              selected: ChatRoomFilter.active,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(ChatFilterBar)).height,
      greaterThanOrEqualTo(56),
    );
  });
}
