import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/treemap_layout.dart';

ExplorerEntry _entry(String name, int sizeBytes, {int fileCount = 1}) {
  return ExplorerEntry(
    path: '/root/$name',
    name: name,
    parentPath: '/root',
    kind: fileCount > 1 ? ExplorerEntryKind.folder : ExplorerEntryKind.file,
    sizeBytes: sizeBytes,
    modifiedAt: DateTime.utc(2026, 12, 20),
    category: StorageCategory.documents,
    fileCount: fileCount,
  );
}

void main() {
  test('computes proportional areas matching entry byte shares (EXP-01)', () {
    final entries = <ExplorerEntry>[
      _entry('Big', 600, fileCount: 10),
      _entry('Medium', 300, fileCount: 5),
      _entry('Small', 100, fileCount: 2),
      _entry('Empty', 0),
    ];

    final nodes = SquarifiedTreemapLayout.compute(
      entries: entries,
      width: 1000,
      height: 500,
    );

    expect(nodes.length, 3);
    final totalArea = nodes.fold<double>(0, (s, n) => s + n.width * n.height);
    expect(totalArea, closeTo(500000, 1.0));

    final big = nodes.firstWhere((n) => n.label == 'Big');
    final med = nodes.firstWhere((n) => n.label == 'Medium');
    final small = nodes.firstWhere((n) => n.label == 'Small');

    expect(big.width * big.height, closeTo(300000, 1.0));
    expect(med.width * med.height, closeTo(150000, 1.0));
    expect(small.width * small.height, closeTo(50000, 1.0));
    expect(big.fractionOfParent, closeTo(0.6, 0.001));
  });

  test('aggregates tail items and lays out 25,000 entries smoothly', () {
    final entries = List<ExplorerEntry>.generate(
      25000,
      (i) => _entry('file_$i.bin', 25000 - i),
    );

    final sw = Stopwatch()..start();
    final nodes = SquarifiedTreemapLayout.compute(
      entries: entries,
      width: 1200,
      height: 400,
    );
    sw.stop();

    expect(nodes.length, 48);
    expect(nodes.last.isAggregatedOther, isTrue);
    expect(nodes.last.aggregatedCount, 25000 - 47);
    expect(sw.elapsedMilliseconds, lessThan(250));
  });
}
