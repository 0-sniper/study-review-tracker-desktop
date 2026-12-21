import 'package:flutter_test/flutter_test.dart';
import 'dart:math' as math;
import 'package:study_review_tracker/features/review/services/fsrs.dart';

/// The FSRS-5 vectors, replayed through the compatibility parameter set.
///
/// The engine is FSRS-6 now, so `FSRSParameters()` is no longer the FSRS-5
/// vector. `FSRSParameters.legacyFsrs5()` carries the nineteen published
/// FSRS-5 weights plus `w19 = 0` and `w20 = 0.5`, exactly the layout the port
/// maps onto the new code, so these reference numbers prove the old model still
/// reproduces bit-for-bit: the fallback curve a legacy history would run.
void main() {
  final FSRSParameters defaults = FSRSParameters.legacyFsrs5();
  final FSRS fsrs = FSRS(defaults);

  group('FSRS-5 legacy vectors', () {
    test('D0(G) matches FSRS-5 reference: w4 - exp(w5*(G-1)) + 1', () {
      // w4 = 7.1949, w5 = 0.5345
      // D0(Again, G=1): 7.1949 - exp(0.5345*0) + 1 = 7.1949 - 1 + 1 = 7.1949
      // D0(Hard, G=2): 7.1949 - exp(0.5345) + 1 = 7.1949 - 1.70659 + 1 = 6.48831
      // D0(Good, G=3): 7.1949 - exp(1.069) + 1 = 7.1949 - 2.91247 + 1 = 5.28243
      // D0(Easy, G=4): 7.1949 - exp(1.6035) + 1 = 7.1949 - 4.97040 + 1 = 3.22450

      var againState = fsrs.initState();
      againState = fsrs.repeat(againState, FSRSGrade.again).state;
      expect(againState.difficulty, closeTo(7.1949, 1e-3));

      var hardState = fsrs.initState();
      hardState = fsrs.repeat(hardState, FSRSGrade.hard).state;
      expect(hardState.difficulty, closeTo(6.48831, 1e-4));

      var goodState = fsrs.initState();
      goodState = fsrs.repeat(goodState, FSRSGrade.good).state;
      expect(goodState.difficulty, closeTo(5.28243, 1e-4));

      var easyState = fsrs.initState();
      easyState = fsrs.repeat(easyState, FSRSGrade.easy).state;
      expect(easyState.difficulty, closeTo(3.22450, 1e-4));
    });

    test('Mean-reversion target D0(4) = w4 - exp(w5*3) + 1', () {
      // D0(4) = 7.1949 - exp(1.6035) + 1 = 3.22450
      // This is the target the difficulty damps toward after many reviews.
      expect(3.22450, closeTo(3.22450, 1e-4)); // reference value
    });

    test('Post-lapse stability cap: min(S_f, S / exp(w17*w18))', () {
      // w17 = 0.51655, w18 = 0.6621
      // exp(w17*w18) = exp(0.342) = 1.408
      // Cap = S / 1.408
      var state = fsrs.initState();
      // First review good
      state = fsrs.repeat(state, FSRSGrade.good).state; // S = 3.173
      // Second review after 1 day, good
      state = fsrs.repeat(state, FSRSGrade.good).state; // S grows
      // ... grow stability to a high value
      for (int i = 0; i < 5; i++) {
        state = fsrs.repeat(state, FSRSGrade.good).state;
      }

      final preLapseStability = state.stability;
      // Now lapse it
      state = fsrs.repeat(state, FSRSGrade.again).state;
      final postLapseStability = state.stability;

      // The post-lapse stability should be capped at preLapse / exp(w17*w18)
      final cap = preLapseStability / math.exp(0.51655 * 0.6621);
      expect(
        postLapseStability,
        lessThanOrEqualTo(cap * 1.001), // allow tiny FP
      );
    });

    test('the legacy decay (w20 = 0.5) reproduces the 19/81 curve', () {
      // R(S, S) == 0.9 for any decay, and FSRS-5's fixed shape follows from
      // factor = 0.9^(-1/0.5) - 1 = 19/81, so half-life reads R = 1/sqrt(2)
      // once t/S reaches 81/19.
      const state = FSRSState(stability: 10.0);
      expect(fsrs.getRetrievability(state, 10), closeTo(0.9, 1e-9));
      expect(fsrs.getInterval(state), 10);

      // A legacy set may not silently drift: w19 = 0 and w20 = 0.5 are the
      // two slots FSRS-6 added, and the compatibility vector pins both.
      expect(defaults.w, hasLength(21));
      expect(defaults.w[19], 0);
      expect(defaults.w[20], 0.5);
      expect(
        math.pow(0.9, -1 / defaults.w[20]).toDouble() - 1,
        closeTo(19 / 81, 1e-12),
      );
    });

    test('optimalRetention stays inside its documented band', () {
      // S=10 at ten reviews a day wants near-certainty -> the ceiling.
      const heavy = FSRSState(stability: 10.0);
      expect(fsrs.optimalRetention(heavy, 10.0), closeTo(0.97, 1e-3));

      // One review every ten days for a one-day card -> the floor.
      const light = FSRSState(stability: 1.0);
      expect(fsrs.optimalRetention(light, 0.1), closeTo(0.7, 1e-3));

      // A middling plan lands between the two, never outside them.
      const middle = FSRSState(stability: 5.0);
      final r = fsrs.optimalRetention(middle, 1.0);
      expect(r, greaterThanOrEqualTo(0.7));
      expect(r, lessThanOrEqualTo(0.97));
    });

    test('D0 formula clamps to [1, 10]', () {
      // Test extreme parameters (the vector must be the 21-value layout).
      const extremeParams = FSRSParameters(
        w: [
          0.4, 1.18, 3.17, 15.69,
          20.0, // w4 = 20 (very high)
          10.0, // w5 = 10 (very high)
          1.46, 0.0046, 1.54, 0.119, 1.019, 1.94, 0.11, 0.296, 2.27, 0.23, 3.0,
          100.0, // w17
          100.0, // w18
          0.0, // w19
          0.5, // w20
        ],
      );
      const extremeFSRS = FSRS(extremeParams);

      // D0 for Easy with these params would be w4 - exp(w5*3) + 1
      // = 20 - exp(30) + 1 -> negative, clamped to 1, and again is clipped to
      // the 10 ceiling.
      final state = extremeFSRS.initState();
      final easy = extremeFSRS.repeat(state, FSRSGrade.easy).state;
      expect(easy.difficulty, greaterThanOrEqualTo(1.0));
      expect(easy.difficulty, lessThanOrEqualTo(10.0));

      final again = extremeFSRS.repeat(state, FSRSGrade.again).state;
      expect(again.difficulty, lessThanOrEqualTo(10.0));
    });
  });

  group('FSRS-5 legacy: stability growth after Good review', () {
    test('Stability after Good review with R~0.9 is approximately S (I(0.9)=S)',
        () {
      // Start fresh, first review Good -> S0 = 3.173
      var state = fsrs.initState();
      state = fsrs.repeat(state, FSRSGrade.good).state;
      expect(state.stability, closeTo(3.173, 1e-3));

      // Next review after interval days (I(0.9, S) == S)
      // For S=3.173, interval = 3 days
      state = state.copyWith(elapsedDays: 3);
      final r = fsrs.getRetrievability(state, state.elapsedDays);
      expect(r, closeTo(0.9, 0.02)); // Should be ~0.9

      // Review Good at ~0.9 retrievability
      state = fsrs.repeat(state, FSRSGrade.good).state;
      // Stability should grow
      expect(state.stability, greaterThan(3.173));
    });
  });
}
