import 'package:flutter/material.dart';

import '../../../../../app/colors.dart';
import '../../../../../app/radii.dart';
import '../../../../../app/spacing.dart';
import '../../../../../app/text_styles.dart';
import '../../../../../shared/util/role_label.dart';

/// Corner next to the sender is nearly square; the rest are round.
BorderRadius messageBubbleRadius({required bool isMine}) => BorderRadius.only(
  topLeft: const Radius.circular(AppRadii.xxxl),
  topRight: const Radius.circular(AppRadii.xxxl),
  bottomLeft: Radius.circular(isMine ? AppRadii.xxxl : AppRadii.xs),
  bottomRight: Radius.circular(isMine ? AppRadii.xs : AppRadii.xxxl),
);

/// Initial shown beside the bottom of a received message.
class MessageSenderAvatar extends StatelessWidget {
  const MessageSenderAvatar({super.key, required this.name});

  static const double diameter = 28;

  final String name;

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    return ExcludeSemantics(
      child: Container(
        width: diameter,
        height: diameter,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          color: AppColors.primary20,
          shape: BoxShape.circle,
        ),
        child: Text(
          trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: AppTextStyles.buttonSmall.copyWith(color: AppColors.primary),
        ),
      ),
    );
  }
}

/// Sender name and role pill, at the top of a received message.
class MessageSenderName extends StatelessWidget {
  const MessageSenderName({super.key, required this.name, this.role});

  final String name;
  final String? role;

  @override
  Widget build(BuildContext context) {
    final formattedRole = roleLabel(role);
    // Wraps the role under the name when they do not fit on one line.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: AppSpacing.xxs,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.xs),
          child: Text(
            name.toUpperCase(),
            style: AppTextStyles.labelSmall.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
            ),
          ),
        ),
        if (formattedRole.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xxxs,
            ),
            decoration: BoxDecoration(
              color: AppColors.white10,
              borderRadius: AppRadii.fullAll,
            ),
            child: Text(
              formattedRole,
              style: AppTextStyles.labelSmall.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
          ),
      ],
    );
  }
}
