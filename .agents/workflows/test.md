---
description: Run flutter analyze and all tests and summarise failures.
---

# Test Workflow (`/test`)

Run static analysis and the full test suite, then summarise any issues.

1. **Run Static Analysis:**
   - Execute `flutter analyze`.
   - Record exit code and any errors, warnings, or lints.

2. **Run All Tests:**
   - Execute `flutter test`.
   - Record total passed, failed, and skipped tests.

3. **Summarise Results:**
   - If everything passes (`flutter analyze` exits 0 and all tests pass), report the clean summary with test counts.
   - If there are analyzer issues or test failures:
     - Group analyzer issues by file and rule.
     - Group test failures by test file and test name, including the key assertion or stack trace cause.
     - Suggest the likely root cause and next step for each failure.
