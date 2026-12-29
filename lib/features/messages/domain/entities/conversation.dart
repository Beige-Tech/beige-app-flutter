import 'package:flutter/foundation.dart';

import 'shoot_chat.dart';

@immutable
class ConversationPreview {
  final String preview;
  final DateTime sentAt;
  final bool fromMe;

  const ConversationPreview({
    required this.preview,
    required this.sentAt,
    required this.fromMe,
  });

  ConversationPreview copyWith({
    String? preview,
    DateTime? sentAt,
    bool? fromMe,
  }) {
    return ConversationPreview(
      preview: preview ?? this.preview,
      sentAt: sentAt ?? this.sentAt,
      fromMe: fromMe ?? this.fromMe,
    );
  }
}

@immutable
class Conversation {
  final String id;
  final String title;
  final String? avatarUrl;
  final ConversationPreview? lastMessage;
  final int unreadCount;
  final bool isOnline;
  final String? linkedShootId;

  /// Null for direct conversations.
  final String? shootBookingId;

  /// Null for direct conversations and for older rooms without a type.
  final ShootChatType? shootChatType;
  final ChatRoomStatus status;

  /// Id of the newest message according to the server. Changes only when a
  /// message arrives, unlike [updatedAt], which also moves on read receipts.
  final String? lastMessageId;
  final List<String> participantIds;

  /// Room-level last-activity timestamp from server `updatedAt`.
  /// Used as fallback sort key when server ignores `sortBy=updatedAt:desc`.
  final DateTime? updatedAt;

  const Conversation({
    required this.id,
    required this.title,
    required this.unreadCount,
    required this.isOnline,
    required this.participantIds,
    this.avatarUrl,
    this.lastMessage,
    this.linkedShootId,
    this.shootBookingId,
    this.shootChatType,
    this.status = ChatRoomStatus.active,
    this.lastMessageId,
    this.updatedAt,
  });

  /// Shoot rooms need a ticket to join over the socket.
  bool get isShootRoom => shootBookingId != null;

  /// False for the shoot's CP Chat and internal rooms, which clients must not
  /// see even if the backend returns them.
  bool get isVisible => shootChatType?.isVisibleToClient ?? true;

  Conversation copyWith({
    String? id,
    String? title,
    String? avatarUrl,
    ConversationPreview? lastMessage,
    int? unreadCount,
    bool? isOnline,
    String? linkedShootId,
    String? shootBookingId,
    ShootChatType? shootChatType,
    ChatRoomStatus? status,
    String? lastMessageId,
    List<String>? participantIds,
    DateTime? updatedAt,
  }) {
    return Conversation(
      id: id ?? this.id,
      title: title ?? this.title,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      lastMessage: lastMessage ?? this.lastMessage,
      unreadCount: unreadCount ?? this.unreadCount,
      isOnline: isOnline ?? this.isOnline,
      linkedShootId: linkedShootId ?? this.linkedShootId,
      shootBookingId: shootBookingId ?? this.shootBookingId,
      shootChatType: shootChatType ?? this.shootChatType,
      status: status ?? this.status,
      lastMessageId: lastMessageId ?? this.lastMessageId,
      participantIds: participantIds ?? this.participantIds,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
