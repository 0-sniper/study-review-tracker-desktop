# گزارش اعتبارسنجی موکاپ‌ها
# Mockup Validation Report

Date: 2026-10-30
Scope: `docs/mission/mockups` only. No application source, tests, dependencies, direction palettes, or copy were changed.

## Capture Method

The shared browser surface has a 990×550 viewport even when the page's CSS viewport is emulated larger. A normal viewport screenshot therefore cuts off the right side. Brave headless was also tried with an isolated temporary profile, but it stalled without producing an image.

The reliable path was Playwright full-page capture of one frame at a time:

1. Render exactly one frame in `cap.html` and wait for `window.__capReady` and `document.fonts.ready`.
2. Capture the full page at the frame's CSS pixel size plus the 60px stage offset.
3. Crop `(0, 60, frameWidth, frameHeight)` without resampling.
4. Check the saved PNG's dimensions against the plan matrix.

A probe capture produced 1366×796 for a 1366×736 frame. The final crop was pixel-for-pixel frame size. All final files were checked against their expected dimensions.

## PNG Set

All 66 planned PNGs exist in `shots/`:

- 36 primary screens: `review`, `session`, `history`, `stats`, `settings`, and `specimen` × `ledger`, `lab`, and `midnight` × `light` and `dark`, all 1366×736.
- 24 responsive captures: `review` and `stats` × three directions × two themes × `compact` (1000×700) and `wide` (1920×1080).
- 6 text-scale captures: `review` and `stats` × three directions, light theme, `tscale=2`. Their heights follow the content and range from 990px to 1320px.

The 66 files total 5,958,850 bytes. The capture runs confirmed the real Vazirmatn font was loaded. The regular, responsive, and 200% frame bounds matched the expected dimensions; the relevant `cap.html` overflow scan returned no clipped frames.

Compact statistics layouts use an internal scroll region when their content exceeds the 700px window. Their PNGs preserve the 1000×700 viewport; content below the fold remains available by scrolling in the live mockup. The six regular statistics layouts were separately compacted so all sections fit inside the 1366×736 frame without internal scrolling.

## Specimen Verification

All six regular specimen frames report `clipped: []` at 1366×736. Each rendered frame contains one measured contrast table with 11 role rows, two comparison samples (normalized radar and horizontal bars), and nine computed color swatches. The `specimen-midnight-dark.png` output was visually inspected after capture; the table, charts, swatches, labels, and component examples are visible in the frame.

The contrast table reads computed colors from each rendered theme. Some pairs are below WCAG AA's 4.5:1 normal-text threshold; those values remain visible rather than being hidden by changing the direction palettes, which were out of scope.

## Changes in This Pass

- Added a specimen-only compact three-column layout, measured contrast table, and two comparison samples; verified them in all six regular frames.
- Added scoped compact spacing and chart sizing for statistics mockups. All six regular stats variants now fit their 1366×736 frames without clipping or internal scrolling.
- Bumped the mockup CSS/JS cache keys to v8.
- Generated and dimension-checked the complete 66-file PNG set.

## Unchanged

- `lib/`, `test/`, and `pubspec.yaml` were not changed.
- Direction palettes, the pinned month-blue decision, and mockup copy were not changed.
- No synthetic font weights were added; only weights 400 and 700 are used.
- فونت: هیچ وزن مصنوعی ساخته نشد؛ فقط ۴۰۰ و ۷۰۰.
