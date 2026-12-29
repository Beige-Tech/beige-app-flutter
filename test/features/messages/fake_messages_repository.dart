import 'dart:async';

import 'package:beige/features/messages/domain/entities/chat_details.dart';
import 'package:beige/features/messages/domain/entities/chat_thread.dart';
import 'package:beige/features/messages/domain/entities/conversation_page.dart';
import 'package:beige/features/messages/domain/entities/message.dart';
import 'package:beige/features/messages/domain/entities/shoot_chat.dart';
import 'package:beige/features/messages/domain/events/chat_socket_event.dart';
import 'package:beige/features/messages/domain/repositories/messages_repository.dart';

/// Configurable in-memory repository for shoot-chat tests.
class FakeMessagesRepository implements MessagesRepository {
  final global = StreamController<ChatSocketEvent>.broadcast();
  final _rooms = <String, StreamController<ChatSocketEvent>>{};

  /// Every successful or failed call, in order, as `method:argument`.
  final calls = <String>[];

  Future<ConversationPage> Function(
    String? query,
    int page,
    ChatRoomFilter? filter,
  )
  onList = (_, _, _) async => const ConversationPage(items: []);
  Future<ChatThread> Function(String id, String? cursor) onThread =
      (id, _) async => ChatThread(conversationId: id, messages: const []);
  Future<Message?> Function(String id) onLatest = (_) async => null;
  Future<ChatDetails> Function(String id) onDetails = (id) async => ChatDetails(
    conversationId: id,
    roomName: '',
    contact: const ContactInfo(id: '', name: ''),
    participants: const [],
    sharedFiles: const [],
    notes: '',
  );
  Future<Message> Function(String id, String body, String? replyToId) onSend =
      (id, body, _) async => Message(
        id: 'sent_$body',
        senderId: 'me',
        senderName: 'Me',
        type: MessageType.text,
        body: body,
        sentAt: DateTime.now(),
      );

  /// Mirrors the socket source: room stream plus the global stream.
  void emit(String roomId, ChatSocketEvent event) {
    _rooms[roomId]?.add(event);
    global.add(event);
  }

  int count(String call) => calls.where((c) => c == call).length;

  @override
  Future<ConversationPage> listConversations({
    String? query,
    int page = 1,
    ChatRoomFilter? filter,
  }) {
    calls.add('list:$page:${filter?.name}:${query ?? ''}');
    return onList(query, page, filter);
  }

  @override
  Future<ChatThread> fetchThread(String conversationId, {String? cursor}) {
    calls.add('thread:$conversationId:${cursor ?? ''}');
    return onThread(conversationId, cursor);
  }

  @override
  Future<Message?> fetchLatestMessage(String conversationId) {
    calls.add('latest:$conversationId');
    return onLatest(conversationId);
  }

  @override
  Future<ChatDetails> fetchDetails(String conversationId) {
    calls.add('details:$conversationId');
    return onDetails(conversationId);
  }

  @override
  Stream<ChatSocketEvent> events(String conversationId) => _rooms
      .putIfAbsent(conversationId, StreamController<ChatSocketEvent>.broadcast)
      .stream;

  @override
  Stream<ChatSocketEvent> globalEvents() => global.stream;

  @override
  Future<void> joinConversation(
    String conversationId, {
    bool requiresTicket = false,
  }) async => calls.add('join:$conversationId:$requiresTicket');

  @override
  Future<void> exitRoom(String conversationId) async =>
      calls.add('exit:$conversationId');

  @override
  void notifyTyping(String conversationId) =>
      calls.add('typing:$conversationId');

  @override
  void notifyStopTyping(String conversationId) =>
      calls.add('stopTyping:$conversationId');

  @override
  Future<Message> sendText(
    String conversationId,
    String body, {
    String? replyToId,
  }) {
    calls.add('send:$conversationId:$body:${replyToId ?? ''}');
    return onSend(conversationId, body, replyToId);
  }

  @override
  Future<void> markRead(String conversationId, String upToMessageId) async =>
      calls.add('markRead:$conversationId');

  @override
  Future<Message> sendAudio(String id, String path, Duration duration) =>
      throw UnimplementedError();

  @override
  Future<Message> sendAttachment(
    String conversationId, {
    required String localPath,
    required String name,
    required String mimeType,
    required int sizeBytes,
  }) => throw UnimplementedError();

  @override
  Future<void> editMessage(String id, String messageId, String body) =>
      throw UnimplementedError();

  @override
  Future<void> deleteMessage(String id, String messageId) =>
      throw UnimplementedError();

  @override
  Future<({String emoji, String userId})> sendReaction({
    required String conversationId,
    required String messageId,
    required String emoji,
  }) => throw UnimplementedError();
}

Message textMessage(
  String id, {
  String senderId = 'other',
  String body = 'hi',
  DateTime? sentAt,
}) => Message(
  id: id,
  senderId: senderId,
  senderName: senderId,
  type: MessageType.text,
  body: body,
  sentAt: sentAt ?? DateTime(2026, 12, 28, 10),
);
