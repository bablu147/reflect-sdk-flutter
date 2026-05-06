/// Client-side event validation matching server-side limits.
/// Prevents wasting local queue space and network bytes on invalid events.
library;

/// Result of event validation.
class ValidationResult {
  final bool isValid;
  final String? error;
  final Map<String, dynamic>? cleanedProperties;

  const ValidationResult({required this.isValid, this.error, this.cleanedProperties});
}

/// Validates event names and properties before dispatch.
class EventValidator {
  EventValidator._();

  static const int maxEventNameLen = 64;
  static const int maxPropsCount = 25;
  static const int maxKeyLen = 40;
  static const int maxStringValueLen = 1024;

  static final RegExp _namePattern = RegExp(r'^[a-z][a-z0-9_-]*$');
  static final RegExp _internalNamePattern = RegExp(r'^_[a-z][a-z0-9_-]*$');

  /// Validate an event name and optional properties.
  /// Returns a [ValidationResult] with cleaned properties.
  static ValidationResult validate(String eventName, Map<String, dynamic>? properties) {
    // Name validation
    if (eventName.isEmpty || eventName.length > maxEventNameLen) {
      return ValidationResult(
        isValid: false,
        error: 'Event name must be 1-$maxEventNameLen chars, got ${eventName.length}',
      );
    }

    if (!_namePattern.hasMatch(eventName) && !_internalNamePattern.hasMatch(eventName)) {
      return ValidationResult(
        isValid: false,
        error: 'Event name "$eventName" does not match [a-z][a-z0-9_-]* (or _prefix for internal)',
      );
    }

    if (properties == null || properties.isEmpty) {
      return const ValidationResult(isValid: true);
    }

    // Property count
    if (properties.length > maxPropsCount) {
      return ValidationResult(
        isValid: false,
        error: 'Too many properties: ${properties.length} (max $maxPropsCount)',
      );
    }

    // Validate and normalise each property
    final cleaned = <String, dynamic>{};
    for (final entry in properties.entries) {
      final key = entry.key;
      if (key.length > maxKeyLen) {
        return ValidationResult(
          isValid: false,
          error: 'Property key "$key" exceeds $maxKeyLen chars',
        );
      }
      cleaned[key] = _normaliseValue(entry.value);
    }

    return ValidationResult(isValid: true, cleanedProperties: cleaned);
  }

  static dynamic _normaliseValue(dynamic value) {
    if (value == null) return null;
    if (value is bool || value is int) return value;
    if (value is double) {
      if (value.isNaN || value.isInfinite) return 0;
      return value;
    }
    if (value is String) {
      return value.length > maxStringValueLen ? value.substring(0, maxStringValueLen) : value;
    }
    if (value is DateTime) return value.toUtc().toIso8601String();
    if (value is Map) return value;
    if (value is List) return value;
    return value.toString();
  }
}
