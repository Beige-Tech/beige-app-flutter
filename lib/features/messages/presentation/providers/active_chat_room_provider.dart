import 'package:flutter_riverpod/legacy.dart';

/// Id of the room the user can see right now, or `null`. Owned by
/// `ChatThreadScreen`: null while the app is in the background, another
/// screen is on top, or no thread is open. Only this room is marked read, and
/// the inbox does not count new messages for it.
final activeChatRoomProvider = StateProvider<String?>((_) => null);
