import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../app/colors.dart';
import '../../../../../app/spacing.dart';
import '../../../../../app/text_styles.dart';
import '../../../domain/entities/message.dart';
import 'message_sender.dart';

/// Voice-note bubble. Playback wiring lands later — this is presentation
/// only: play/pause button toggles a local bool, waveform is static.
class AudioBubble extends StatefulWidget {
  const AudioBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.senderRole,
    this.senderName,
  });

  final Message message;
  final bool isMine;
  final String? senderRole;

  /// Resolved from chat-details `participants.items` via id match. Falls back
  /// to `message.senderName` when null/empty.
  final String? senderName;

  String get _displayName => (senderName != null && senderName!.isNotEmpty)
      ? senderName!
      : message.senderName;

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  bool _playing = false;

  String _format(Duration d) {
    final mm = d.inMinutes.toString().padLeft(2, '0');
    final ss = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.message.file;
    final duration = Duration(milliseconds: file?.durationMs ?? 0);
    final bg = widget.isMine ? AppColors.primary : AppColors.surfaceMid;
    final fg = widget.isMine ? AppColors.textDark : AppColors.textPrimary;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenH,
        vertical: AppSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: widget.isMine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          if (!widget.isMine) ...[
            MessageSenderAvatar(name: widget._displayName),
            const SizedBox(width: AppSpacing.sm),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment: widget.isMine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.smd,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: messageBubbleRadius(isMine: widget.isMine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.isMine) ...[
                        MessageSenderName(
                          name: widget._displayName,
                          role: widget.senderRole,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                      ],
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            button: true,
                            label: _playing
                                ? 'Pause voice note'
                                : 'Play voice note',
                            child: InkResponse(
                              onTap: () => setState(() => _playing = !_playing),
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: fg.withValues(alpha: 0.12),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  _playing ? Icons.pause : Icons.play_arrow,
                                  color: fg,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          // Shrinks on small phones with large text.
                          Flexible(
                            child: SizedBox(
                              width: 120,
                              height: 24,
                              child: CustomPaint(
                                painter: _WaveformPainter(color: fg),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            _format(duration),
                            style: AppTextStyles.labelSmall.copyWith(color: fg),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({required this.color});

  final Color color;
  static const int _barCount = 28;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(7);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.8)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    final spacing = size.width / _barCount;
    for (var i = 0; i < _barCount; i++) {
      final x = spacing * i + spacing / 2;
      final amp = (rng.nextDouble() * 0.7) + 0.15;
      final h = size.height * amp;
      final y0 = (size.height - h) / 2;
      canvas.drawLine(Offset(x, y0), Offset(x, y0 + h), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.color != color;
}
