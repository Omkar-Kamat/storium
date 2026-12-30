import 'package:storage_keeper/core/database/models/ignored_item_entry.dart';
import 'package:storage_keeper/core/database/models/recommendation_entry.dart';
import 'package:storage_keeper/core/database/repositories/ignored_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/recommendations_repository.dart';

import '../domain/attention_feed_engine.dart';
import '../domain/recommendation_models.dart';
import '../domain/recommendation_provider.dart';
import 'recommendation_deduplicator.dart';
import 'recommendation_ranker.dart';

/// Pure-Dart, offline implementation of [AttentionFeedEngine].
///
/// Aggregates candidates from [RecommendationProvider]s, ranks them using
/// [RecommendationRanker], and persists `Review`, `Remind me later`, and
/// `Ignore` decisions in [RecommendationsRepository] and
/// [IgnoredItemsRepository].
class DefaultAttentionFeedEngine implements AttentionFeedEngine {
  /// Creates a [DefaultAttentionFeedEngine].
  DefaultAttentionFeedEngine({
    required List<RecommendationProvider> providers,
    required RecommendationsRepository recommendationsRepository,
    required IgnoredItemsRepository ignoredItemsRepository,
    this.ranker = const RecommendationRanker(),
    RecommendationDeduplicator? deduplicator,
    DateTime Function()? clock,
    this.defaultSnoozeDuration = const Duration(hours: 24),
  })  : _providers = List<RecommendationProvider>.unmodifiable(providers),
        _recommendationsRepo = recommendationsRepository,
        _ignoredRepo = ignoredItemsRepository,
        deduplicator = deduplicator ?? RecommendationDeduplicator(ranker: ranker),
        _clock = clock ?? _defaultUtcClock;

  /// `item_type` used in `ignored_items` for ignored Attention Feed cards.
  static const String ignoredItemType = 'recommendation';
  static const String _signaturePrefix = 'sig:';

  final List<RecommendationProvider> _providers;
  final RecommendationsRepository _recommendationsRepo;
  final IgnoredItemsRepository _ignoredRepo;

  /// Deterministic ranker used to score and order recommendations.
  final RecommendationRanker ranker;

  /// Deduplicator used to suppress overlapping suggestions (`HOM-05`).
  final RecommendationDeduplicator deduplicator;

  final DateTime Function() _clock;

  /// Default snooze duration when no explicit duration or timestamp is given.
  final Duration defaultSnoozeDuration;

  final Map<String, RecommendationItem> _itemsByKey =
      <String, RecommendationItem>{};
  bool _hasRefreshed = false;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  DateTime _nowUtc() => _clock().toUtc();

  @override
  Future<List<RecommendationItem>> refresh() async {
    final now = _nowUtc();
    final rawCandidates = <RecommendationCandidate>[];

    for (final provider in _providers) {
      try {
        final candidates = await provider.getRecommendations();
        rawCandidates.addAll(candidates);
      } catch (_) {
        // Isolate individual provider failures so the rest of the feed loads.
      }
    }

    final deduplicated = deduplicator.deduplicateCandidates(rawCandidates);
    final collected = <String, RecommendationCandidate>{
      for (final candidate in deduplicated) candidate.key: candidate,
    };

    final existingRows = await _recommendationsRepo.getAll();
    final rowsByKey = <String, RecommendationEntry>{};
    for (final row in existingRows) {
      final key = row.targetPath;
      if (key != null && key.isNotEmpty) {
        rowsByKey[key] = row;
      }
    }

    final ignoredRows = await _ignoredRepo.getAll();
    final ignoredByKey = <String, IgnoredItemEntry>{};
    for (final entry in ignoredRows) {
      if (entry.itemType == ignoredItemType) {
        ignoredByKey[entry.path] = entry;
      }
    }

    _itemsByKey.clear();

    // Remove stale active/completed rows that providers no longer emit.
    for (final row in existingRows) {
      final key = row.targetPath;
      if (key == null || !collected.containsKey(key)) {
        if (row.id != null &&
            (row.status == RecommendationStatus.active.storageKey ||
                row.status == RecommendationStatus.reviewed.storageKey)) {
          await _recommendationsRepo.deleteById(row.id!);
        }
      }
    }

    for (final candidate in collected.values) {
      final score = ranker.score(candidate);
      final priorityInt = ranker.toPriorityInt(score);
      final ignoredEntry = ignoredByKey[candidate.key];

      if (ignoredEntry != null) {
        final storedSig = _extractSignature(ignoredEntry.reason);
        if (storedSig == candidate.materialSignature) {
          // Nothing material changed; keep ignored and hidden.
          final existingRow = rowsByKey[candidate.key];
          if (existingRow?.id != null &&
              existingRow!.status != RecommendationStatus.ignored.storageKey) {
            await _recommendationsRepo.updateStatus(
              existingRow.id!,
              status: RecommendationStatus.ignored.storageKey,
              updatedAt: now,
            );
          }
          continue;
        }
        // Something material changed: clear the ignore record so it returns.
        await _ignoredRepo.remove(candidate.key, itemType: ignoredItemType);
      }

      final existingRow = rowsByKey[candidate.key];
      if (existingRow == null) {
        final inserted = await _recommendationsRepo.insert(
          RecommendationEntry(
            type: candidate.source.storageKey,
            title: candidate.title,
            description: candidate.explanation,
            targetPath: candidate.key,
            sizeBytes: candidate.sizeBytes,
            priority: priorityInt,
            status: RecommendationStatus.active.storageKey,
            createdAt: now,
            updatedAt: now,
          ),
        );
        _itemsByKey[candidate.key] = RecommendationItem(
          id: inserted.id,
          candidate: candidate,
          score: score,
          status: RecommendationStatus.active,
          createdAt: inserted.createdAt,
          updatedAt: inserted.updatedAt,
        );
        continue;
      }

      final persistedStatus =
          RecommendationStatus.fromStorageKey(existingRow.status);

      if (persistedStatus == RecommendationStatus.snoozed) {
        final snoozedUntil = existingRow.snoozedUntil;
        if (snoozedUntil != null && now.isBefore(snoozedUntil)) {
          _itemsByKey[candidate.key] = RecommendationItem(
            id: existingRow.id,
            candidate: candidate,
            score: score,
            status: RecommendationStatus.snoozed,
            snoozedUntil: snoozedUntil,
            createdAt: existingRow.createdAt,
            updatedAt: existingRow.updatedAt,
          );
          continue;
        }
      }

      // Active, expired snooze, un-ignored, or previously reviewed item that
      // still applies: refresh metadata and mark active.
      if (existingRow.id != null) {
        await _recommendationsRepo.deleteById(existingRow.id!);
      }
      final updated = await _recommendationsRepo.insert(
        RecommendationEntry(
          type: candidate.source.storageKey,
          title: candidate.title,
          description: candidate.explanation,
          targetPath: candidate.key,
          sizeBytes: candidate.sizeBytes,
          priority: priorityInt,
          status: RecommendationStatus.active.storageKey,
          createdAt: existingRow.createdAt,
          updatedAt: now,
        ),
      );
      _itemsByKey[candidate.key] = RecommendationItem(
        id: updated.id,
        candidate: candidate,
        score: score,
        status: RecommendationStatus.active,
        createdAt: updated.createdAt,
        updatedAt: updated.updatedAt,
      );
    }

    _hasRefreshed = true;
    return _collectActiveSorted(now);
  }

  @override
  Future<List<RecommendationItem>> getActiveFeed() async {
    if (!_hasRefreshed) {
      return refresh();
    }
    return _collectActiveSorted(_nowUtc());
  }

  @override
  Future<RecommendationDecisionResult> decide(
    String key, {
    required RecommendationDecision decision,
    Duration? snoozeDuration,
    DateTime? remindAt,
  }) async {
    final now = _nowUtc();
    final item = _itemsByKey[key];
    if (item == null) {
      throw StateError('Unknown recommendation key: $key');
    }

    switch (decision) {
      case RecommendationDecision.review:
        if (item.id != null) {
          await _recommendationsRepo.updateStatus(
            item.id!,
            status: RecommendationStatus.reviewed.storageKey,
            updatedAt: now,
          );
        }
        _itemsByKey[key] = item.copyWith(
          status: RecommendationStatus.reviewed,
          updatedAt: now,
        );
        return RecommendationDecisionResult(
          key: key,
          decision: decision,
          appliedAt: now,
          action: item.action,
        );

      case RecommendationDecision.remindLater:
        final targetTime =
            (remindAt ?? now.add(snoozeDuration ?? defaultSnoozeDuration))
                .toUtc();
        if (item.id != null) {
          await _recommendationsRepo.updateStatus(
            item.id!,
            status: RecommendationStatus.snoozed.storageKey,
            snoozedUntil: targetTime,
            updatedAt: now,
          );
        }
        _itemsByKey[key] = item.copyWith(
          status: RecommendationStatus.snoozed,
          snoozedUntil: targetTime,
          updatedAt: now,
        );
        return RecommendationDecisionResult(
          key: key,
          decision: decision,
          appliedAt: now,
          snoozedUntil: targetTime,
        );

      case RecommendationDecision.ignore:
        if (item.id != null) {
          await _recommendationsRepo.updateStatus(
            item.id!,
            status: RecommendationStatus.ignored.storageKey,
            updatedAt: now,
          );
        }
        await _ignoredRepo.upsert(
          IgnoredItemEntry(
            path: key,
            itemType: ignoredItemType,
            reason: '$_signaturePrefix${item.candidate.materialSignature}',
            ignoredAt: now,
          ),
        );
        _itemsByKey[key] = item.copyWith(
          status: RecommendationStatus.ignored,
          updatedAt: now,
        );
        return RecommendationDecisionResult(
          key: key,
          decision: decision,
          appliedAt: now,
        );
    }
  }

  Future<List<RecommendationItem>> _collectActiveSorted(DateTime now) async {
    final active = <RecommendationItem>[];

    for (final entry in _itemsByKey.entries.toList(growable: false)) {
      final item = entry.value;
      if (item.status == RecommendationStatus.snoozed) {
        final snoozedUntil = item.snoozedUntil;
        if (snoozedUntil == null || !now.isBefore(snoozedUntil)) {
          if (item.id != null) {
            await _recommendationsRepo.updateStatus(
              item.id!,
              status: RecommendationStatus.active.storageKey,
              updatedAt: now,
            );
          }
          final woken = RecommendationItem(
            id: item.id,
            candidate: item.candidate,
            score: item.score,
            status: RecommendationStatus.active,
            createdAt: item.createdAt,
            updatedAt: now,
          );
          _itemsByKey[entry.key] = woken;
          active.add(woken);
        }
      } else if (item.status == RecommendationStatus.active) {
        active.add(item);
      }
    }

    active.sort(ranker.compareItems);
    return List<RecommendationItem>.unmodifiable(active);
  }

  String? _extractSignature(String? reason) {
    if (reason == null || !reason.startsWith(_signaturePrefix)) {
      return null;
    }
    return reason.substring(_signaturePrefix.length);
  }
}
