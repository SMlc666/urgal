import 'package:flutter_test/flutter_test.dart';
import 'package:urgal2_shell/android_generated.dart';

void main() {
  test('new desired extent survives a canceled command while busy', () {
    final budget = GeneratedReconcileBudget();
    final issued = budget.revision;
    budget.changed(); // rotation or lifecycle arrived during the command
    expect(budget.after('resize', issued, completed: false, recoverable: true), true);
    final latest = budget.revision;
    expect(budget.after('resize', latest, completed: false, recoverable: true), true);
    expect(budget.after('resize', latest, completed: false, recoverable: true), false);
  });
  test('no same-generation confirm replay; only new desired state reconciles', () {
    final budget = GeneratedReconcileBudget();
    final issued = budget.revision;
    expect(budget.after('confirm', issued, completed: false, recoverable: true), false);
    budget.changed();
    // The caller only reconciles pause/resume/resize, never confirm.
    expect(budget.after('confirm', issued, completed: false, recoverable: true), true);
    expect(budget.after('confirm', budget.revision, completed: false, recoverable: true), false);
    expect(budget.after('resume', budget.revision, completed: false, recoverable: false), false);
  });
}
