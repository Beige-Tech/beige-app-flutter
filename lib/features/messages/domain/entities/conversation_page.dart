import 'package:flutter/foundation.dart';

import 'conversation.dart';

/// One page of the room list.
@immutable
class ConversationPage {
  final List<Conversation> items;
  final int page;
  final bool hasMore;

  const ConversationPage({
    required this.items,
    this.page = 1,
    this.hasMore = false,
  });
}
