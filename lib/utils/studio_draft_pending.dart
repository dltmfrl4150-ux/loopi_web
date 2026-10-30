import '../models/routine_models.dart';

/// Holds an in-progress Studio draft across auth upgrades.
///
/// Survives AuthGate remounts when an anonymous/local guest becomes a full
/// account (UID change). Consumed once by [LinkStudioScreen] on init.
class StudioDraftPending {
  StudioDraftPending._();

  static SavedRoutine? _draft;

  static bool get hasDraft => _draft != null;

  static void capture(SavedRoutine draft) {
    _draft = draft;
  }

  /// Returns and clears the pending draft, if any.
  static SavedRoutine? take() {
    final draft = _draft;
    _draft = null;
    return draft;
  }

  static void clear() {
    _draft = null;
  }
}
