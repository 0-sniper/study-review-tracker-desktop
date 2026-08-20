import 'dart:ui';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../theme/app_theme.dart';
import '../utils/time_utils.dart';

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

  @override
  void initState() {
    super.initState();
    _initializeWindow();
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
      await windowManager.setPosition(const Offset(980, 620));
    });
  }

  Future<void> _sendCommand(String command) async {
    // Stop should disappear immediately, even if the main window is busy
    // writing the session to SQLite or is temporarily behind another app.
    if (command == 'stop') {
      await windowManager.hide();
    }
    final all = await WindowController.getAll();
    final mainWindow = all.where((window) => window.arguments != 'review-overlay').firstOrNull;
    if (mainWindow != null) {
      await mainWindow.invokeMethod('review_command', {'command': command});
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: MouseRegion(
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              opacity: _isHovered ? 1.0 : 0.36,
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
                    return Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),

                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh.withValues(
                          alpha: theme.brightness == Brightness.dark ? 0.82 : 0.9,
                        ),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.34)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.25),
                            blurRadius: 28,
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
                              color: accent.withValues(alpha: 0.18),
                            ),
                            child: Icon(_paused ? Icons.pause_rounded : Icons.timer_outlined, color: accent),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _sessionTitle.isEmpty ? _lessonName : _sessionTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  formatHms(_elapsed),
                                  textDirection: TextDirection.ltr,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton.filledTonal(
                            tooltip: _paused ? 'ادامهٔ مرور' : 'توقف موقت',
                            onPressed: () => _sendCommand(_paused ? 'resume' : 'pause'),
                            icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            tooltip: 'پایان و ذخیره',
                            onPressed: () => _sendCommand('stop'),
                            icon: Icon(Icons.stop_rounded, color: colors.error),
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
      ),
    );
  }
}
