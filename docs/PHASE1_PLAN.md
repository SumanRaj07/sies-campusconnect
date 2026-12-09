# SIES CampusConnect — Phase 1 Plan

## What Phase 1 delivered (this foundation)

- **Project scaffold**: `flutter create` (org `com.sies`, package
  `com.sies.campusconnect`, v1.0.0+1, SDK ^3.13.7 / Flutter >=3.47.0),
  Android + Web. Default counter app deleted.
- **Dependencies**: exact pins in `pubspec.yaml` (incl. `file_picker:
  10.3.10` exact — 10.3.11 retracted; Kotlin pinned to 2.2.20 in
  `android/settings.gradle.kts` because Flutter's default 2.4.0
  artifacts hang downloading through the proxy). `flutter pub get`
  passes. Gradle `distributionUrl` left as the default https URL in
  source; QA points it at a local file only for builds.
- **Theme**: `lib/core/theme/app_theme.dart` — exact palette
  (#FFFDF5 background, white cards, #F4C84A / #F9E8A5 accents,
  #252525 / #777777 text, #34865A / #D99A27 / #D9534F status,
  #EAE6D8 borders), no gradients, no emojis.
- **Auth**: `lib/services/auth_service.dart` — email/password login,
  Supabase Auth when configured, demo mode (salted SHA-256 in
  SharedPreferences) otherwise; 6 demo accounts (password `Demo@1234`);
  password reset (real email in Supabase mode, in-app in demo mode),
  change password, secure logout, activation/deactivation flags,
  session persistence, local login history, 5-attempt / 15-min lockout,
  RBAC helpers (`canAccess`, `accessLevel`, `isDepartmentScoped`,
  `parentOf`, `childOfParent`). No self-registration.
- **Data layer**: `DatabaseService` (Supabase wrapper + demo store,
  `syncStatus` stream synced/pending/offline, never reports saved until
  confirmed), `AuditService.logChange`, `NotificationService` (in-app
  store + FCM only when google-services.json is bundled).
- **Providers**: `lib/providers/providers.dart` (auth, current user,
  sync status + stream, audit, notifications, demo mode).
- **Supabase schema**: `supabase/migrations/0001_initial_schema.sql` —
  all 50 entities, PKs/FKs/unique constraints/indexes/timestamps, RLS
  enabled with starter policies (TODO: admin agent tightens them).
  Validated with pglast: parses clean (97 statements). Seed:
  `supabase/seed.sql` (22 statements, parses clean) — mirrors the
  Dart demo seed.
- **Navigation**: `lib/app_router.dart` (go_router) — login, role
  dashboards, one route per feature page; role-based redirects
  (unauthenticated → /login, wrong role → /unauthorized). Bottom nav
  (5 tabs per role) + drawer in `lib/widgets/app_shell.dart`.
- **Pages**: real login page + real role-based dashboard (counts and
  attendance % computed from real records, scoped per role). One
  minimal placeholder per other module (22 feature folders, exact list
  in CONTRACTS.md). No complaints module, no placement / library /
  digital-ID anywhere.
- **Docs**: ARCHITECTURE.md, DATABASE.md, PHASE1_PLAN.md (this file),
  CONTRACTS.md (the key file for feature agents).
- **Config**: `.env.example` (SUPABASE_URL / SUPABASE_ANON_KEY via
  --dart-define only); `.gitignore` verified (`/build/`,
  `.dart_tool/`, plus `.env` and `google-services.json`).
- **Verification**: `flutter analyze` — 0 issues. `flutter test` —
  5/5 pass (`test/smoke_test.dart`). No APK built (QA agent's job).

## What each later phase builds

| Phase | Scope | Owner notes |
|---|---|---|
| 2 — Students & Admissions | Students page (CRUD, enrolments, CSV import), Admissions workflow (all 6 stages, document checklist, merit list) | Uses `students`, `admissions`, `student_enrollments` tables; audit every status change |
| 3 — Faculty & Timetable | Faculty page, teacher assignments, lecture scheduler (conflict detection), syllabus tracker (units/topics/progress) | `teachers`, `teacher_assignments`, `lecture_schedules`, `classrooms`, `syllabus_*` |
| 4 — Attendance | Mark attendance per session, corrections workflow, attendance % reports, parent alerts | `attendance_sessions`, `attendance_records`, `attendance_corrections`; notify parents on absence |
| 5 — Notices, Notes & Events | Notice board with targeting, study materials upload/download, events + registrations | `notices`, `notice_targets`, `study_materials`, `events`, `event_registrations`, `event_attendance` |
| 6 — Examinations | Exams, question banks, online exam taking, submissions, results + marks (marks UI lives under exams) | `examinations`, `question_banks`, `examination_questions`, `examination_submissions`, `examination_results` |
| 7 — Fees & Assignments | Fee structures, student fees, payment records + receipts, assignments + submissions + grading | `fee_structures`, `student_fees`, `payment_records`, `assignments`, `assignment_submissions` |
| 8 — Feedback, Logbook & Leave | Feedback forms/questions/responses, faculty logbook, leave applications + approvals | `feedback_*`, `faculty_logbooks`, `leave_applications` |
| 9 — Admin & Principal | Principal Control Center (24 areas), user/role management, audit log viewer, reports, global search, notifications prefs, settings, backups | `/admin`; tighten RLS policies first; `audit_logs`, `app_settings`, `backup_logs` |
| QA | APK build (offline Gradle, local distributionUrl), web build, device testing, release | Do not change `distributionUrl` in source; point at local file only for the build |

## Rules for later phases

- Read `docs/CONTRACTS.md` first. Do not create files outside your
  assigned files. Do not modify `app_router.dart`, auth, theme, models
  or services except through the listed extension points.
- Every write goes through `DatabaseService` + `AuditService.logChange`.
- Scope every query by role (department / own records / own child).
- Keep the demo seed and `supabase/seed.sql` in sync when adding seed data.
