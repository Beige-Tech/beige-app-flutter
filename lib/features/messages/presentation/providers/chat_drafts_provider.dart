import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/auth_state_provider.dart';
import '../../domain/entities/message.dart';

/// Unsent text and reply target per room, kept in memory while the app runs.
class ChatDrafts {
  final Map<String, String> _drafts = {};
  final Map<String, Message> _replies = {};

  String read(String roomId) => _drafts[roomId] ?? '';

  void write(String roomId, String text) {
    if (text.isEmpty) {
      _drafts.remove(roomId);
    } else {
      _drafts[roomId] = text;
    }
  }

  Message? readReply(String roomId) => _replies[roomId];

  void writeReply(String roomId, Message? target) {
    if (target == null) {
      _replies.remove(roomId);
    } else {
      _replies[roomId] = target;
    }
  }

  void clear(String roomId) {
    _drafts.remove(roomId);
    _replies.remove(roomId);
  }
}

/// Rebuilt when auth changes, which discards the previous user's drafts.
final chatDraftsProvider = Provider<ChatDrafts>((ref) {
  ref.watch(authStateProvider);
  return ChatDrafts();
});
