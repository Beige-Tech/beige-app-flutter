import 'package:flutter/material.dart';

import '../../../../../app/colors.dart';
import '../../../../../app/spacing.dart';
import '../../../../../app/text_styles.dart';

/// Trailing row that requests the next page when it is built. Works even when
/// hidden rooms leave too few rows to scroll.
class LoadMoreRow extends StatefulWidget {
  const LoadMoreRow({
    super.key,
    required this.failed,
    required this.busy,
    required this.onLoad,
  });

  final bool failed;
  final bool busy;
  final Future<void> Function() onLoad;

  @override
  State<LoadMoreRow> createState() => _LoadMoreRowState();
}

class _LoadMoreRowState extends State<LoadMoreRow> {
  @override
  void initState() {
    super.initState();
    _request();
  }

  /// Still on screen after a page arrived, so keep going.
  @override
  void didUpdateWidget(LoadMoreRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _request();
  }

  void _request() {
    if (widget.failed || widget.busy) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onLoad();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Center(
        child: widget.failed
            ? TextButton(
                onPressed: widget.onLoad,
                child: Text(
                  'Could not load more. Retry',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: AppColors.primary,
                  ),
                ),
              )
            : const SizedBox.square(
                dimension: AppSpacing.xxl,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
      ),
    );
  }
}
