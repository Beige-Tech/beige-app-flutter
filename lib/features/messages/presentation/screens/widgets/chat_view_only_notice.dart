import 'package:flutter/material.dart';

import '../../../../../app/colors.dart';
import '../../../../../app/spacing.dart';
import '../../../../../app/text_styles.dart';
import '../../../domain/entities/shoot_chat.dart';

/// Replaces the composer in archived and read-only chats.
class ChatViewOnlyNotice extends StatelessWidget {
  const ChatViewOnlyNotice({super.key, required this.status});

  final ChatRoomStatus status;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.screenH,
          vertical: AppSpacing.md,
        ),
        child: Text(
          status == ChatRoomStatus.archived
              ? 'This chat is archived. You can read messages but not reply.'
              : 'This chat is read-only. You can read messages but not reply.',
          textAlign: TextAlign.center,
          style: AppTextStyles.bodySmall.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
