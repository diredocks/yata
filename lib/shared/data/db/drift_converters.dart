import 'dart:convert';

import 'package:drift/drift.dart';

/// Stores instant timestamps as UTC ISO-8601 strings with full sub-second precision.
class UtcDateTimeConverter extends TypeConverter<DateTime, String> {
  const UtcDateTimeConverter();

  @override
  DateTime fromSql(String fromDb) => DateTime.parse(fromDb).toUtc();

  @override
  String toSql(DateTime value) => value.toUtc().toIso8601String();
}

/// Stores local calendar dates without forcing UTC conversion.
class LocalDateTimeConverter extends TypeConverter<DateTime, String> {
  const LocalDateTimeConverter();

  @override
  DateTime fromSql(String fromDb) => DateTime.parse(fromDb);

  @override
  String toSql(DateTime value) => value.toIso8601String();
}

/// Stores arbitrary JSON object payloads (e.g. custom recurrence rules).
class JsonMapConverter extends TypeConverter<Map<String, dynamic>, String> {
  const JsonMapConverter();

  @override
  Map<String, dynamic> fromSql(String fromDb) {
    final decoded = jsonDecode(fromDb);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw FormatException('Expected a JSON object payload.', fromDb);
  }

  @override
  String toSql(Map<String, dynamic> value) => jsonEncode(value);
}

/// Stores sets of strings as JSON arrays (empty string for empty sets).
class StringSetConverter extends TypeConverter<Set<String>, String> {
  const StringSetConverter();

  @override
  Set<String> fromSql(String fromDb) {
    if (fromDb.isEmpty) return const <String>{};
    final decoded = jsonDecode(fromDb);
    if (decoded is! List) {
      throw FormatException('Expected a JSON array payload.', fromDb);
    }
    return {for (final item in decoded) item as String};
  }

  @override
  String toSql(Set<String> value) =>
      value.isEmpty ? '' : jsonEncode(value.toList(growable: false));
}
