import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/colors.dart';
import '../../../../app/durations.dart';
import '../../../../app/radii.dart';
import '../../../../app/route_names.dart';
import '../../../../app/spacing.dart';
import '../../../../app/text_styles.dart';
import '../../../../shared/util/conversation_title.dart';
import '../../../../shared/widgets/top_message.dart';
import '../../domain/entities/message.dart';
import '../providers/active_chat_room_provider.dart';
import '../providers/chat_drafts_provider.dart';
import '../providers/chat_thread_providers.dart';
import '../routes/messages_args.dart';
import 'widgets/chat_app_bar.dart';
import 'widgets/chat_composer.dart';
import 'widgets/chat_thread_body.dart';
import 'widgets/chat_view_only_notice.dart';
import 'widgets/reply_composer_strip.dart';

class ChatThreadScreen extends ConsumerStatefulWidget {
  const ChatThreadScreen({
    super.key,
    required this.conversationId,
    this.contactName,
  });

  final String conversationId;
  final String? contactName;

  @override
  ConsumerState<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends ConsumerState<ChatThreadScreen>
    with WidgetsBindingObserver {
  late final ChatDrafts _drafts;
  late final StateController<String?> _activeRoom;
  late final TextEditingController _composerCtrl;
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final FocusNode _composerFocus = FocusNode();

  /// The screen that last set [activeChatRoomProvider]. The same chat can be
  /// reopened while its previous screen is still closing, and that one must
  /// not clear the value for the new one.
  static _ChatThreadScreenState? _activeOwner;

  bool _isSearching = false;
  bool _isForeground = true;
  bool _isVisible = false;

  String get _roomId => widget.conversationId;

  @override
  void initState() {
    super.initState();
    _activeRoom = ref.read(activeChatRoomProvider.notifier);
    _drafts = ref.read(chatDraftsProvider);
    _composerCtrl = TextEditingController(text: _drafts.read(_roomId))
      ..addListener(() => _drafts.write(_roomId, _composerCtrl.text));
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _composerCtrl.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _composerFocus.dispose();
    // Providers cannot change while the tree is being torn down.
    Future.microtask(_clearActiveRoom);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isForeground = state == AppLifecycleState.resumed;
    if (!isForeground) {
      // Now, not after the next frame: a hidden app may not draw one, and
      // messages would keep being marked read.
      _isVisible = false;
      _clearActiveRoom();
    }
    setState(() => _isForeground = isForeground);
  }

  /// Leaves the value alone when another screen has already taken over.
  void _clearActiveRoom() {
    if (_activeOwner != this) return;
    _activeOwner = null;
    if (_activeRoom.mounted) _activeRoom.state = null;
  }

  /// Publishes whether the user can actually see this chat, which is what
  /// allows read receipts.
  void _publishVisible(bool isVisible) {
    if (isVisible == _isVisible) return;
    _isVisible = isVisible;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isVisible != isVisible) return;
      if (isVisible) {
        _activeOwner = this;
        _activeRoom.state = _roomId;
        ref.read(chatThreadProvider(_roomId).notifier).onVisible();
      } else {
        _clearActiveRoom();
      }
    });
  }

  void _setSearching(bool value) {
    setState(() {
      _isSearching = value;
      if (!value) _searchCtrl.clear();
    });
  }

  void _reply(Message message) {
    ref.read(chatThreadProvider(_roomId).notifier).setReplyTarget(message);
    _composerFocus.requestFocus();
  }

  void _send(String body) {
    ref.read(chatThreadProvider(_roomId).notifier).sendText(body);
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: AppDurations.fast,
      curve: Curves.easeOut,
    );
  }

  void _openDetails() {
    context.pushNamed(
      RouteNames.chatDetails,
      extra: ChatDetailsArgs(conversationId: _roomId).toExtra(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = chatThreadProvider(_roomId);
    final state = ref.watch(provider);
    final notifier = ref.read(provider.notifier);

    ref.listen<ChatThreadState>(provider, (prev, next) {
      if (next.errorMessage != null &&
          prev?.errorMessage != next.errorMessage) {
        TopMessage.show(context, next.errorMessage!);
        notifier.clearError();
      }
    });

    // False while chat details, a sheet or another route covers this screen.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _publishVisible(_isForeground && isCurrent);

    return Scaffold(
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: true,
      body: Column(
        children: [
          ChatAppBar(
            // Title matches the list tile (`conversation.title` / room name).
            // Don't override with `state.peerName` — chat details may resolve
            // a different display name and that would diverge from the list.
            contactName: displayConversationTitle(
              widget.contactName ?? state.peerName ?? 'Chat',
            ),
            participantCount: state.participantsLoaded
                ? state.participantsById.length
                : null,
            isTyping: state.peerTyping,
            onSearch: state.isUnavailable
                ? null
                : () => _setSearching(!_isSearching),
            onOpenDetails: state.isUnavailable ? null : _openDetails,
          ),
          if (_isSearching && !state.isUnavailable)
            _SearchRow(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              onClose: () => _setSearching(false),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                children: [
                  Expanded(
                    child: ChatThreadBody(
                      state: state,
                      scrollController: _scrollCtrl,
                      searchQuery: _searchCtrl.text,
                      onReply: state.canSend ? _reply : null,
                      onReact: state.canSend ? notifier.sendReaction : null,
                      onRetry: notifier.reload,
                      onLoadOlder: notifier.loadOlder,
                    ),
                  ),
                  if (state.canSend)
                    _composer(state, notifier, constraints.maxHeight)
                  else if (state.failure == null && !state.status.canSend)
                    ChatViewOnlyNotice(status: state.status),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _composer(
    ChatThreadState state,
    ChatThreadNotifier notifier,
    double maxHeight,
  ) {
    final replyTarget = state.replyTarget;
    // Scrolls instead of overflowing when the keyboard, a reply and very large
    // text leave almost no height. Reversed so the input stays in view.
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.dividerDark)),
      ),
      child: SingleChildScrollView(
        reverse: true,
        physics: const ClampingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (replyTarget != null)
              ReplyComposerStrip(
                target: replyTarget,
                isTargetMine:
                    state.currentUserId != null &&
                    replyTarget.senderId == state.currentUserId,
                onClose: notifier.clearReply,
              ),
            ChatComposer(
              controller: _composerCtrl,
              focusNode: _composerFocus,
              // Leaves room for messages above the keyboard.
              maxLines: switch (maxHeight) {
                < 200 => 1,
                < 320 => 2,
                _ => 5,
              },
              onSendText: _send,
              onTypingPulse: notifier.notifyTyping,
              onTypingStop: notifier.notifyStopTyping,
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.controller,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        AppSpacing.xs,
        AppSpacing.screenH,
        AppSpacing.sm,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceMid,
          borderRadius: AppRadii.fullAll,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Row(
          children: [
            const Icon(Icons.search, color: AppColors.textTertiary, size: 20),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                autofocus: true,
                autocorrect: false,
                style: AppTextStyles.bodyMedium.copyWith(
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  filled: false,
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.md,
                  ),
                  hintText: 'Search in conversation...',
                  hintStyle: AppTextStyles.bodyMedium.copyWith(
                    color: AppColors.textTertiary,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close search',
              onPressed: onClose,
              icon: const Icon(
                Icons.close,
                color: AppColors.textTertiary,
                size: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
