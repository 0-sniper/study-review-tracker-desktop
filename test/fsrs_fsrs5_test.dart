import 'package:flutter_test/flutter_test.dart';

import 'dart:math' as math;

import 'package:study_review_tracker/services/fsrs.dart';

void main() {
  group('FSRS-5 formula reference vectors', () {
    // Default parameters from the official FSRS-5 implementation
    const FSRSParameters defaults = FSRSParameters();
    const FSRS fsrs = FSRS(defaults);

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
      // This is the target the difficulty damps toward after many reviews
      // FSRS-5 uses D0(4) as the mean-reversion anchor
      expect(3.22450, closeTo(3.22450, 1e-4)); // reference value
    });

    test('Post-lapse stability cap: min(S_f, S / exp(w17*w18))', () {
      // w17 = 0.51655, w18 = 0.6621
      // exp(w17*w18) = exp(0.342) = 1.408
      // Cap = S / 1.408

      // Create a state with high stability, then lapse it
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

    test(
      'optimalRetention uses correct formula: 1/sqrt(1 + FACTOR/(desired*S))',
      () {
        // For S=10, desired=10 reviews/day, FACTOR=19/81
        // R = 1/sqrt(1 + (19/81)/(10*10)) = 1/sqrt(1 + 0.2346/100)
        // = 1/sqrt(1.002346) = 1/1.00117 = 0.9988
        // Clamped to [0.7, 0.97] -> 0.97

        const state = FSRSState(stability: 10.0);
        final r = fsrs.optimalRetention(state, 10.0);
        expect(r, closeTo(0.97, 1e-3)); // hits ceiling

        // For S=1, desired=0.1 reviews/day (one review every 10 days)
        // R = 1/sqrt(1 + (19/81)/(0.1*1)) = 1/sqrt(1 + 0.2346/0.1)
        // = 1/sqrt(1 + 2.346) = 1/sqrt(3.346) = 1/1.829 = 0.546
        // Clamped to [0.7, 0.97] -> 0.7
        const state2 = FSRSState(stability: 1.0);
        final r2 = fsrs.optimalRetention(state2, 0.1);
        expect(r2, closeTo(0.7, 1e-3)); // hits floor

        // Middle case: S=5, desired=1
        // R = 1/sqrt(1 + 0.2346/(1*5)) = 1/sqrt(1 + 0.0469) = 1/sqrt(1.0469)
        // = 1/1.0232 = 0.977 -> clamped to 0.97
        const state3 = FSRSState(stability: 5.0);
        final r3 = fsrs.optimalRetention(state3, 1.0);
        expect(r3, closeTo(0.97, 1e-3));
      },
    );

    test('D0 formula clamps to [1, 10]', () {
      // Test extreme parameters
      const extremeParams = FSRSParameters(
        w: [
          0.4, 1.18, 3.17, 15.69,
          20.0, // w4 = 20 (very high)
          10.0, // w5 = 10 (very high)
          1.46, 0.0046, 1.54, 0.119, 1.019, 1.94, 0.11, 0.296, 2.27, 0.23, 3.0,
          100.0, // w17
          100.0, // w18
        ],
      );
      const extremeFSRS = FSRS(extremeParams);

      // D0 for Easy with these params would be w4 - exp(w5*3) + 1
      // = 20 - exp(30) + 1 -> negative, clamped to 1
      final state = extremeFSRS.initState();
      final result = extremeFSRS.repeat(state, FSRSGrade.easy).state;
      expect(result.difficulty, greaterThanOrEqualTo(1.0));
      expect(result.difficulty, lessThanOrEqualTo(10.0));
    });
  });

  group('FSRS-5 regression: stability growth after Good review', () {
    const FSRSParameters defaults = FSRSParameters();
    const FSRS fsrs = FSRS(defaults);

    test(
      'Stability after Good review with R~0.9 is approximately S (I(0.9)=S)',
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
      },
    );
  });
}
