/// Server names conversations as `shootType_name_#shootOrderId`
/// (e.g. `corporate_pranav_#3905`). UI shows only `name_#shootOrderId`.
/// Also drops the room name from shoot chats: `Smeet #6008 - Client Chat`
/// becomes `Smeet #6008`. Falls back to the raw string when neither matches.
String displayConversationTitle(String? raw) {
  if (raw == null) return '';
  final s = raw.trim().replaceFirst(_clientChatSuffix, '');
  if (s.isEmpty) return '';
  final i = s.indexOf('_');
  if (i < 0 || i == s.length - 1) return s;
  return s.substring(i + 1);
}

final RegExp _clientChatSuffix = RegExp(
  r'\s*-\s*Client Chat$',
  caseSensitive: false,
);
