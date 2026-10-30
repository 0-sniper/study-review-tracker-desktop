import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/services/fsrs.dart';

// Expected values derived from the FSRS reference (awesome-fsrs wiki,
// "The Algorithm"): R(t,S) = (1 + FACTOR*t/S)^DECAY with FACTOR = 19/81 and
// DECAY = -0.5; S0(G) = w[G-1]; D0(G) = w4 - e^(w5*(G-1)) + 1 clamped to
// [1, 10]; long-term recall S'r = S*(e^w8*(11-D)*S^-w9*(e^(w10*(1-R))-1)*... + 1);
// lapse S'f = min(w11*D^-w12*((S+1)^w13-1)*e^(w14*(1-R)), S/e^(w17*w18));
// short-term (same day) S' = S*e^(w17*(G-3+w18)); difficulty
// D' = D + -w6*(G-3)*(10-D)/9 damped toward D0(4): D'' = w7*D0(4) + (1-w7)*D';
// I(r,S) = S/FACTOR*(r^(1/DECAY)-1) so I(0.9, S) == S. Defaults are the
// 19-parameter FSRS-5 list.
void main() {
  const fsrs = FSRS();

  group('FSRS defaults', () {
    test('has 19 parameters matching the published FSRS-5 list', () {
      expect(fsrs.parameters.w.length, 19);
      expect(fsrs.parameters.w[0], 0.40255);
      expect(fsrs.parameters.w[4], 7.1949);
      expect(fsrs.parameters.w[11], 1.9395);
      expect(fsrs.parameters.w[18], 0.6621);
    });
  });

  group('forgetting curve', () {
    test('retrievability is 1.0 at elapsed 0', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.getRetrievability(state, 0), 1.0);
    });

    test('retrievability is 0.9 after one stability period', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.getRetrievability(state, 10), closeTo(0.9, 1e-9));
    });

    test('zero stability means fully forgotten', () {
      const state = FSRSState(stability: 0, difficulty: 0);
      expect(fsrs.getRetrievability(state, 5), 0.0);
    });
  });

  group('interval from retention', () {
    test('interval at 0.9 retention equals stability', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.getInterval(state), 10);
    });

    test('interval at 0.8 retention stretches to 24 days', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.getInterval(state, targetRetention: 0.8), 24);
    });

    test('zero stability falls back to a 1-day interval', () {
      const state = FSRSState(stability: 0, difficulty: 0);
      expect(fsrs.getInterval(state), 1);
    });
  });

  group('new-card init', () {
    test('again seeds w0 with D0(1)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.again);
      expect(info.state.stability, 0.40255);
      expect(info.state.difficulty, closeTo(7.1949, 1e-4));
      expect(info.state.reps, 1);
      expect(info.state.lapses, 1);
    });

    test('hard seeds w1 with D0(2)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.hard);
      expect(info.state.stability, 1.18385);
      expect(info.state.difficulty, closeTo(6.48831, 1e-4));
      expect(info.state.lapses, 0);
    });

    test('good seeds w2 with D0(3)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.good);
      expect(info.state.stability, 3.173);
      expect(info.state.difficulty, closeTo(5.28243, 1e-4));
      expect(info.state.lapses, 0);
    });

    test('easy seeds w3 with D0(4)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.easy);
      expect(info.state.stability, 15.69105);
      expect(info.state.difficulty, closeTo(3.22450, 1e-4));
      expect(info.state.lapses, 0);
    });

    test('records the passed review time, not the wall clock', () {
      final now = DateTime(2026, 10, 1, 9);
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.good, now: now);
      expect(info.state.lastReview, now);
    });
  });

  group('review stage', () {
    // S=10, elapsed=128 -> R ~= 0.4998.
    const mature = FSRSState(
      stability: 10,
      difficulty: 7,
      elapsedDays: 128,
      scheduledDays: 10,
      reps: 5,
      lapses: 0,
    );

    test('lapse collapses stability toward ~5.04 and raises difficulty', () {
      final info = fsrs.repeat(mature, FSRSGrade.again);
      expect(info.state.stability, closeTo(5.04, 0.05));
      expect(info.state.difficulty, closeTo(7.9521, 0.02));
      expect(info.state.lapses, 1);
      expect(info.state.reps, 6);
    });

    test('good recall grows stability toward ~104.8', () {
      final info = fsrs.repeat(mature, FSRSGrade.good);
      expect(info.state.stability, closeTo(104.8, 0.5));
      expect(info.state.difficulty, closeTo(6.9826, 0.01));
      expect(info.state.reps, 6);
    });

    test('same-day good review uses the short-term curve (~7.04)', () {
      const sameDay = FSRSState(
        stability: 5,
        difficulty: 6,
        elapsedDays: 0,
        scheduledDays: 1,
        reps: 3,
      );
      final info = fsrs.repeat(sameDay, FSRSGrade.good);
      expect(info.state.stability, closeTo(7.04, 0.02));
    });

    test('same-day hard review uses the short-term curve (~4.20)', () {
      const sameDay = FSRSState(
        stability: 5,
        difficulty: 6,
        elapsedDays: 0,
        scheduledDays: 1,
        reps: 3,
      );
      final info = fsrs.repeat(sameDay, FSRSGrade.hard);
      expect(info.state.stability, closeTo(4.20, 0.02));
    });
  });

  group('fromQuality', () {
    test('maps known ratings and leaves unknown ratings unrated', () {
      expect(FSRSGrade.fromQuality(0), FSRSGrade.again);
      expect(FSRSGrade.fromQuality(1), FSRSGrade.good);
      expect(FSRSGrade.fromQuality(2), FSRSGrade.easy);
      expect(FSRSGrade.fromQuality(3), FSRSGrade.hard);
      expect(FSRSGrade.fromQuality(null), isNull);
      expect(FSRSGrade.fromQuality(99), isNull);
    });
  });

  group('optimalRetention', () {
    test('zero workload demand saturates at the ceiling', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.optimalRetention(state, 0), closeTo(0.97, 1e-9));
    });
  });
}
