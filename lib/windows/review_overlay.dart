import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' show DisplayManager;
import 'package:window_manager/window_manager.dart';

import '../core/platform/window_placement.dart';

import '../core/formatting/fa_format.dart';
import '../models/session_goal_progress.dart';
import '../services/session_goal_preference_service.dart';
import '../services/theme_preference_service.dart';
import '../theme/app_theme.dart';

class ReviewOverlayApp extends StatefulWidget {
  const ReviewOverlayApp({super.key});

  @override
  State<ReviewOverlayApp> createState() => _ReviewOverlayAppState();
}

class _ReviewOverlayAppState extends State<ReviewOverlayApp> {
  String _lessonName = 'مرور در حال اجراست';
  String _sessionTitle = '';
  Duration _elapsed = Duration.zero;
  int _goalSeconds = SessionGoalPreferenceService.defaultMinutes * 60;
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
    final controller = await WindowController.fromCurrentEngine();
    await controller.setWindowMethodHandler((call) async {
      if (call.method == 'review_state') {
        final data = Map<String, dynamic>.from(call.arguments as Map);
        if (mounted) {
          setState(() {
            _lessonName = data['lessonName'] as String? ?? _lessonName;
            _sessionTitle = data['sessionTitle'] as String? ?? '';
            _elapsed = Duration(seconds: data['elapsedSeconds'] as int? ?? 0);
            _goalSeconds = data['goalSeconds'] as int? ?? _goalSeconds;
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
      await mainWindow?.invokeMethod('overlay_ready', {
        'windowId': controller.windowId,
      });
    } catch (_) {
      // Best-effort: without the signal the main window still pushes after
      // its ready timeout, so a missed signal only costs the first ticks.
    }
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;
    const size = Size(380, 100);
    window.titleBarStyle = TitleBarStyle.hidden;
    window.minimumSize = size.toNative();
    window.maximumSize = size.toNative();
    window.backgroundColor = const Color(0x00000000).toNative();
    window.isVisibleInTaskbar = false;
    window.setSize(size.toNative(), false);
    window.setFrameless(true);
    window.isResizable = false;
    window.isAlwaysOnTop = true;
    // Position relative to the active display so the always-on-top overlay
    // remains visible across different resolutions and monitor layouts.
    window.position = _activeDisplayPosition(size).toNative();
  }

  /// The bottom-right corner of the working area of the display under the
  /// cursor - where `Alignment.bottomRight` used to put this window.
  Offset _activeDisplayPosition(Size size) {
    final displayManager = DisplayManager.instance;
    final cursor = displayManager.getCursorPosition().toOffset();
    final display =
        displayManager.getAll().where((candidate) {
          return (candidate.position.toOffset() & candidate.size.toSize())
              .contains(cursor);
        }).firstOrNull ??
        displayManager.getPrimary();
    if (display == null) return Offset.zero;
    return bottomRightPosition(
      windowSize: size,
      workArea: display.workArea.toRect(),
    );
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
      home: ReviewOverlayBody(
        onHoverChanged: (hovered) => setState(() => _isHovered = hovered),
        child: ReviewOverlayCard(
          lessonName: _lessonName,
          sessionTitle: _sessionTitle,
          elapsed: _elapsed,
          goal: Duration(seconds: _goalSeconds),
          paused: _paused,
          hovered: _isHovered,
          commandInFlight: _commandInFlight,
          onTogglePause: () => _sendCommand(_paused ? 'resume' : 'pause'),
          onStop: () => _sendCommand('stop'),
        ),
      ),
    );
  }
}

/// The window shell of the floating strip: a transparent [Scaffold] that lets
/// the card's rounded corners show through, wrapped in the hover region the
/// card reads its idle/focused state from.
///
/// This deliberately contains **no [BackdropFilter]**. The strip is a
/// separate, frameless, always-on-top engine over a transparent window, and a
/// backdrop blur drawn there samples the desktop through the engine's shader
/// path; that first draw took the whole app down with an access violation in
/// `flutter_windows.dll` (`StateManager11::applyTexturesForSRVs`) once the
/// Windows SDK moved past 3.47.9. The card is opaque enough to stay readable
/// on its own, so the blur bought looks at the price of a crash.
/// `test/review_overlay_test.dart` pins its absence.
class ReviewOverlayBody extends StatelessWidget {
  const ReviewOverlayBody({
    super.key,
    required this.child,
    this.onHoverChanged,
  });

  final Widget child;
  final ValueChanged<bool>? onHoverChanged;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: MouseRegion(
          onEnter: (_) => onHoverChanged?.call(true),
          onExit: (_) => onHoverChanged?.call(false),
          child: Padding(padding: const EdgeInsets.all(4), child: child),
        ),
      ),
    );
  }
}

/// The content of the floating review window at its real 380x100 size.
///
/// Public so a widget test can render and measure the card without the
/// desktop window plugin. The app owns hover/paused/command state; the card
/// owns only the visual language and the goal calculation, which it shares
/// with the main timer through [SessionGoalProgress].
class ReviewOverlayCard extends StatelessWidget {
  const ReviewOverlayCard({
    super.key,
    required this.lessonName,
    required this.sessionTitle,
    required this.elapsed,
    required this.goal,
    required this.paused,
    required this.hovered,
    required this.commandInFlight,
    required this.onTogglePause,
    required this.onStop,
  });

  final String lessonName;
  final String sessionTitle;
  final Duration elapsed;
  final Duration goal;
  final bool paused;
  final bool hovered;
  final bool commandInFlight;
  final VoidCallback onTogglePause;
  final VoidCallback onStop;

  /// How far text may scale inside the fixed 100px window.
  ///
  /// A 380x100 always-on-top strip has no room to grow with a scaled text
  /// setting. The card keeps its type at the base scale so the fixed window
  /// can never clip at 200%; the main window carries the full-scale readout,
  /// the long copy, and every control.
  static const double maxTextScale = 1.0;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxTextScale,
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final colors = theme.colorScheme;
          final accent = paused ? colors.tertiary : colors.primary;
          final isIdle = !hovered;
          final title = sessionTitle.isEmpty ? lessonName : sessionTitle;
          final textColor = colors.onSurface.withValues(
            alpha: isIdle ? 0.82 : 1,
          );
          final mutedText = colors.onSurfaceVariant.withValues(
            alpha: isIdle ? 0.78 : 1,
          );
          final progress = SessionGoalProgress(elapsed: elapsed, goal: goal);
          final reached = progress.reached;
          final goalLabel = reached
              ? rtl('${faPercent(progress.percent)} $kMiddleDot هدف کامل شد')
              : rtl(
                  '${faPercent(progress.percent)} $kMiddleDot '
                  '${faDurationPlain(progress.remainingSeconds)} مانده',
                );
          final goalSemantics = reached
              ? 'هدف این جلسه کامل شد؛ جلسه ادامه دارد.'
              : 'هدف این جلسه ${faPercent(progress.percent)}؛ '
                    '${faDurationPlain(progress.remainingSeconds)} مانده';

          return AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              // Only the surface becomes quieter at idle. Never fade the
              // entire Flutter window: doing so makes desktop pixels show
              // through the text and controls.
              //
              // The alphas are near-opaque because the strip has no backdrop
              // blur behind it any more (see [ReviewOverlayBody]): anything
              // the desktop shows through now lands directly under the text
              // instead of under a frosted pane.
              color: colors.surfaceContainerHigh.withValues(
                alpha: theme.brightness == Brightness.dark
                    ? (isIdle ? 0.88 : 0.97)
                    : (isIdle ? 0.90 : 0.98),
              ),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: Colors.white.withValues(alpha: isIdle ? 0.10 : 0.34),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isIdle ? 0.07 : 0.25),
                  blurRadius: isIdle ? 18 : 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: isIdle ? 0.08 : 0.18),
                      ),
                      child: Icon(
                        paused ? Icons.pause_rounded : Icons.timer_outlined,
                        color: accent.withValues(alpha: isIdle ? 0.68 : 1),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.rtl,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: textColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              // The goal is the one reading that must stay
                              // legible next to the title: percent complete
                              // and the time left, or the reached state. It is
                              // flexible so a long Persian label ellipsizes
                              // instead of overflowing the fixed window.
                              Flexible(
                                flex: 3,
                                child: Semantics(
                                  liveRegion: reached,
                                  label: goalSemantics,
                                  child: ExcludeSemantics(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (reached) ...[
                                          const Icon(
                                            Icons.emoji_events_outlined,
                                            size: 13,
                                            color: ChartColors.positive,
                                          ),
                                          const SizedBox(width: 3),
                                        ],
                                        Flexible(
                                          child: Text(
                                            goalLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textDirection: TextDirection.rtl,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: reached
                                                      ? ChartColors.positive
                                                      : mutedText,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          // The clock is the reason this window exists, so it
                          // outranks the title and stays in the ink colour
                          // even while the surface dims at idle.
                          Text(
                            faStopwatch(elapsed),
                            textDirection: TextDirection.ltr,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: textColor,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: paused ? 'ادامهٔ مرور' : 'توقف موقت',
                      onPressed: commandInFlight ? null : onTogglePause,
                      icon: Icon(
                        paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      ),
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: 'پایان و ذخیره',
                      onPressed: commandInFlight ? null : onStop,
                      icon: Icon(
                        Icons.stop_rounded,
                        color: colors.error.withValues(
                          alpha: isIdle ? 0.70 : 1,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: progress.fraction,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(99),
                    color: reached
                        ? ChartColors.positive
                        : accent.withValues(alpha: isIdle ? 0.55 : 1),
                    backgroundColor: colors.onSurface.withValues(alpha: 0.10),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
