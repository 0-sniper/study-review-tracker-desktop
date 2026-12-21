import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/widgets/common/chart_tip_card.dart';

/// The floating readout must sit BESIDE its anchor dot, never on top of
/// it: beside on the roomier side, clamped inside the chart.
void main() {
  const cardW = 150.0;
  const cardH = 96.0;
  const chart = Size(568, 190);

  Offset place(double ax, double ay) => chartTipPlacement(
        anchor: Offset(ax, ay),
        chartSize: chart,
        cardWidth: cardW,
        cardHeight: cardH,
      );

  test('left-half anchor puts the card on the right', () {
    final at = place(100, 95);
    expect(at.dx, 112);
    expect(at.dy, 47);
  });

  test('right-half anchor puts the card on the left', () {
    // 500 + 12 + 150 > 568, so the card flips left of the dot.
    final at = place(500, 95);
    expect(at.dx, 500 - 12 - cardW);
    expect(at.dy, 47);
  });

  test('the card never covers its own anchor', () {
    for (final ax in [40.0, 200.0, 400.0, 520.0]) {
      for (final ay in [10.0, 95.0, 180.0]) {
        final at = place(ax, ay);
        final coversX = at.dx < ax && ax < at.dx + cardW;
        final coversY = at.dy < ay && ay < at.dy + cardH;
        expect(
          coversX && coversY,
          isFalse,
          reason: 'anchor ($ax, $ay) covered by card at $at',
        );
      }
    }
  });

  test('tiny charts clamp the card inside', () {
    final at = chartTipPlacement(
      anchor: const Offset(10, 10),
      chartSize: const Size(100, 60),
      cardWidth: cardW,
      cardHeight: cardH,
    );
    expect(at.dx, 0);
    expect(at.dy, 0);
  });
}
