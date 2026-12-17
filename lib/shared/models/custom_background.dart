import 'package:freezed_annotation/freezed_annotation.dart';

part 'custom_background.freezed.dart';

/// Persisted metadata for a user-imported custom background image.
@freezed
abstract class CustomBackground with _$CustomBackground {
  const CustomBackground._();

  const factory CustomBackground({
    required String id,
    required String filePath,
  }) = _CustomBackground;

  Map<String, dynamic> toJson() => {'id': id, 'filePath': filePath};

  static CustomBackground? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final filePath = raw['filePath'];
    if (id is! String || id.isEmpty) return null;
    if (filePath is! String || filePath.isEmpty) return null;
    return CustomBackground(id: id, filePath: filePath);
  }
}
