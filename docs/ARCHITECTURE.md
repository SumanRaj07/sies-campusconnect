# SIES CampusConnect — Architecture (Phase 1)

SIES College of Commerce and Economics, Mumbai. Flutter + Supabase,
with a local demo-mode fallback when Supabase is not configured.

## Layered architecture

```
┌─────────────────────────────────────────────────────────────────┐
│ UI layer — lib/features/<module>/<module>_page.dart             │
│   Pages only. No direct Supabase / SharedPreferences access.    │
│   Uses theme (AppTheme), providers, and services below.         │
├─────────────────────────────────────────────────────────────────┤
│ State layer — lib/providers/providers.dart (Riverpod)           │
│   authServiceProvider, currentUserProvider, authBusyProvider,   │
│   databaseServiceProvider, syncStatusProvider,                  │
│   syncStatusStreamProvider, auditServiceProvider,               │
│   notificationServiceProvider, incomingNotificationsProvider,  │
│   isDemoModeProvider                                            │
├─────────────────────────────────────────────────────────────────┤
│ Service layer — lib/services/                                   │
│   AuthService (ChangeNotifier)   — login, RBAC, lockout, reset  │
│   DatabaseService (ChangeNotifier) — Supabase + demo store,     │
│     syncStatus stream (synced / pending / offline)              │
│   AuditService                   — logChange audit trail        │
│   NotificationService            — in-app store + FCM (opt-in)  │
├─────────────────────────────────────────────────────────────────┤
│ Data layer — lib/models/, lib/data/demo_seed.dart,              │
│   lib/config/supabase_config.dart                               │
│   Models are the contract: field names match the SQL columns.   │
├─────────────────────────────────────────────────────────────────┤
│ Backend — Supabase (Postgres + Auth)                            │
│   supabase/migrations/0001_initial_schema.sql (50 tables)       │
│   supabase/seed.sql (demo data)                                 │
│   Demo mode: SharedPreferences-backed local store instead.      │
└─────────────────────────────────────────────────────────────────┘
```

## Folder structure

```
sies-campusconnect/
├── lib/
│   ├── main.dart                     # entry point; Supabase init (if configured)
│   ├── app_router.dart               # go_router routes + role redirects
│   ├── config/supabase_config.dart   # --dart-define credentials, isDemoMode
│   ├── core/theme/app_theme.dart     # exact palette, no gradients/emojis
│   ├── data/demo_seed.dart           # demo-mode seed data (mirrors seed.sql)
│   ├── models/models.dart            # User, AppRole, Department, Course,
│   │                                 # Division, AcademicYear, Semester,
│   │                                 # Student, Parent, Teacher, AppModule
│   ├── providers/providers.dart      # Riverpod providers (see above)
│   ├── services/
│   │   ├── auth_service.dart
│   │   ├── database_service.dart
│   │   ├── audit_service.dart
│   │   └── notification_service.dart
│   ├── widgets/
│   │   ├── app_shell.dart            # AppBar + drawer + bottom nav + banner
│   │   └── placeholder_page.dart     # Phase 1 placeholder body
│   └── features/                     # one folder per module (22 folders)
│       ├── admin/ admissions/ assignments/ attendance/ auth/
│       ├── dashboard/ events/ exams/ feedback/ fees/ leave/
│       ├── logbook/ notices/ notes/ notifications/ reports/
│       ├── search/ settings/ students/ syllabus/ teachers/
│       └── timetable/
├── supabase/
│   ├── migrations/0001_initial_schema.sql
│   └── seed.sql
├── test/smoke_test.dart
├── assets/images/
├── docs/ARCHITECTURE.md  DATABASE.md  PHASE1_PLAN.md  CONTRACTS.md
└── .env.example
```

## Tech choices

| Concern | Choice | Why |
|---|---|---|
| Framework | Flutter 3.47 / Dart 3.13 | Android + Web from one codebase |
| State | flutter_riverpod ^3.0.0 | Providers for auth/user/sync/notifications |
| Navigation | go_router ^17.0.0 | Declarative routes + role redirects |
| Backend | supabase_flutter ^2.10.0 | Postgres + Auth; demo-mode fallback |
| Push | firebase_core ^4 / firebase_messaging ^16 | Only initialised when google-services.json is bundled |
| Charts | fl_chart ^1.1.1 | Dashboards / reports |
| Exports | pdf ^3.11.3, csv ^6.0.0 | Report downloads |
| Files | file_picker 10.3.10 (exact) | 10.3.11 is retracted on pub.dev |
| Local store | shared_preferences ^2.5.3 | Demo-mode users, session, login history |
| Hashing | crypto ^3.0.7 | Salted SHA-256 demo passwords |
| Dates | intl ^0.20.2 | Dashboard date formatting |

## Rules every agent must follow

1. **Never report an op as saved until the server confirms it.**
   `DatabaseService` throws on failure; callers show "Pending sync",
   never success.
2. **Every important change goes through `AuditService.logChange`.**
3. **No fake statistics.** Dashboard numbers come from real records.
4. **No emojis, no gradients** anywhere in the UI. Only `AppTheme` colours.
5. **No placement, library or digital-ID** tables, screens, routes or
   nav items — ever.
6. **No plaintext passwords.** Demo passwords are salted SHA-256 hashes.
7. **No real credentials hardcoded.** Supabase keys come only from
   `--dart-define` (see `.env.example`).
8. **No self-registration for students.**

## Permission matrix — 6 roles × 18 modules

`A` = Allow (full), `S` = Scoped (own department / own records / own child),
`D` = Deny. Source of truth in code: `AuthService.accessLevel`.

| Module | Principal | Administrator | HOD | Teacher | Student | Parent |
|---|---|---|---|---|---|---|
| Dashboards | A | A | S | S | S | S |
| Admissions | A | A | S | D | D | D |
| Student Management | A | A | S | S | D | D |
| Faculty Management | A | A | S | D | D | D |
| Attendance | A | A | S | S | S | S |
| Timetable | A | A | S | S | S | S |
| Syllabus Tracker | A | A | S | S | S | D |
| Notice Board | A | A | S | S | S | S |
| Notes Sharing | A | A | S | S | S | D |
| Faculty Feedback | A | A | S | S | S | D |
| Notifications | A | A | S | S | S | S |
| Examinations | A | A | S | S | S | S |
| Events | A | A | S | S | S | D |
| Faculty Logbook | A | A | S | S | D | D |
| Fees & Payments | A | A | S | D | S | S |
| Assignments | A | A | S | S | S | D |
| Leave Management | A | A | S | S | S | S |
| Reports | A | A | S | S | S | S |

Notes:
- **Principal Control Center** (`/admin`, 24 areas) is Principal +
  Administrator only — enforced separately in `app_router.dart`.
- HOD/Teacher scoping is by `department_id` (`AuthService.isDepartmentScoped`).
- Parent scoping is by linked child (`AuthService.childOfParent` /
  `parentOf`); a parent sees only that child's records.
- Student scoping is by their own `user_id` / student record.

## Principal Control Center — 24 areas (scope for the admin agent)

User & role management, department management, course & division setup,
academic year / semester setup, subject management, teacher assignments,
admission oversight, fee structure management, notice approval, event
approval, leave approvals, attendance oversight, examination oversight,
feedback oversight, reports & analytics, audit log viewer, notification
broadcast, app settings, backup & restore, data import (CSV/Excel),
data export, account activation/deactivation, login-history review,
system health / sync status. (All behind `/admin`; Principal +
Administrator only.)
