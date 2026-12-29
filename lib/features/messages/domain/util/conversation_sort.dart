import '../entities/conversation.dart';

/// Sorts conversations by the message activity shown in the list.
///
/// `lastMessage.sentAt` wins because that is the timestamp rendered in
/// `ConversationTile`; room `updatedAt` is only a fallback before preview
/// hydration or for empty rooms.
List<Conversation> sortConversationsByActivityDesc(List<Conversation> items) {
  // List.sort is not stable; the index keeps the given order for ties.
  final indexed = items.indexed.toList()
    ..sort((a, b) {
      final aAt = _activityAt(a.$2);
      final bAt = _activityAt(b.$2);
      if (aAt == bAt) return a.$1.compareTo(b.$1);
      if (aAt == null) return 1;
      if (bAt == null) return -1;
      final order = bAt.compareTo(aAt);
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  return [for (final (_, item) in indexed) item];
}

DateTime? _activityAt(Conversation conversation) {
  return conversation.lastMessage?.sentAt ?? conversation.updatedAt;
}
