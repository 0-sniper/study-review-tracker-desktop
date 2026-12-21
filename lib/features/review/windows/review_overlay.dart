import 'dart:ui';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../../shared/theme/app_theme.dart';
import '../../../core/formatting/fa_format.dart';
import '../../settings/services/theme_preference_service.dart';

class ReviewOverlayApp extends StatefulWidget {
  const ReviewOverlayApp({super.key});

  @override
  State<ReviewOverlayApp> createState() => _ReviewOverlayAppState();
}

class _ReviewOverlayAppState extends State<ReviewOverlayApp> {
  String _lessonName = 'مرور در حال اجراست';
  String _sessionTitle = '';
  Duration _elapsed = Duration.zero;
  bool _paused = false;
  bool _isHovered = false;
  bool _commandInFlight = false;
  ThemeMode _themeMode = ThemeMode.system;
  final _themePreferenceService = const ThemePreferenceService();

  @override
  void initState() {
    super.initState();
    _initializeWindow();
    _restoreThemeMode();
  }

  /// The overlay runs in its own engine but reads the same SharedPreferences,
  /// so it follows the theme the user cycled in the main window.
  Future<void> _restoreThemeMode() async {
    final saved = await _themePreferenceService.load();
    if (!mounted) return;
    setState(() => _themeMode = saved);
  }

  Future<void> _initializeWindow() async {
    await windowManager.ensureInitialized();
    final controller = await WindowController.fromCurrentEngine();
    await controller.setWindowMethodHandler((call) async {
      if (call.method == 'review_state') {
        final data = Map<String, dynamic>.from(call.arguments as Map);
        if (mounted) {
          setState(() {
            _lessonName = data['lessonName'] as String? ?? _lessonName;
            _sessionTitle = data['sessionTitle'] as String? ?? '';
            _elapsed = Duration(seconds: data['elapsedSeconds'] as int? ?? 0);
            _paused = data['paused'] as bool? ?? false;
          });
        }
      }
      return null;
    });
    // The main window pushes state immediately after show(), but this engine
    // registers its handler asynchronously during boot - pushes that land
    // first were rejected with CHANNEL_UNREGISTERED for a month. Signal
    // readiness so the main window waits instead of pushing into the void.
    try {
      final all = await WindowController.getAll();
      final mainWindow = all
          .where((window) => window.arguments != 'review-overlay')
          .firstOrNull;
      await mainWindow?.invokeMethod(
        'overlay_ready',
        {'windowId': controller.windowId},
      );
    } catch (_) {
      // Best-effort: without the signal the main window still pushes after
      // its ready timeout, so a missed signal only costs the first ticks.
    }
    const options = WindowOptions(
      size: Size(380, 100),
      minimumSize: Size(380, 100),
      maximumSize: Size(380, 100),
      backgroundColor: Colors.transparent,
      skipTaskbar: true,
      titleBarStyle: TitleBarStyle.hidden,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setAsFrameless();
      await windowManager.setResizable(false);
      await windowManager.setAlwaysOnTop(true);
      // Position relative to the active display so the always-on-top overlay
      // remains visible across different resolutions and monitor layouts.
      await windowManager.setAlignment(Alignment.bottomRight);
    });
  }

  Future<void> _sendCommand(String command) async {
    if (_commandInFlight) return;
    setState(() => _commandInFlight = true);
    try {
      // Visibility is owned by the main window, which hides this overlay once
      // the session is actually saved. Hiding here first meant a failed save
      // left the session running with no visible controls.
      final all = await WindowController.getAll();
      final mainWindow = all
          .where((window) => window.arguments != 'review-overlay')
          .firstOrNull;
      if (mainWindow != null) {
        await mainWindow.invokeMethod('review_command', {'command': command});
      }
    } finally {
      if (mounted) setState(() => _commandInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: _themeMode,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: MouseRegion(
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                  child: Builder(
                    builder: (context) {
                      final theme = Theme.of(context);
                      final colors = theme.colorScheme;
                      final accent = _paused ? colors.tertiary : colors.primary;
                      final isIdle = !_isHovered;
                      final title =
                          _sessionTitle.isEmpty ? _lessonName : _sessionTitle;
                      final textColor = colors.onSurface.withValues(
                        alpha: isIdle ? 0.82 : 1,
                      );
                      final secondaryTextColor = colors.onSurfaceVariant
                          .withValues(alpha: isIdle ? 0.78 : 1);

                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          // Only the surface becomes quieter at idle. Never
                          // fade the entire Flutter window: doing so makes
                          // desktop pixels show through the text and controls.
                          color: colors.surfaceContainerHigh.withValues(
                            alpha: theme.brightness == Brightness.dark
                                ? (isIdle ? 0.42 : 0.82)
                                : (isIdle ? 0.36 : 0.90),
                          ),
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(
                            color: Colors.white.withValues(
                              alpha: isIdle ? 0.10 : 0.34,
                            ),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isIdle ? 0.07 : 0.25,
                              ),
                              blurRadius: isIdle ? 18 : 28,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: accent.withValues(
                                  alpha: isIdle ? 0.08 : 0.18,
                                ),
                              ),
                              child: Icon(
                                _paused
                                    ? Icons.pause_rounded
                                    : Icons.timer_outlined,
                                color: accent.withValues(
                                  alpha: isIdle ? 0.68 : 1,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textDirection: TextDirection.rtl,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: textColor,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    faStopwatch(_elapsed),
                                    textDirection: TextDirection.ltr,
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      color: secondaryTextColor,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton.filledTonal(
                              tooltip: _paused ? 'ادامهٔ مرور' : 'توقف موقت',
                              onPressed: _commandInFlight
                                  ? null
                                  : () => _sendCommand(
                                        _paused ? 'resume' : 'pause',
                                      ),
                              icon: Icon(
                                _paused
                                    ? Icons.play_arrow_rounded
                                    : Icons.pause_rounded,
                              ),
                            ),
                            const SizedBox(width: 2),
                            IconButton(
                              tooltip: 'پایان و ذخیره',
                              onPressed: _commandInFlight
                                  ? null
                                  : () => _sendCommand('stop'),
                              icon: Icon(
                                Icons.stop_rounded,
                                color: colors.error.withValues(
                                  alpha: isIdle ? 0.70 : 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
