/// Authenticated customer profile stored in `public.profiles`.
class UserProfile {
  const UserProfile({
    required this.id,
    this.email,
    this.fullName,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String? email;
  final String? fullName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: (json['id'] ?? '').toString(),
      email: json['email'] as String?,
      fullName: json['full_name'] as String?,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  String get displayName {
    final name = fullName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    final mail = email?.trim() ?? '';
    if (mail.contains('@')) return mail.split('@').first;
    return 'LUXE Member';
  }

  UserProfile copyWith({
    String? fullName,
    DateTime? updatedAt,
  }) {
    return UserProfile(
      id: id,
      email: email,
      fullName: fullName ?? this.fullName,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    return DateTime.tryParse(value.toString());
  }
}
