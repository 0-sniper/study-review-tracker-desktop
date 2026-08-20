/// A subject or topic the student reviews repeatedly.
class Lesson {
  final int? lessonId;
  final String name;
  final String? category;
  final String? description;
  final String createdAt; // ISO-8601
  final bool isArchived;

  const Lesson({
    this.lessonId,
    required this.name,
    this.category,
    this.description,
    required this.createdAt,
    this.isArchived = false,
  });

  factory Lesson.fromMap(Map<String, Object?> map) {
    return Lesson(
      lessonId: map['lesson_id'] as int?,
      name: map['name'] as String,
      category: map['category'] as String?,
      description: map['description'] as String?,
      createdAt: map['created_at'] as String,
      isArchived: (map['is_archived'] as int? ?? 0) != 0,
    );
  }

  Map<String, Object?> toInsertMap() {
    return {
      'name': name,
      'category': category,
      'description': description,
      'created_at': createdAt,
      'is_archived': isArchived ? 1 : 0,
    };
  }
}
