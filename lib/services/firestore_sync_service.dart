import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../config/sync_config.dart';
import 'import_service.dart';

/// Pulls lessons and reviews from the Firestore project shared with the
/// "Study OS" recorder (Rec.html) into local SQLite, via the same
/// merge-by-name / dedupe-by-start-time rules as CSV import.
///
/// One direction only: recorder → this app. Lessons/reviews created here
/// on the phone are NOT pushed back to Firestore - that matches what's
/// actually been asked for (the recorder is where studying gets logged;
/// this app is where it gets reviewed). Pushing the other direction too is
/// a reasonable follow-up if it's ever wanted, using the same batched-write
/// pattern already in Rec.html.
///
/// Runs alongside the existing folder-based AutoImportService rather than
/// replacing it - both funnel through the same dedupe-safe ImportService,
/// so having both active is harmless, and Syncthing keeps working as a
/// fallback if Firebase is ever unreachable.
class FirestoreSyncService {
  FirestoreSyncService({required this.importService, required this.onSynced});

  final ImportService importService;

  /// Called after every successful sync pass, including ones that found
  /// nothing new - the caller decides what to do with an empty result.
  final void Function(ImportResult result) onSynced;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _lessonsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _reviewsSub;
  bool _syncing = false;
  bool _resyncQueued = false;

  Future<void> start() async {
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: SyncConfig.email,
        password: SyncConfig.password,
      );
    } catch (e) {
      // No cloud sync this session (bad/placeholder credentials, offline,
      // auth not set up yet) - local data is unaffected either way.
      return;
    }

    final firestore = FirebaseFirestore.instance;
    _lessonsSub = firestore.collection('lessons').snapshots().listen(
      (_) => _requestResync(),
    );
    _reviewsSub = firestore.collectionGroup('reviews').snapshots().listen(
      (_) => _requestResync(),
    );

    await _resync();
  }

  void dispose() {
    _lessonsSub?.cancel();
    _reviewsSub?.cancel();
  }

  /// Coalesces bursts of snapshot events (e.g. a lesson plus several
  /// reviews all landing within the same second) into a single resync
  /// instead of one per document.
  void _requestResync() {
    if (_syncing) {
      _resyncQueued = true;
      return;
    }
    _resync();
  }

  Future<void> _resync() async {
    _syncing = true;
    try {
      final firestore = FirebaseFirestore.instance;
      final lessonDocs = await firestore.collection('lessons').get();

      final groups = <RemoteLessonGroup>[];
      for (final lessonDoc in lessonDocs.docs) {
        final lessonData = lessonDoc.data();
        final reviewDocs = await lessonDoc.reference
            .collection('reviews')
            .get();

        final sessions = <RemoteSession>[];
        for (final reviewDoc in reviewDocs.docs) {
          final data = reviewDoc.data();
          final startTime = DateTime.tryParse(
            data['startTime'] as String? ?? '',
          );
          final durationMinutes = (data['durationMinutes'] as num?)?.toInt();
          if (startTime == null ||
              durationMinutes == null ||
              durationMinutes <= 0) {
            continue; // malformed remote doc - skip rather than crash sync
          }
          sessions.add(
            RemoteSession(
              startTime: startTime,
              durationMinutes: durationMinutes,
              sessionName: data['sessionName'] as String?,
            ),
          );
        }

        final rawName = (lessonData['name'] as String? ?? '').trim();
        groups.add(
          RemoteLessonGroup(
            name: rawName.isEmpty ? 'Imported lesson' : rawName,
            notes: lessonData['notes'] as String?,
            sessions: sessions,
          ),
        );
      }

      final result = await importService.importRemoteLessons(groups);
      onSynced(result);
    } catch (e) {
      // Silent - a background sync failing shouldn't interrupt the user;
      // it'll retry on the next snapshot event or app resume.
    } finally {
      _syncing = false;
      if (_resyncQueued) {
        _resyncQueued = false;
        unawaited(_resync());
      }
    }
  }
}
