import '../entities/chat_details.dart';
import '../entities/chat_thread.dart';
import '../entities/conversation_page.dart';
import '../entities/message.dart';
import '../entities/shoot_chat.dart';
import '../events/chat_socket_event.dart';

/// Stable interface for messaging. Backed by REST + socket.io.
abstract class MessagesRepository {
  /// One page of rooms, most recently updated first. A null [filter] applies
  /// no status filter.
  Future<ConversationPage> listConversations({
    String? query,
    int page = 1,
    ChatRoomFilter? filter,
  });

  Future<ChatThread> fetchThread(String conversationId, {String? cursor});

  /// Fetches the latest single message for a room. Used by the list-screen
  /// preview hydration since backend returns only `last_message` as id.
  Future<Message?> fetchLatestMessage(String conversationId);

  /// socket.io-backed per-room event stream. UI never imports `socket_io_client`.
  /// Delivers only while the room is joined.
  Stream<ChatSocketEvent> events(String conversationId);

  /// Cross-room event firehose for the conversation list (preview / unread
  /// refresh).
  Stream<ChatSocketEvent> globalEvents();

  /// Makes [conversationId] the one joined room, replacing any other. Does
  /// nothing if it is already joined or joining. Safe to call before the
  /// socket connects. Shoot rooms need [requiresTicket]. Reports back through
  /// [RoomJoined], [RoomJoinFailed] or [RoomJoinRefused].
  Future<void> joinConversation(
    String conversationId, {
    bool requiresTicket = false,
  });

  /// Stops live updates for the room when its screen closes. Not a
  /// user-initiated "leave chat", which this app does not have. The room's
  /// [events] stream stays usable.
  Future<void> exitRoom(String conversationId);

  /// Composer typing pulses.
  void notifyTyping(String conversationId);
  void notifyStopTyping(String conversationId);

  Future<Message> sendText(
    String conversationId,
    String body, {
    String? replyToId,
  });

  Future<Message> sendAudio(
    String conversationId,
    String localPath,
    Duration duration,
  );

  Future<Message> sendAttachment(
    String conversationId, {
    required String localPath,
    required String name,
    required String mimeType,
    required int sizeBytes,
  });

  /// `conversationId` required by REST contract — body carries `roomId`
  /// (`external-chat-api-reference.md` §14).
  Future<void> editMessage(
    String conversationId,
    String messageId,
    String newBody,
  );

  /// `conversationId` required by REST contract — body carries `roomId`
  /// (`external-chat-api-reference.md` §15).
  Future<void> deleteMessage(String conversationId, String messageId);

  Future<void> markRead(String conversationId, String upToMessageId);

  Future<ChatDetails> fetchDetails(String conversationId);

  /// Reacts to [messageId] in [conversationId] with [emoji]. Returns the
  /// emoji + reactor id so callers can patch state optimistically before
  /// the socket echo lands.
  Future<({String emoji, String userId})> sendReaction({
    required String conversationId,
    required String messageId,
    required String emoji,
  });
}
