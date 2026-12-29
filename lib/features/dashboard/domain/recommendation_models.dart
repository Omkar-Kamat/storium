/// Feature area contributing a recommendation to the Attention Feed.
enum RecommendationSource {
  /// Safe junk and cache cleanup.
  cleanup('cleanup'),

  /// Exact duplicates and similar photos.
  duplicates('duplicates'),

  /// Unsorted files in the Downloads inbox.
  downloads('downloads'),

  /// Pending system, app, or toolchain updates and restart notices.
  updates('updates'),

  /// Local developer projects (unused build files, unpushed work, stale repos).
  projects('projects');

  const RecommendationSource(this.storageKey);

  /// Stable string identifier stored in the local database.
  final String storageKey;
}

/// How urgently a recommendation needs the user's attention.
enum RecommendationUrgency {
  /// Routine suggestion with no time pressure.
  low(1),

  /// Helpful suggestion worth reviewing soon.
  medium(2),

  /// High-impact suggestion (large reclaimable space or stale clutter).
  high(3),

  /// Time-sensitive or security-related suggestion.
  critical(4);

  const RecommendationUrgency(this.weight);

  /// Numeric weight used during ranking (higher means more urgent).
  final int weight;
}

/// Confidence level of a recommendation based on verification strength.
enum RecommendationConfidence {
  /// Heuristic suggestion requiring manual user judgement (e.g. old/large files).
  low(1, 'Needs review'),

  /// Reliable pattern or inbox match (e.g. Downloads triage, perceptual match).
  medium(2, 'Likely helpful'),

  /// Strong verification (e.g. exact duplicate or multi-factor Best Copy).
  high(3, 'High confidence'),

  /// Deterministically verified safe or native package state.
  verified(4, 'Verified');

  const RecommendationConfidence(this.weight, this.label);

  /// Numeric weight used during ranking (higher means higher confidence).
  final int weight;

  /// Plain-language confidence badge shown in the Attention Feed.
  final String label;
}

/// Lifecycle state of a recommendation in the Attention Feed.
enum RecommendationStatus {
  /// Visible in the Attention Feed.
  active('active'),

  /// Hidden until a chosen future timestamp.
  snoozed('snoozed'),

  /// Hidden permanently unless something material changes.
  ignored('ignored'),

  /// User chose to review/act on this recommendation.
  reviewed('completed');

  const RecommendationStatus(this.storageKey);

  /// Stable string value stored in `recommendations.status`.
  final String storageKey;

  /// Parses a persisted status string, defaulting to [active].
  static RecommendationStatus fromStorageKey(String value) {
    for (final status in values) {
      if (status.storageKey == value) {
        return status;
      }
    }
    return RecommendationStatus.active;
  }
}

/// User decision for a recommendation in the Attention Feed.
enum RecommendationDecision {
  /// Open the target screen or workflow to review and act on it.
  review,

  /// Hide the recommendation until a chosen future time.
  remindLater,

  /// Hide the recommendation unless something material changes.
  ignore,
}

/// Navigation or workflow target that a recommendation leads to.
class RecommendationAction {
  /// Creates a [RecommendationAction].
  const RecommendationAction({
    required this.id,
    required this.label,
    required this.destination,
    this.targetPath,
    this.parameters = const <String, String>{},
  });

  /// Stable action identifier (e.g., `'open_cleanup'`, `'open_updates'`).
  final String id;

  /// Plain-language button label (e.g., `'Review'`, `'Clean'`, `'Update'`).
  final String label;

  /// Logical destination key (e.g., `'storage'`, `'organise'`, `'maintain'`).
  final String destination;

  /// Optional path or sub-target for the destination.
  final String? targetPath;

  /// Optional key-value parameters describing sub-tabs or filters.
  final Map<String, String> parameters;
}

/// Raw recommendation contributed by a [RecommendationProvider].
class RecommendationCandidate {
  /// Creates a [RecommendationCandidate].
  const RecommendationCandidate({
    required this.key,
    required this.source,
    required this.title,
    required this.explanation,
    required this.urgency,
    required this.action,
    this.confidence = RecommendationConfidence.medium,
    this.sizeBytes = 0,
    this.itemCount = 0,
    this.targetPath,
    this.coveredPaths = const <String>[],
    this.reasons = const <String>[],
    bool? isReclaimableSavings,
    String? materialSignature,
  })  : _isReclaimableSavings = isReclaimableSavings, // ignore: prefer_initializing_formals
        _materialSignature = materialSignature; // ignore: prefer_initializing_formals

  /// Stable unique key identifying this recommendation across refreshes.
  final String key;

  /// Feature area that produced this candidate.
  final RecommendationSource source;

  /// Concise, plain-language title shown to the user.
  final String title;

  /// Plain-language explanation of what this is and what reviewing it will do.
  final String explanation;

  /// Estimated affected or reclaimable bytes (`0` when not size-based).
  final int sizeBytes;

  /// Number of affected items (e.g., pending updates, files, or projects).
  final int itemCount;

  /// Urgency level assigned by the provider.
  final RecommendationUrgency urgency;

  /// Confidence level assigned by the provider.
  final RecommendationConfidence confidence;

  /// Action that reviewing this recommendation leads to.
  final RecommendationAction action;

  /// Optional filesystem path associated with this recommendation.
  final String? targetPath;

  /// Specific filesystem paths covered by this suggestion, used to deduplicate
  /// overlapping savings across providers (`HOM-05`).
  final List<String> coveredPaths;

  /// Short plain-language reasons explaining why this item is surfaced (`HOM-03`).
  final List<String> reasons;

  final bool? _isReclaimableSavings;

  /// Whether [sizeBytes] represents reclaimable disk space (false for update
  /// download sizes, which do not free space).
  bool get isReclaimableSavings =>
      _isReclaimableSavings ?? source != RecommendationSource.updates;

  final String? _materialSignature;

  /// Deterministic signature of the material state of this recommendation.
  ///
  /// When a recommendation is ignored, it stays hidden until this signature
  /// changes (for example: more bytes accumulate, new updates appear, or
  /// urgency escalates).
  String get materialSignature =>
      _materialSignature ??
      '${source.storageKey}:$sizeBytes:$itemCount:${urgency.name}:${targetPath ?? ''}';
}

/// A ranked, lifecycle-aware recommendation surfaced by the Attention Feed.
class RecommendationItem {
  /// Creates a [RecommendationItem].
  const RecommendationItem({
    required this.candidate,
    required this.score,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.id,
    this.snoozedUntil,
  });

  /// Persisted database ID, if stored.
  final int? id;

  /// Underlying recommendation candidate details.
  final RecommendationCandidate candidate;

  /// Deterministic ranking score combining benefit and urgency.
  final double score;

  /// Current lifecycle status.
  final RecommendationStatus status;

  /// UTC timestamp when the snooze expires, if [status] is [RecommendationStatus.snoozed].
  final DateTime? snoozedUntil;

  /// UTC timestamp when this recommendation was first recorded.
  final DateTime createdAt;

  /// UTC timestamp when this recommendation was last updated.
  final DateTime updatedAt;

  /// Convenience getter for [RecommendationCandidate.key].
  String get key => candidate.key;

  /// Convenience getter for [RecommendationCandidate.source].
  RecommendationSource get source => candidate.source;

  /// Convenience getter for [RecommendationCandidate.title].
  String get title => candidate.title;

  /// Convenience getter for [RecommendationCandidate.explanation].
  String get explanation => candidate.explanation;

  /// Convenience getter for [RecommendationCandidate.sizeBytes].
  int get sizeBytes => candidate.sizeBytes;

  /// Convenience getter for [RecommendationCandidate.itemCount].
  int get itemCount => candidate.itemCount;

  /// Convenience getter for [RecommendationCandidate.urgency].
  RecommendationUrgency get urgency => candidate.urgency;

  /// Convenience getter for [RecommendationCandidate.confidence].
  RecommendationConfidence get confidence => candidate.confidence;

  /// Convenience getter for [RecommendationCandidate.reasons].
  List<String> get reasons => candidate.reasons;

  /// Convenience getter for [RecommendationCandidate.coveredPaths].
  List<String> get coveredPaths => candidate.coveredPaths;

  /// Convenience getter for [RecommendationCandidate.isReclaimableSavings].
  bool get isReclaimableSavings => candidate.isReclaimableSavings;

  /// Convenience getter for [RecommendationCandidate.action].
  RecommendationAction get action => candidate.action;

  /// Returns a copy with the given fields updated.
  RecommendationItem copyWith({
    int? id,
    RecommendationCandidate? candidate,
    double? score,
    RecommendationStatus? status,
    DateTime? snoozedUntil,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return RecommendationItem(
      id: id ?? this.id,
      candidate: candidate ?? this.candidate,
      score: score ?? this.score,
      status: status ?? this.status,
      snoozedUntil: snoozedUntil ?? this.snoozedUntil,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Outcome of applying a [RecommendationDecision].
class RecommendationDecisionResult {
  /// Creates a [RecommendationDecisionResult].
  const RecommendationDecisionResult({
    required this.key,
    required this.decision,
    required this.appliedAt,
    this.action,
    this.snoozedUntil,
  });

  /// Key of the recommendation that was acted upon.
  final String key;

  /// Decision chosen by the user.
  final RecommendationDecision decision;

  /// UTC timestamp when the decision was recorded.
  final DateTime appliedAt;

  /// Action to navigate to when [decision] is [RecommendationDecision.review].
  final RecommendationAction? action;

  /// Snooze expiration timestamp when [decision] is [RecommendationDecision.remindLater].
  final DateTime? snoozedUntil;
}
