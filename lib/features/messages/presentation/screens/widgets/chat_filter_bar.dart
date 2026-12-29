import 'package:flutter/material.dart';

import '../../../../../app/colors.dart';
import '../../../../../app/durations.dart';
import '../../../../../app/radii.dart';
import '../../../../../app/spacing.dart';
import '../../../../../app/text_styles.dart';
import '../../../domain/entities/shoot_chat.dart';

/// Chats / Archived chats toggle above the inbox search. Same look as
/// `MeetingsTabBar`, but grows with large text.
class ChatFilterBar extends StatelessWidget {
  const ChatFilterBar({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final ChatRoomFilter selected;
  final ValueChanged<ChatRoomFilter> onChanged;

  static String _label(ChatRoomFilter filter) => switch (filter) {
    ChatRoomFilter.active => 'Chats',
    ChatRoomFilter.archived => 'Archived chats',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: AppColors.surfaceMid,
        borderRadius: AppRadii.xlAll,
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final filter in ChatRoomFilter.values)
              Expanded(child: _option(filter)),
          ],
        ),
      ),
    );
  }

  Widget _option(ChatRoomFilter filter) {
    final isActive = filter == selected;
    return Semantics(
      button: true,
      selected: isActive,
      inMutuallyExclusiveGroup: true,
      label: _label(filter),
      onTap: () => onChanged(filter),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(filter),
        child: AnimatedContainer(
          duration: AppDurations.fast,
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minHeight: AppSpacing.jumbo),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          decoration: BoxDecoration(
            gradient: isActive ? AppColors.goldHorizontalGradient : null,
            borderRadius: AppRadii.mldAll,
          ),
          alignment: Alignment.center,
          child: Text(
            _label(filter),
            textAlign: TextAlign.center,
            style: AppTextStyles.labelLarge.copyWith(
              color: isActive ? AppColors.textHeading : AppColors.white70,
            ),
          ),
        ),
      ),
    );
  }
}
