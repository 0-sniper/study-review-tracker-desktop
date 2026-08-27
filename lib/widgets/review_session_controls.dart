import 'dart:ui';

import 'package:flutter/material.dart';

import '../utils/time_utils.dart';
import '../view_models/active_review_view_model.dart';

/// Desktop-only floating controls for an active review. The widget stays
/// intentionally translucent until hovered, so it remains available without
/// distracting from the lesson content.
class ReviewSessionControls extends StatefulWidget {
  const ReviewSessionControls({
    super.key,
    required this.viewModel,
    required this.onStopped,
  });

  final ActiveReviewViewModel viewModel;
  final VoidCallback onStopped;

  @override
  State<ReviewSessionControls> createState() => _ReviewSessionControlsState();
}

class _ReviewSessionControlsState extends State<ReviewSessionControls>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _stopReview() async {
    final error = await widget.viewModel.stop();
    widget.onStopped();
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        if (!widget.viewModel.isRunning) return const SizedBox.shrink();
        final isPaused = widget.viewModel.isPaused;
        final accent = isPaused ? colors.tertiary : colors.primary;

        return MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 220),
            opacity: _isHovered ? 1 : 0.66,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 292,
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh.withValues(
                      alpha: theme.brightness == Brightness.dark ? 0.72 : 0.84,
                    ),
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha:
                            theme.brightness == Brightness.dark ? 0.16 : 0.78,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 30,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, _) {
                          final scale = isPaused
                              ? 1.0
                              : 0.94 + (_pulseController.value * 0.06);
                          return Transform.scale(
                            scale: scale,
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: accent.withValues(alpha: 0.18),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.58),
                                ),
                              ),
                              child: Icon(
                                isPaused
                                    ? Icons.pause_rounded
                                    : Icons.timer_outlined,
                                size: 22,
                                color: accent,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isPaused
                                  ? 'مرور متوقف است'
                                  : 'مرور در حال اجراست',
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              formatHms(widget.viewModel.elapsed),
                              textDirection: TextDirection.ltr,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: isPaused ? 'ادامهٔ مرور' : 'توقف موقت',
                        onPressed: isPaused
                            ? widget.viewModel.resume
                            : widget.viewModel.pause,
                        icon: Icon(
                          isPaused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                        ),
                      ),
                      const SizedBox(width: 2),
                      IconButton(
                        tooltip: 'پایان و ذخیره',
                        onPressed: _stopReview,
                        icon: Icon(Icons.stop_rounded, color: colors.error),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
