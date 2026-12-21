/// Immutable record in the `rules` table for sorting/cleanup automation.
class RuleEntry {
  /// Creates a [RuleEntry].
  const RuleEntry({
    required this.name,
    required this.ruleType,
    required this.pattern,
    required this.action,
    required this.createdAt,
    required this.updatedAt,
    this.id,
    this.destination,
    this.isEnabled = true,
    this.priority = 0,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Human-readable rule name.
  final String name;

  /// Rule matcher type (for example `extension`, `folder`, `age`, or `size`).
  final String ruleType;

  /// Match pattern or threshold expression.
  final String pattern;

  /// Action to take when matched (for example `move`, `stage`, or `ignore`).
  final String action;

  /// Optional target folder or category when [action] moves or tags files.
  final String? destination;

  /// Whether this rule is active.
  final bool isEnabled;

  /// Evaluation order (lower values run first).
  final int priority;

  /// UTC timestamp when the rule was created.
  final DateTime createdAt;

  /// UTC timestamp when the rule was last modified.
  final DateTime updatedAt;

  /// Returns a copy of this entry with the given fields replaced.
  RuleEntry copyWith({
    int? id,
    String? name,
    String? ruleType,
    String? pattern,
    String? action,
    String? destination,
    bool? isEnabled,
    int? priority,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return RuleEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      ruleType: ruleType ?? this.ruleType,
      pattern: pattern ?? this.pattern,
      action: action ?? this.action,
      destination: destination ?? this.destination,
      isEnabled: isEnabled ?? this.isEnabled,
      priority: priority ?? this.priority,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
