import 'package:flutter/foundation.dart';

import 'participant.dart';
import 'shared_file.dart';
import 'shoot_chat.dart';

@immutable
class LinkedShoot {
  final String id;
  final String title;
  final DateTime date;

  const LinkedShoot({
    required this.id,
    required this.title,
    required this.date,
  });
}

@immutable
class ContactInfo {
  final String id;
  final String name;
  final String? email;
  final String? phone;
  final String? avatarUrl;

  const ContactInfo({
    required this.id,
    required this.name,
    this.email,
    this.phone,
    this.avatarUrl,
  });
}

@immutable
class ChatDetails {
  final String conversationId;

  /// Room display name (`room.display_name` / `room.name`) — used by the
  /// details hero (title + avatar initials). Falls back to empty when the
  /// backend ships neither.
  final String roomName;
  final ContactInfo contact;
  final List<Participant> participants;
  final LinkedShoot? linkedShoot;
  final List<SharedFile> sharedFiles;
  final String notes;

  /// Set for shoot rooms only. Needed when a room is opened by id alone.
  final String? shootBookingId;
  final ShootChatType? shootChatType;

  /// Null when the backend omits it, so a known status is not overwritten.
  final ChatRoomStatus? status;

  const ChatDetails({
    required this.conversationId,
    required this.roomName,
    required this.contact,
    required this.participants,
    required this.sharedFiles,
    required this.notes,
    this.linkedShoot,
    this.shootBookingId,
    this.shootChatType,
    this.status,
  });
}
