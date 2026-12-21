import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/services/fsrs.dart';

// Expected values derived from the FSRS-6 reference (awesome-fsrs wiki,
// "The Algorithm", and the ts-fsrs model page):
//   R(t,S) = (1 + factor*t/S)^(-w20), factor = 0.9^(-1/w20) - 1,
//   so R(S,S) == 0.9 for every decay;
//   S0(G) = w[G-1]; D0(G) = w4 - e^(w5*(G-1)) + 1 clamped to [1, 10];
//   long-term recall S'r = S*(e^w8*(11-D)*S^-w9*(e^(w10*(1-R))-1)*hard*easy+1);
//   lapse S'f = min(w11*D^-w12*((S+1)^w13-1)*e^(w14*(1-R)), S/e^(w17*w18));
//   same-day S' = S*e^(w17*(G-3+w18))*S^(-w19);
//   difficulty D' = D + -w6*(G-3)*(10-D)/9 damped toward D0(4);
//   I(r,S) = S/factor*(r^(-1/w20)-1), so I(0.9, S) == S.
// The numbers below were computed from that published default list, not from
// this port's own code.
void main() {
  const fsrs = FSRS();

  FSRSParameters withDecay(double decay) {
    final w = List<double>.from(const FSRSParameters().w);
    w[20] = decay;
    return FSRSParameters(w: w);
  }

  group('FSRS-6 defaults', () {
    test('has 21 parameters matching the published FSRS-6 list', () {
      expect(fsrs.parameters.w.length, 21);
      expect(fsrs.parameters.w[0], 0.212);
      expect(fsrs.parameters.w[4], 6.4133);
      expect(fsrs.parameters.w[11], 1.4835);
      expect(fsrs.parameters.w[19], 0.0658);
      expect(fsrs.parameters.w[20], 0.1542);
    });

    test('fromList accepts 21 values and refuses the old 19', () {
      expect(
        FSRSParameters.fromList(List<double>.filled(21, 0.1)).w,
        hasLength(21),
      );
      expect(
        () => FSRSParameters.fromList(List<double>.filled(19, 0.1)),
        throwsArgumentError,
      );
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

    test('the 0.9 anchor holds for a fitted decay too', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      final steep = FSRS(withDecay(0.3));
      expect(steep.getRetrievability(state, 10), closeTo(0.9, 1e-9));
      expect(
        steep.getRetrievability(state, 20),
        lessThan(fsrs.getRetrievability(state, 20)),
      );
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

    test('interval at 0.8 retention stretches to 33 days', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(fsrs.getInterval(state, targetRetention: 0.8), 33);
    });

    test('zero stability falls back to a 1-day interval', () {
      const state = FSRSState(stability: 0, difficulty: 0);
      expect(fsrs.getInterval(state), 1);
    });
  });

  group('new-card init', () {
    test('again seeds w0 with D0(1)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.again);
      expect(info.state.stability, 0.212);
      expect(info.state.difficulty, closeTo(6.4133, 1e-4));
      expect(info.state.reps, 1);
      expect(info.state.lapses, 1);
    });

    test('hard seeds w1 with D0(2)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.hard);
      expect(info.state.stability, 1.2931);
      expect(info.state.difficulty, closeTo(5.1122, 1e-4));
      expect(info.state.lapses, 0);
    });

    test('good seeds w2 with D0(3)', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.good);
      expect(info.state.stability, 2.3065);
      expect(info.state.difficulty, closeTo(2.1181, 1e-4));
      expect(info.state.lapses, 0);
    });

    test('easy seeds w3 and clamps D0(4) at the difficulty floor', () {
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.easy);
      expect(info.state.stability, 8.2956);
      expect(info.state.difficulty, 1.0);
      expect(info.state.lapses, 0);
    });

    test('records the passed review time, not the wall clock', () {
      final now = DateTime(2026, 10, 1, 9);
      final info = fsrs.repeat(fsrs.initState(), FSRSGrade.good, now: now);
      expect(info.state.lastReview, now);
    });
  });

  group('review stage', () {
    // S=10, D=7, elapsed=128 -> R ~= 0.6691 under the FSRS-6 defaults.
    const mature = FSRSState(
      stability: 10,
      difficulty: 7,
      elapsedDays: 128,
      scheduledDays: 10,
      reps: 5,
      lapses: 0,
    );

    test('the mature lesson is at 0.669 retrievability', () {
      expect(fsrs.getRetrievability(mature, 128), closeTo(0.6691, 1e-3));
    });

    test('lapse collapses stability toward ~2.00 and raises difficulty', () {
      final info = fsrs.repeat(mature, FSRSGrade.again);
      expect(info.state.stability, closeTo(1.9952, 0.01));
      expect(info.state.difficulty, closeTo(9.004, 0.02));
      expect(info.state.lapses, 1);
      expect(info.state.reps, 6);
    });

    test('good recall grows stability toward ~63.4', () {
      final info = fsrs.repeat(mature, FSRSGrade.good);
      expect(info.state.stability, closeTo(63.416, 0.05));
      expect(info.state.difficulty, closeTo(6.9882, 1e-3));
      expect(info.state.reps, 6);
    });

    test('same-day good review uses the short-term curve (~4.73)', () {
      const sameDay = FSRSState(
        stability: 5,
        difficulty: 6,
        elapsedDays: 0,
        scheduledDays: 1,
        reps: 3,
      );
      final info = fsrs.repeat(sameDay, FSRSGrade.good);
      expect(info.state.stability, closeTo(4.7257, 0.01));
    });

    test('same-day hard review shrinks stability (~2.75)', () {
      const sameDay = FSRSState(
        stability: 5,
        difficulty: 6,
        elapsedDays: 0,
        scheduledDays: 1,
        reps: 3,
      );
      final info = fsrs.repeat(sameDay, FSRSGrade.hard);
      expect(info.state.stability, closeTo(2.7470, 0.01));
    });
  });

  group('FSRS-5 compatibility', () {
    // The backtest scores both engines on one history, so the legacy model has
    // to be exactly the model this app ran before the port.
    final legacy = FSRS(FSRSParameters.legacyFsrs5());

    test('w19 = 0 and w20 = 0.5 reproduce the 19/81 curve', () {
      const state = FSRSState(stability: 10, difficulty: 7);
      expect(legacy.parameters.w, hasLength(21));
      expect(legacy.parameters.w[19], 0);
      expect(legacy.parameters.w[20], 0.5);
      expect(legacy.getRetrievability(state, 10), closeTo(0.9, 1e-9));
      expect(legacy.getRetrievability(state, 128), closeTo(0.4998, 1e-3));
      expect(legacy.getInterval(state, targetRetention: 0.8), 24);
    });

    test('the same-day step collapses to the FSRS-5 formula', () {
      const sameDay = FSRSState(
        stability: 5,
        difficulty: 6,
        elapsedDays: 0,
        scheduledDays: 1,
        reps: 3,
      );
      final info = legacy.repeat(sameDay, FSRSGrade.good);
      expect(info.state.stability, closeTo(7.04, 0.02));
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
