import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The geometry of the print sheet. Radii are deliberately small - the
/// editorial observatory reads as an instrument sheet, not an app-store
/// card deck - so the ink rules and hairlines carry the composition.
class AppRadius {
  const AppRadius._();

  static const double xs = 4;
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
}

class AppGradients {
  const AppGradients._();

  static const LinearGradient dailyFocus = LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: [Color(0xFF142422), Color(0xFF5E4D26), Color(0xFF936125)],
  );
}

/// Chart + heatmap keep their classic teal no matter what the app theme
/// does. They are pinned here (instead of reading `colorScheme.primary`)
/// so a theme change can never muddy the data visuals again.
class ChartColors {
  const ChartColors._();

  /// Trend line, heatmap cells, area fill, and every "this is study data"
  /// mark. Teal means data and nothing else.
  static const Color teal = Color(0xFF0F766E);

  /// Average reference line - lighter so it sits behind the data.
  static const Color tealBright = Color(0xFF4B9A8F);

  /// The heatmap ramp, five steps from untouched to a full study day.
  ///
  /// It used to be one alpha ramp over a single teal, which made every
  /// studied cell look the same on a light card - the grid said "you
  /// studied" and nothing about how much. Five literal steps also survive a
  /// theme change, and the darkest step is the same [teal] the charts use.
  ///
  /// Steps 1-3 are deliberately saturated. They used to start near-white,
  /// which left an ordinary study week reading as a pale wash - barely
  /// different from step 0 beside it on a white card.
  static const List<Color> heatmapRamp = [
    Color(0xFFE9EDF3), // untouched: a hair off the card, so the grid reads
    Color(0xFF9FD3C8), // a light day
    Color(0xFF5CB3A4), // a steady day
    Color(0xFF2E8C80), // a heavy day
    Color(0xFF0F766E), // the busiest day in the window
  ];

  /// Today, peak, and the goal line. Amber means "right now, and where you
  /// are aiming" - never a second data colour.
  static const Color amber = Color(0xFFC2620A);

  /// Up and down deltas.
  static const Color positive = Color(0xFF3F7A3A);

  /// At-risk, destructive.
  static const Color negative = Color(0xFFB3354A);

  /// Selected and interactive chrome only - the range selector, the focused
  /// chip. Indigo must never appear inside a data visual.
  static const Color interactive = Color(0xFF4A55A2);

  /// Month-day bars and the forecast chart's history: royal blue on light,
  /// sky on dark. A second data hue reserved for those two charts - an
  /// explicit user decision after a teal unification attempt made the month
  /// chart "the odd colour out" in the user's eyes. [monthBlueFor] picks the
  /// right one for the current brightness; never hardcode the pair directly.
  static const Color monthBlue = Color(0xFF2563EB);
  static const Color monthBlueDark = Color(0xFF3B82F6);

  /// The month/forecast blue for `brightness` - the one owner of the choice,
  /// so the two charts cannot drift apart on which blue they draw.
  static Color monthBlueFor(Brightness brightness) =>
      brightness == Brightness.dark ? monthBlueDark : monthBlue;
}

/// The page's neutral text ramp, by role rather than by "grey N".
///
/// The ink is warmed - the observatory reads as ink on paper, not a UI on a
/// screen - at the same measured luminance as the original cool ramp, so
/// every contrast ratio the ramp was tuned for still holds: the seed-derived
/// `onSurfaceVariant` measured ~2.9:1 against the light surface, well under
/// the 4.5:1 floor, which is why axis labels and captions read as smudges.
/// These are the measured pairs.
class AppText {
  const AppText._();

  /// Headings and figures. 16:1+ on the light paper.
  static const Color primaryLight = Color(0xFF23211B);
  static const Color primaryDark = Color(0xFFECEAE2);

  /// Labels, secondary copy. ~6:1.
  static const Color secondaryLight = Color(0xFF59574E);
  static const Color secondaryDark = Color(0xFFB5B2A6);

  /// Axis ticks, units, captions. ~4.9:1 on the paper - the floor, not a
  /// preference.
  static const Color mutedLight = Color(0xFF6D6B61);
  static const Color mutedDark = Color(0xFF99978B);
}

const Color _seedColor = Color(0xFF3F5AC2);

const List<Color> lessonPalette = [
  Color(0xFF247A73),
  Color(0xFFC06C3B),
  Color(0xFF7455B5),
  Color(0xFF4C7D3B),
  Color(0xFFB74567),
  Color(0xFF3C79AA),
  Color(0xFF9A5D13),
  Color(0xFF3E6B7A),
  Color(0xFF8B4A87),
  Color(0xFF6E7B2F),
  Color(0xFFB34B2E),
  Color(0xFF5268B3),
];

Color lessonColor(int? lessonId) {
  if (lessonId == null) return lessonPalette.first;
  return lessonPalette[lessonId % lessonPalette.length];
}

/// Readable foreground for a lesson-colour background.
///
/// Bold glyphs on saturated colors read better in white even where black
/// contrasts a hair more (white on `#C06C3B` still clears 3:1), so black is
/// reserved for genuinely light fills. One helper instead of a `Colors.white`
/// literal at every avatar, so the rule cannot drift per call site.
Color onLessonColor(Color background) {
  double channel(int byte) {
    final s = byte / 255.0;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4) as double;
  }

  final luminance = 0.2126 * channel((background.r * 255).round()) +
      0.7152 * channel((background.g * 255).round()) +
      0.0722 * channel((background.b * 255).round());
  return luminance > 0.35 ? Colors.black87 : Colors.white;
}

String lessonInitial(String name) {
  final trimmed = name.trim();
  return trimmed.isEmpty ? '?' : trimmed[0].toUpperCase();
}

ThemeData buildAppTheme({Brightness brightness = Brightness.light}) {
  final seedScheme = ColorScheme.fromSeed(
    seedColor: _seedColor,
    brightness: brightness,
  );
  // The print sheet: a warm paper page, white plates on it, ink text, and
  // hairlines instead of tint. The ink itself is the primary - every action
  // button is a solid ink block the way a masthead signs its sheet - so the
  // seed survives only under the hood for the roles the observatory never
  // shows.
  final colorScheme = brightness == Brightness.light
      ? seedScheme.copyWith(
          surface: const Color(0xFFF6F5F1),
          surfaceDim: const Color(0xFFECEAE4),
          surfaceBright: const Color(0xFFFFFFFF),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          // Plates. White, not tinted: separation is the hairline's job.
          surfaceContainerLow: const Color(0xFFFFFFFF),
          surfaceContainer: const Color(0xFFFFFFFF),
          surfaceContainerHigh: const Color(0xFFFBFAF7),
          surfaceContainerHighest: const Color(0xFFF0EEE7),
          onSurface: AppText.primaryLight,
          onSurfaceVariant: AppText.secondaryLight,
          outline: const Color(0xFFB6B2A5),
          outlineVariant: const Color(0xFFE3E1D8),
          // Ink primary: black actions on paper.
          primary: const Color(0xFF23211B),
          onPrimary: const Color(0xFFF6F5F1),
          primaryContainer: const Color(0xFFE7E5DC),
          onPrimaryContainer: const Color(0xFF23211B),
          secondaryContainer: const Color(0xFFE9E7DE),
          onSecondaryContainer: const Color(0xFF3A3831),
          inverseSurface: const Color(0xFF2C2A23),
          onInverseSurface: const Color(0xFFF1EFE8),
        )
      : seedScheme.copyWith(
          // The dark sheet: a deep warm ink where plates float one step up,
          // and the rule work inverts - rules print in paper-white.
          surface: const Color(0xFF14130F),
          surfaceDim: const Color(0xFF0F0E0B),
          surfaceBright: const Color(0xFF1C1B16),
          surfaceContainerLowest: const Color(0xFF0E0D0A),
          surfaceContainerLow: const Color(0xFF1A1915),
          surfaceContainer: const Color(0xFF1E1D18),
          surfaceContainerHigh: const Color(0xFF242219),
          surfaceContainerHighest: const Color(0xFF2B2A21),
          onSurface: AppText.primaryDark,
          onSurfaceVariant: AppText.secondaryDark,
          outline: const Color(0xFF4B493E),
          outlineVariant: const Color(0xFF2C2B23),
          primary: const Color(0xFFE9E7DF),
          onPrimary: const Color(0xFF191813),
          primaryContainer: const Color(0xFF34322A),
          onPrimaryContainer: const Color(0xFFE9E7DF),
          secondaryContainer: const Color(0xFF2C2B23),
          onSecondaryContainer: const Color(0xFFD9D7CD),
          inverseSurface: const Color(0xFFECEAE2),
          onInverseSurface: const Color(0xFF1C1B16),
        );
  final textTheme = _buildTextTheme(colorScheme);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    fontFamily: 'Vazirmatn',
    scaffoldBackgroundColor: colorScheme.surface,
    textTheme: textTheme,
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarThemeData(
      backgroundColor: colorScheme.surface,
      foregroundColor: colorScheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 2,
      surfaceTintColor: colorScheme.surfaceTint,
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: colorScheme.secondaryContainer,
      ),
      labelColor: colorScheme.onSecondaryContainer,
      unselectedLabelColor: colorScheme.onSurfaceVariant,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        // A hairline outline reads as depth on flat desktop surfaces without
        // the GPU cost of a shadow or blur. Borders are rasterized once with
        // the card itself, unlike BoxShadows which need an extra blur pass.
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      margin: EdgeInsets.zero,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      selectedColor: colorScheme.onSecondaryContainer,
      selectedTileColor: colorScheme.secondaryContainer,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 1,
      focusElevation: 2,
      hoverElevation: 2,
      highlightElevation: 3,
      backgroundColor: colorScheme.primary,
      foregroundColor: colorScheme.onPrimary,
      extendedTextStyle: textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      extendedPadding: const EdgeInsets.symmetric(horizontal: 20),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        side: BorderSide(color: colorScheme.outline),
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide(color: colorScheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide(color: colorScheme.error, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide(color: colorScheme.error, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      titleTextStyle: textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: colorScheme.onSurface,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide.none,
      labelStyle: textTheme.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    dividerTheme: DividerThemeData(color: colorScheme.outlineVariant, space: 1),
    // Keyboard focus must always be visible: the default Material focus ring
    // is too faint on the flat desktop surfaces used across the app, and the
    // 0.14 overlay it replaced disappeared over the tinted stat cards.
    focusColor: colorScheme.primary.withValues(alpha: 0.22),
    hoverColor: colorScheme.primary.withValues(alpha: 0.06),
    splashFactory: InkSparkle.splashFactory,
    // The app's own Jalali picker is a raw Dialog, but Material pickers can
    // still appear (e.g. time fields) - theme them instead of leaving
    // defaults that clash with the seed palette.
    datePickerTheme: DatePickerThemeData(
      backgroundColor: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
      ),
    ),
    // All static theme entries: resolved once per theme, zero per-frame cost.
    tooltipTheme: TooltipThemeData(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colorScheme.inverseSurface,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: textTheme.labelMedium?.copyWith(
        color: colorScheme.onInverseSurface,
      ),
      waitDuration: const Duration(milliseconds: 400),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(8),
      radius: const Radius.circular(8),
      minThumbLength: 48,
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final base = colorScheme.primary;
        if (states.contains(WidgetState.hovered)) {
          return base.withValues(alpha: 0.55);
        }
        if (states.contains(WidgetState.dragged)) {
          return base.withValues(alpha: 0.7);
        }
        return base.withValues(alpha: 0.38);
      }),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
      trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
      crossAxisMargin: 4,
      mainAxisMargin: 4,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colorScheme.onPrimary;
        }
        return colorScheme.outline;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colorScheme.primary;
        }
        return colorScheme.surfaceContainerHighest;
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colorScheme.primary;
        }
        return Colors.transparent;
      }),
      checkColor: WidgetStatePropertyAll(colorScheme.onPrimary),
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return BorderSide.none;
        }
        return BorderSide(color: colorScheme.outline, width: 1.5);
      }),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colorScheme.primary;
        }
        return colorScheme.outline;
      }),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colorScheme.primary,
      linearTrackColor: colorScheme.surfaceContainerHighest,
      circularTrackColor: colorScheme.surfaceContainerHighest,
      linearMinHeight: 6,
      refreshBackgroundColor: colorScheme.surfaceContainer,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colorScheme.primary,
      selectionColor: colorScheme.primaryContainer.withValues(alpha: 0.6),
      selectionHandleColor: colorScheme.primary,
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      color: colorScheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colorScheme.inverseSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    ),
    dataTableTheme: DataTableThemeData(
      headingTextStyle: textTheme.labelLarge?.copyWith(
        color: colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
      dataTextStyle: textTheme.bodyMedium,
      dividerThickness: 1,
    ),
    iconTheme: IconThemeData(color: colorScheme.onSurfaceVariant),
  );
}

TextTheme _buildTextTheme(ColorScheme colorScheme) {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: 'Vazirmatn',
  ).textTheme;

  return base.copyWith(
    displayMedium: base.displayMedium?.copyWith(fontWeight: FontWeight.w700),
    headlineMedium: base.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
    headlineSmall: base.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
    titleLarge: base.titleLarge?.copyWith(fontWeight: FontWeight.w800),
    titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    titleSmall: base.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    // The accessibility floors, stated once instead of trusted to the
    // platform: Material's labelSmall is 11sp and this Flutter version leaves
    // several roles without an explicit size at all, so the body and label
    // families are pinned here. Every chip, caption and axis tick inherits
    // these values instead of each site re-declaring its own.
    bodyLarge: base.bodyLarge?.copyWith(fontSize: 16),
    bodyMedium: base.bodyMedium?.copyWith(fontSize: 14),
    bodySmall: base.bodySmall?.copyWith(fontSize: 12),
    labelLarge: base.labelLarge?.copyWith(fontSize: 14),
    labelMedium: base.labelMedium?.copyWith(fontSize: 12),
    labelSmall: base.labelSmall?.copyWith(fontSize: 12),
  );
}
