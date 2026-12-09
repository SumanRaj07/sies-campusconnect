# SIES CampusConnect — Testing Guide

## Commands

```bash
flutter analyze        # static analysis — expect: No issues found
flutter test           # full suite — expect: All tests passed
flutter test --concurrency=1   # use if a run stalls under memory pressure
flutter test test/role_isolation_test.dart   # role matrix only
```

## Current results (verified 2026-12-08)

* `flutter analyze` — **0 issues**
* `flutter test` — **80 tests, all passing**

## Test files

| File | What it covers |
| --- | --- |
| `test/smoke_test.dart` | App boots, demo seed loads, login screen renders |
| `test/role_isolation_test.dart` | Access matrix + data scoping + login-credential rules |
| `test/academic_modules_test.dart` | Attendance %, timetable conflicts, syllabus % |
| `test/student_learning_test.dart` | Notes, assignments, feedback flows |
| `test/admin_analytics_test.dart` | Dashboards, reports, fee summaries |

## Role-isolation matrix (enforced by `AuthService`, tested)

| Module | Principal | Admin | HOD | Teacher | Student | Parent |
| --- | --- | --- | --- | --- | --- | --- |
| Dashboards | full | full | scoped* | scoped* | own | linked child |
| Admissions | full | full | scoped | denied | denied | denied |
| Students | full | full | scoped | scoped | denied | linked child |
| Faculty | full | full | scoped | denied | denied | denied |
| Attendance | full | full | scoped | scoped | own | linked child |
| Timetable | full | full | scoped | scoped | own | linked child |
| Syllabus | full | full | scoped | scoped | own | denied |
| Notices | full | full | scoped | scoped | own | own |
| Notes | full | full | scoped | scoped | own | denied |
| Feedback | full | full | scoped | scoped | own | denied |
| Notifications | full | full | scoped | scoped | own | own |
| Examinations | full | full | scoped | scoped | own | linked child |
| Events | full | full | scoped | scoped | own | denied |
| Logbook | full | full | scoped | scoped | denied | denied |
| Fees | full | full | scoped | denied | own | linked child |
| Assignments | full | full | scoped | scoped | own | denied |
| Leave | full | full | scoped | scoped | own | linked child |
| Reports | full | full | scoped | scoped | own | linked child |

\* **scoped** = HOD/Teacher see only their own department / assigned
classes. **own** = the student sees only their own records.
**linked child** = a parent sees only the student(s) linked to them.

Data-scoping rules tested in `role_isolation_test.dart`:

* HOD (BCom) sees only BCom students and faculty — never another department.
* A student sees only their own attendance records.
* A parent sees only their linked child.
* A teacher sees only their assigned classes.
* The Principal sees everything.

## Calculation rules tested

* **Attendance %** = sessions attended ÷ sessions held × 100, per student
  per subject. Sessions with no record are not counted as attended.
* **Timetable conflict** = same teacher, room, or class assigned to two
  overlapping slots on the same day.
* **Syllabus %** = topics marked completed ÷ total topics × 100, per
  subject.

## Login-credential rules tested

* `createLoginCredentials` lets a new demo account sign in.
* Duplicate email and short passwords are rejected.
* `createStudent` with a password creates a sign-in-capable account;
  without a password it creates the profile only.

## What is NOT tested here

* RLS policies (`supabase/migrations/0003_role_aware_rls.sql`) are
  parse-validated only — they have not been run against a live Supabase
  project. Test them on your own project before production use.
* Push notifications (FCM) and any real payment gateway are not wired,
  so they have no tests.
