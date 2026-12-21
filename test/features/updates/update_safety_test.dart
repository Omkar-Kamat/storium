import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/data/update_command_validator.dart';
import 'package:storage_keeper/features/updates/data/update_error_classifier.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

void main() {
  group('UpdateCommandValidator', () {
    test('accepts valid APT, Snap, and Flatpak identifiers', () {
      expect(UpdateCommandValidator.isValidAptPackage('curl'), isTrue);
      expect(UpdateCommandValidator.isValidAptPackage('libstdc++6:amd64'), isTrue);
      expect(UpdateCommandValidator.isValidSnapName('firefox'), isTrue);
      expect(UpdateCommandValidator.isValidSnapRevision('2322'), isTrue);
      expect(UpdateCommandValidator.isValidFlatpakId('md.obsidian.Obsidian'), isTrue);
    });

    test('rejects injection, traversal, and option-flag inputs', () {
      expect(UpdateCommandValidator.isValidAptPackage('curl; rm -rf /'), isFalse);
      expect(UpdateCommandValidator.isValidAptPackage('--force-yes'), isFalse);
      expect(UpdateCommandValidator.isValidAptPackage('../etc/passwd'), isFalse);
      expect(UpdateCommandValidator.isValidSnapName('snap && whoami'), isFalse);
      expect(UpdateCommandValidator.isValidSnapRevision('12a'), isFalse);
      expect(UpdateCommandValidator.isValidFlatpakId('-evil'), isFalse);
      expect(
        () => UpdateCommandValidator.validateAptPackages(['curl', 'bad pkg']),
        throwsFormatException,
      );
    });
  });

  group('UpdateErrorClassifier', () {
    test('detects cancelled pkexec authentication', () {
      final err = UpdateErrorClassifier.classify(
        const CommandOutput(
          exitCode: 126,
          stdout: '',
          stderr: 'Request dismissed',
        ),
        usedPkexec: true,
      );
      expect(err.kind, UpdateFailureKind.authenticationCancelled);
    });

    test('detects locked package system', () {
      final err = UpdateErrorClassifier.classify(
        const CommandOutput(
          exitCode: 100,
          stdout: '',
          stderr: 'E: Unable to acquire the dpkg frontend lock (/var/lib/dpkg/lock-frontend)',
        ),
      );
      expect(err.kind, UpdateFailureKind.lockedPackageSystem);
    });

    test('detects interrupted downloads', () {
      final err = UpdateErrorClassifier.classify(
        const CommandOutput(
          exitCode: 100,
          stdout: '',
          stderr: 'E: Failed to fetch http://archive.ubuntu.com/ubuntu/pool/foo.deb  Connection timed out',
        ),
      );
      expect(err.kind, UpdateFailureKind.interruptedDownload);
    });
  });
}
