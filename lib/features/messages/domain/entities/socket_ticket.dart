import 'package:flutter/foundation.dart';

/// Short-lived authorization to join one shoot room over the socket.
/// Scoped to the logged-in user and a single room; never reuse across rooms.
@immutable
class SocketTicket {
  final String value;
  final Duration expiresIn;

  const SocketTicket({required this.value, required this.expiresIn});

  /// Redacted so a stray log or error report cannot leak the ticket.
  @override
  String toString() => 'SocketTicket(<redacted>, expiresIn: $expiresIn)';
}
