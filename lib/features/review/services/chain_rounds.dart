import '../../../shared/models/review_session.dart';
import './adaptive_memory_service.dart';

/// Single definition of chain-round assignment, shared by the schedule
/// builder, the adaptive gap model, and the repository.
///
/// Rule: explicit rounds stand; round-less rows (older sync payloads)
/// continue the chain after the highest explicit round, oldest first - so an
/// old debt keeps a stable link instead of drifting with list position.
/// [orderedSessions] must be oldest-first; the returned list aligns 1:1.
List<int> assignChainRounds(List<ReviewSession> orderedSessions) {
  var autoRound = 0;
  for (final session in orderedSessions) {
    final explicit = session.reviewRound ?? 0;
    if (explicit > autoRound) autoRound = explicit;
  }
  final rounds = <int>[];
  for (final session in orderedSessions) {
    rounds.add(session.reviewRound ?? ++autoRound);
  }
  return rounds;
}

/// Boundary validation for values entering the chain from sync, import, or
/// editors. Out-of-range quality used to be silently coerced to "normal";
/// rejecting it surfaces corrupt payloads instead of hiding them.
///
/// The range runs 0..3 by ID (forgot/normal/easy/hard), not as a ladder -
/// [AdaptiveMemoryService.qualityHard] is 3 despite sitting *between* forgot
/// and normal on the FSRS grade axis.
bool isValidQuality(int? quality) =>
    quality == null ||
    (quality >= AdaptiveMemoryService.qualityForgot &&
        quality <= AdaptiveMemoryService.qualityHard);

/// Rounds are 1-based chain links; 0/negative can only come from corrupt
/// payloads (the schedule clamps them silently, which hides the corruption).
bool isValidReviewRound(int? round) => round == null || round >= 1;
