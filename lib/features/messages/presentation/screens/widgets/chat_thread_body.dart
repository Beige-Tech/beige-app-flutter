import 'package:flutter/material.dart';

import '../../../../../app/durations.dart';
import '../../../../../app/spacing.dart';
import '../../../../../shared/widgets/app_empty_state.dart';
import '../../../../../shared/widgets/loading.dart';
import '../../../domain/entities/message.dart';
import '../../../domain/entities/participant.dart';
import '../../providers/chat_thread_providers.dart';
import 'audio_bubble.dart';
import 'day_separator.dart';
import 'load_more_row.dart';
import 'message_bubble.dart';
import 'message_gesture_wrapper.dart';
import 'scroll_anchor.dart';

/// Message history of one chat, with its loading, error and empty states.
class ChatThreadBody extends StatelessWidget {
  const ChatThreadBody({
    super.key,
    required this.state,
    required this.scrollController,
    required this.onReply,
    required this.onReact,
    required this.onRetry,
    required this.onLoadOlder,
    this.searchQuery = '',
  });

  final ChatThreadState state;
  final ScrollController scrollController;
  final String searchQuery;

  /// Null when the user can only read.
  final ValueChanged<Message>? onReply;
  final void Function(String messageId, String emoji)? onReact;
  final Future<void> Function() onRetry;
  final Future<void> Function() onLoadOlder;

  @override
  Widget build(BuildContext context) {
    if (state.isLoading && state.messages.isEmpty) {
      return const AppScreenLoader();
    }
    if (state.isUnavailable) {
      return const _CenteredState(
        child: AppEmptyState(
          icon: Icons.lock_outline,
          title: 'Chat unavailable',
          description: 'This chat is no longer available to you.',
        ),
      );
    }
    // Set only while history has never loaded. A live message may already be
    // here, but showing it alone would hide the way to load the rest.
    if (state.failure != null) {
      return _CenteredState(
        child: AppEmptyState(
          icon: Icons.error_outline,
          title: 'Could not load messages',
          description: 'Check your connection and try again.',
          actionLabel: 'Retry',
          onAction: onRetry,
        ),
      );
    }
    if (state.messages.isEmpty) {
      return _CenteredState(
        child: AppEmptyState(
          icon: Icons.chat_bubble_outline,
          title: 'No messages yet',
          description: onReply == null
              ? null
              : 'Say hi to start the conversation.',
        ),
      );
    }

    final query = searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? state.messages
        : state.messages.where((m) {
            if ((m.body ?? '').toLowerCase().contains(query)) {
              return true;
            }
            if (m.file != null && m.file!.name.toLowerCase().contains(query)) {
              return true;
            }
            return false;
          }).toList();

    if (filtered.isEmpty) {
      return _CenteredState(
        child: AppEmptyState(
          icon: Icons.search_off,
          title: 'No matches',
          description: 'No messages matched "$searchQuery".',
        ),
      );
    }

    final sorted = [...filtered]..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    final items = <_Item>[];
    DateTime? prevDay;
    for (var i = 0; i < sorted.length; i++) {
      final m = sorted[i];
      final day = DateTime(m.sentAt.year, m.sentAt.month, m.sentAt.day);
      if (prevDay == null || day != prevDay) {
        items.add(_Item.day(day));
        prevDay = day;
      }
      items.add(
        _Item.msg(
          m,
          currentUserId: state.currentUserId,
          participant: state.participantsById[m.senderId],
          peerName: state.peerName,
          peerRole: state.peerRole,
          onReply: onReply,
          onReact: onReact,
        ),
      );
    }
    // Reversed, so the newest message sits at offset zero: opening lands
    // there, and older pages extend the far end without moving the view.
    final newestFirst = items.reversed.toList(growable: false);
    final indexByKey = {
      for (final (i, item) in newestFirst.indexed) item.key: i,
    };
    // Not while searching: few matches would keep the row on screen and load
    // the whole history.
    final showOlderRow = state.hasOlder && query.isEmpty;
    // Short threads start at the top, under the header.
    return Align(
      alignment: Alignment.topCenter,
      child: ScrollAnchor(
        controller: scrollController,
        newestId: sorted.last.id,
        enabled: query.isEmpty && !newestFirst.first.isMine,
        child: ListView.builder(
          controller: scrollController,
          reverse: true,
          shrinkWrap: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          itemCount: newestFirst.length + (showOlderRow ? 1 : 0),
          findChildIndexCallback: (key) => indexByKey[key],
          itemBuilder: (context, index) => index == newestFirst.length
              ? LoadMoreRow(
                  failed: state.loadOlderFailed,
                  busy: state.isLoadingOlder,
                  onLoad: onLoadOlder,
                )
              : newestFirst[index].build(),
        ),
      ),
    );
  }
}

/// Centres an empty state and lets it scroll when the keyboard or large text
/// leaves too little height.
class _CenteredState extends StatelessWidget {
  const _CenteredState({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Center(child: SingleChildScrollView(child: child));
}

class _Item {
  _Item.day(this.day)
    : message = null,
      currentUserId = null,
      participant = null,
      peerName = null,
      peerRole = null,
      onReply = null,
      onReact = null;
  _Item.msg(
    this.message, {
    required this.currentUserId,
    this.participant,
    this.peerName,
    this.peerRole,
    this.onReply,
    this.onReact,
  }) : day = null;

  final DateTime? day;
  final Message? message;
  final String? currentUserId;

  /// Resolved by id match (`message.senderId` == `participant.id`) from the
  /// chat-details `participants.items` list. Null = unknown sender → fall
  /// back to peer/room-level identity.
  final Participant? participant;
  final String? peerName;
  final String? peerRole;
  final ValueChanged<Message>? onReply;
  final void Function(String messageId, String emoji)? onReact;

  /// Stable identity, so rows keep their state as messages are added.
  Key get key => message == null
      ? ValueKey('day_${day!.toIso8601String()}')
      : ValueKey('message_${message!.id}');

  bool get isMine {
    final senderId = message?.senderId;
    return senderId == 'user_me' ||
        (currentUserId != null && senderId == currentUserId);
  }

  Widget build() {
    if (day != null) return DaySeparator(key: key, day: day!);
    final m = message!;
    final isAudio = m.type == MessageType.file && (m.file?.isAudio ?? false);
    final senderRole = participant?.role ?? (isMine ? null : peerRole);
    final resolvedName = (participant?.name.isNotEmpty ?? false)
        ? participant!.name
        : (m.senderName.isNotEmpty
              ? m.senderName
              : (isMine ? 'You' : (peerName ?? '')));
    final senderName = resolvedName;
    final canReply = onReply != null && m.canBeRepliedTo;
    final Widget bubble = isAudio
        ? AudioBubble(
            message: m,
            isMine: isMine,
            senderRole: senderRole,
            senderName: senderName,
          )
        : MessageBubble(
            message: m,
            isMine: isMine,
            senderRole: senderRole,
            senderName: senderName,
            onTap: canReply ? () => onReply!(m) : null,
          );
    // Unsent messages have no server id to reply or react to.
    final Widget interactive = (!canReply || onReact == null)
        ? bubble
        : MessageGestureWrapper(
            message: m,
            isMine: isMine,
            onReply: () => onReply!(m),
            onReact: (emoji) => onReact!(m.id, emoji),
            child: bubble,
          );
    return _BubbleEntrance(key: key, child: interactive);
  }
}

class _BubbleEntrance extends StatefulWidget {
  const _BubbleEntrance({super.key, required this.child});

  final Widget child;

  @override
  State<_BubbleEntrance> createState() => _BubbleEntranceState();
}

class _BubbleEntranceState extends State<_BubbleEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _offset;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: AppDurations.fast);
    final curve = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    _opacity = curve;
    _offset = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(curve);
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _offset, child: widget.child),
    );
  }
}
