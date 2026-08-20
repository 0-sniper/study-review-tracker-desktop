/// Thrown for user-input problems (bad data, duplicate name, invalid time
/// range). The message is always safe to show directly in a dialog/snackbar.
class ValidationException implements Exception {
  final String message;
  const ValidationException(this.message);

  @override
  String toString() => message;
}

/// Thrown when a lower-level database operation fails for reasons the user
/// can't fix by correcting their input (disk full, file locked, etc).
///
/// Named RepositoryException (not DatabaseException) to avoid colliding with
/// sqflite's own `DatabaseException` class, which repositories catch and
/// translate into one of these two types.
class RepositoryException implements Exception {
  final String message;
  const RepositoryException(this.message);

  @override
  String toString() => message;
}
