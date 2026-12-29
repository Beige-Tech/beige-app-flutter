/// Which audience a shoot room belongs to (`shoot_chat_type`).
enum ShootChatType {
  client,
  cp,

  /// A type this app does not support, such as an internal chat.
  other;

  /// This app shows only client rooms. Rooms without a type predate the field
  /// and stay visible, so check for null before calling.
  bool get isVisibleToClient => this == ShootChatType.client;
}

/// Room lifecycle (`status`). Unrecognized values map to [active].
enum ChatRoomStatus {
  active,
  readOnly,
  archived;

  /// Messages can be sent only while the room is active.
  bool get canSend => this == ChatRoomStatus.active;

  static ChatRoomStatus parse(Object? raw) {
    return switch (raw?.toString().trim().toLowerCase()) {
      'archived' => ChatRoomStatus.archived,
      'read_only' => ChatRoomStatus.readOnly,
      _ => ChatRoomStatus.active,
    };
  }
}

/// Server-side `status` filter for the room list. The active list also
/// includes read-only rooms.
enum ChatRoomFilter {
  active,
  archived;

  bool matches(ChatRoomStatus status) =>
      (this == ChatRoomFilter.archived) == (status == ChatRoomStatus.archived);
}
