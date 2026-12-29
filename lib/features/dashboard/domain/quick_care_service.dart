import 'home_models.dart';
import 'recommendation_models.dart';

/// Builds and executes reviewable Quick Care plans by reusing existing feature
/// engines (`HOM-04`, `HOM-05`).
///
/// Quick Care must never implement its own scanner or cleanup engine; it
/// delegates scanning, deduplication, and execution to existing services.
abstract interface class QuickCareService {
  /// Builds a reviewable [QuickCarePlan] from currently active
  /// [recommendations].
  Future<QuickCarePlan> buildPlan(List<RecommendationItem> recommendations);

  /// Rebuilds [plan] after the user toggles step selection, keeping the
  /// underlying [SmartCleanupPlan] deduplicated and accurate.
  QuickCarePlan toggleStep(
    QuickCarePlan plan, {
    required String stepId,
    required bool isSelected,
  });

  /// Executes the approved cleanup steps in [plan] after explicit confirmation.
  ///
  /// Throws [ArgumentError] if [userApproved] is `false`.
  Future<QuickCareExecutionResult> executePlan(
    QuickCarePlan plan, {
    required bool userApproved,
  });
}
