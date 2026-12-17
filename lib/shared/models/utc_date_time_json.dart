/// JSON converters that normalize instant timestamps to UTC (`Z` suffix)
/// on both serialization and deserialization.
DateTime? nullableUtcDateTimeFromJson(String? raw) =>
    raw == null ? null : DateTime.parse(raw).toUtc();

String? nullableUtcDateTimeToJson(DateTime? value) =>
    value?.toUtc().toIso8601String();
