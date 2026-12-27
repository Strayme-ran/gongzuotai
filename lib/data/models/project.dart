import 'dart:ui' show Color;

import '../../core/app_theme.dart';

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.colorValue,
    required this.sortOrder,
    required this.createdAt,
  });

  final int id;
  final String name;

  /// ARGB 颜色值，持久化在本地数据库。
  final int colorValue;
  final int sortOrder;
  final DateTime createdAt;

  Color get color => Color(colorValue);

  factory Project.fromMap(Map<String, Object?> map) {
    return Project(
      id: (map['id'] as num?)?.toInt() ?? 0,
      name: (map['name'] as String?) ?? '',
      colorValue: (map['color'] as num?)?.toInt() ?? AppColors.accentValue,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Map<String, Object?> toMap() {
    return {
      if (id > 0) 'id': id,
      'name': name,
      'color': colorValue,
      'sort_order': sortOrder,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  Project copyWith({int? id, String? name, int? colorValue, int? sortOrder}) {
    return Project(
      id: id ?? this.id,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt,
    );
  }
}
