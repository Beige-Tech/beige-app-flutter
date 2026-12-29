import '../../domain/entities/shoot_chat.dart';

/// Shared parsing for shoot metadata, used by the room list, room details and
/// socket room payloads.
class ShootChatDto {
  ShootChatDto._();

  /// Trimmed string form of an id the backend may send as a string or a
  /// number. Blank and missing values become null.
  static String? parseId(Object? raw) {
    if (raw is! String && raw is! num) return null;
    final value = raw.toString().trim();
    return value.isEmpty ? null : value;
  }

  /// Null when the field is absent; [ShootChatType.other] when it holds a
  /// value this app does not support.
  static ShootChatType? parseType(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    return switch (value) {
      '' => null,
      'client' => ShootChatType.client,
      'cp' => ShootChatType.cp,
      _ => ShootChatType.other,
    };
  }
}
