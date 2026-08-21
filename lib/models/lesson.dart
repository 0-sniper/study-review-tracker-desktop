/// A subject or topic the student reviews repeatedly.
class Lesson {
  final int? lessonId;
  final String? syncId;
  final String name;
  final String? category;
  final String? description;
  final String createdAt;
  final String? updatedAt;
  final String? deletedAt;
  final bool isArchived;

  const Lesson({
    this.lessonId,
    this.syncId,
    required this.name,
    this.category,
    this.description,
    required this.createdAt,
    this.updatedAt,
    this.deletedAt,
    this.isArchived = false,
  });

  factory Lesson.fromMap(Map<String, Object?> map) {
    return Lesson(
      lessonId: map['lesson_id'] as int?,
      syncId: map['sync_id'] as String?,
      name: map['name'] as String,
      category: map['category'] as String?,
      description: map['description'] as String?,
      createdAt: map['created_at'] as String,
      updatedAt: map['updated_at'] as String?,
      deletedAt: map['deleted_at'] as String?,
      isArchived: (map['is_archived'] as int? ?? 0) != 0,
    );
  }

  Map<String, Object?> toInsertMap() {
    return {
      'sync_id': syncId,
      'name': name,
      'category': category,
      'description': description,
      'created_at': createdAt,
      'updated_at': updatedAt ?? createdAt,
      'deleted_at': deletedAt,
      'is_archived': isArchived ? 1 : 0,
    };
  }
}
