import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/shared/models/review_session.dart';
import 'package:study_review_tracker/features/review/services/chain_rounds.dart';

/// The single round-assignment rule every chain path shares: explicit rounds
/// stand, round-less rows continue after the highest explicit round.
void main() {
  ReviewSession session({int? reviewRound}) => ReviewSession(
        sessionId: 1,
        lessonId: 1,
        startTime: '2026-08-01T10:00:00.000Z',
        endTime: '2026-08-01T10:10:00.000Z',
        durationSeconds: 600,
        countsAsReview: true,
        reviewRound: reviewRound,
        createdAt: '2026-08-01T10:10:00.000Z',
      );

  group('assignChainRounds', () {
    test('keeps explicit rounds untouched', () {
      final rounds = assignChainRounds([
        session(reviewRound: 1),
        session(reviewRound: 2),
        session(reviewRound: 5),
      ]);

      expect(rounds, [1, 2, 5]);
    });

    test('continues round-less rows after the highest explicit round', () {
      final rounds = assignChainRounds([
        session(),
        session(reviewRound: 3),
        session(),
      ]);

      expect(rounds, [4, 3, 5]);
    });

    test('numbers a fully round-less history from 1', () {
      final rounds = assignChainRounds([session(), session(), session()]);

      expect(rounds, [1, 2, 3]);
    });

    test('is empty for an empty history', () {
      expect(assignChainRounds([]), isEmpty);
    });
  });

  group('boundary validation', () {
    test('accepts 0..3 and null quality only', () {
      expect(isValidQuality(null), isTrue);
      expect(isValidQuality(0), isTrue);
      expect(isValidQuality(1), isTrue);
      expect(isValidQuality(2), isTrue);
      // 3 is "hard" - an ID on the list, not a rung above easy.
      expect(isValidQuality(3), isTrue);
      expect(isValidQuality(-1), isFalse);
      expect(isValidQuality(4), isFalse);
    });

    test('accepts 1-based rounds and null only', () {
      expect(isValidReviewRound(null), isTrue);
      expect(isValidReviewRound(1), isTrue);
      expect(isValidReviewRound(7), isTrue);
      expect(isValidReviewRound(0), isFalse);
      expect(isValidReviewRound(-2), isFalse);
    });
  });
}
