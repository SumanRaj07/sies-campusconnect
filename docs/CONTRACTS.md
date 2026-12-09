# SIES CampusConnect — Contracts (Phase 1)

**THE KEY FILE for feature agents.** This is the exact surface you build
on. If it is not in this file, do not invent it — ask the Phase 1 owner.

## The one rule

> **Do not create files outside your assigned files. Do not modify
> `app_router.dart`, auth, theme, models or services except through the
> extension points listed at the bottom of this file.**

Your assigned files are the page(s) under your feature folder
(`lib/features/<module>/`) plus any new widgets/services that live
**inside that same folder**. Shared helpers go in
`lib/features/<module>/` too, or ask for a shared home first.

## Routes + page classes

Every page is a `StatelessWidget` or `StatefulWidget` with a
`const` constructor taking only `{super.key}`. Route paths are fixed.

| Route | Page class | File |
|---|---|---|
| `/login` | `LoginPage` | `lib/features/auth/login_page.dart` |
| `/unauthorized` | `UnauthorizedPage` | `lib/features/auth/unauthorized_page.dart` |
| `/` | `DashboardPage` | `lib/features/dashboard/dashboard_page.dart` |
| `/admin` | `AdminPage` | `lib/features/admin/admin_page.dart` |
| `/admissions` | `AdmissionsPage` | `lib/features/admissions/admissions_page.dart` |
| `/assignments` | `AssignmentsPage` | `lib/features/assignments/assignments_page.dart` |
| `/attendance` | `AttendancePage` | `lib/features/attendance/attendance_page.dart` |
| `/events` | `EventsPage` | `lib/features/events/events_page.dart` |
| `/exams` | `ExamsPage` | `lib/features/exams/exams_page.dart` |
| `/fees` | `FeesPage` | `lib/features/fees/fees_page.dart` |
| `/feedback` | `FeedbackPage` | `lib/features/feedback/feedback_page.dart` |
| `/leave` | `LeavePage` | `lib/features/leave/leave_page.dart` |
| `/logbook` | `LogbookPage` | `lib/features/logbook/logbook_page.dart` |
| `/notices` | `NoticesPage` | `lib/features/notices/notices_page.dart` |
| `/notes` | `NotesPage` | `lib/features/notes/notes_page.dart` |
| `/notifications` | `NotificationsPage` | `lib/features/notifications/notifications_page.dart` |
| `/reports` | `ReportsPage` | `lib/features/reports/reports_page.dart` |
| `/search` | `SearchPage` | `lib/features/search/search_page.dart` |
| `/settings` | `SettingsPage` | `lib/features/settings/settings_page.dart` |
| `/students` | `StudentsPage` | `lib/features/students/students_page.dart` |
| `/syllabus` | `SyllabusPage` | `lib/features/syllabus/syllabus_page.dart` |
| `/teachers` | `TeachersPage` | `lib/features/teachers/teachers_page.dart` |
| `/timetable` | `TimetablePage` | `lib/features/timetable/timetable_page.dart` |

Notes:
- The faculty module lives in `lib/features/teachers/` (class
  `TeachersPage`, route `/teachers`).
- Marks UI lives **inside the exams module** (`lib/features/exams/`),
  not in a separate marks folder.
- There is **no** complaints module, no placement module, no library
  module, no digital-ID module. Never create those folders, tables,
  routes or nav items.
- Feature folders (exact list, 22): `admin, admissions, assignments,
  attendance, auth, dashboard, events, exams, feedback, fees, leave,
  logbook, notices, notes, notifications, reports, search, settings,
  students, syllabus, teachers, timetable`.

Navigation: `context.go('/students')` etc. (go_router). Bottom nav and
drawer are provided by `AppShell` (`lib/widgets/app_shell.dart`) —
wrap every page body in it: `AppShell(title: 'Students', body: ...)`.
Use `mainTabsFor(role)` / `drawerEntriesFor(role)` only via `AppShell`;
do not build your own nav.

## Service APIs (use these — never touch Supabase / SharedPreferences directly)

### AuthService — `lib/services/auth_service.dart` (singleton `AuthService.instance`)

```dart
User? get currentUser;
bool get isLoggedIn;
bool get isInitialised;
bool get isBusy;
bool get isDemoMode;
AppRole? get currentRole;

Future<void> init();
Future<String?> login(String email, String password);   // null = success, else error message
Future<void> logout();
Future<String?> requestPasswordReset(String email);     // null = ok (Supabase: email sent; demo: proceed to in-app reset)
Future<String?> resetDemoPassword(String email, String newPassword); // demo mode only
Future<String?> changePassword(String currentPassword, String newPassword);
Future<String?> createLoginCredentials({required String email, required String password, required AppRole role, required String profileId});
  // Demo mode: stores salted SHA-256 credentials so a newly created
  // account can sign in (used by admission-approval + teacher/student
  // creation flows via provisionCredentials). Supabase mode: returns
  // guidance instead of pretending to work — Auth user creation needs
  // the service-role key in a backend / the Supabase dashboard.
static Future<String?> provisionCredentials({required String email, required String? password, required AppRole role, required String profileId});
  // Creation-flow wrapper: null password = no-op; demo-mode failure
  // throws StateError; Supabase-mode guidance is returned for the UI.
Future<String?> setAccountActive(String userId, bool active);
Future<List<LoginHistoryEntry>> loginHistory();

static AccessLevel accessLevel(AppRole role, AppModule module); // allow / deny / scoped
static bool canAccess(AppRole role, AppModule module);
static bool isDepartmentScoped(AppRole role);           // true for hod, teacher
Future<Parent?> parentOf(String studentId);
Future<Student?> childOfParent(String parentUserId);

// Constants
static const int maxFailedAttempts = 5;
static const Duration lockoutDuration = Duration(minutes: 15);
```

RBAC rule: check `AuthService.canAccess(role, module)` before showing
anything, and scope queries — HOD/Teacher by `user.departmentId`,
Student by own `userId`, Parent by `childOfParent(user.id)`.

### DatabaseService — `lib/services/database_service.dart` (singleton `DatabaseService.instance`)

```dart
SyncStatus get syncStatus;                 // synced | pending | offline
Stream<SyncStatus> get syncStatusStream;
bool get isDemoMode;

Future<void> init();
Future<List<Map<String, dynamic>>> fetchAll(String table,
    {Map<String, dynamic>? equals, String? orderBy, bool ascending = true, int? limit});
Future<Map<String, dynamic>?> fetchById(String table, String id);
Future<Map<String, dynamic>> insert(String table, Map<String, dynamic> row);
Future<Map<String, dynamic>> update(String table, String id, Map<String, dynamic> changes);
Future<void> delete(String table, String id);
Future<int> retryPendingOps();             // Supabase mode only; returns count synced
Future<void> resetDemoData();              // demo mode only
```

**Hard rule:** `insert` / `update` / `delete` throw on failure. A throw
means "NOT saved" — show "Pending sync" (or "Offline"), never success.
Rows are plain `Map<String, dynamic>` with snake_case keys matching the
SQL column names. Table names are the 50 in `DATABASE.md`.

### AuditService — `lib/services/audit_service.dart` (singleton `AuditService.instance`)

```dart
Future<String?> logChange({
  required User user,
  required String recordType,   // table name, e.g. 'students'
  required String recordId,
  required String action,       // e.g. 'create', 'update', 'delete', 'approve'
  dynamic oldValue,              // JSON-safe map/value, or null
  dynamic newValue,
  String? reason,
  AuditApprovalStatus approvalStatus = AuditApprovalStatus.approved,
});
Future<List<Map<String, dynamic>>> historyFor(String recordType, String recordId, {int limit = 50});
Future<List<Map<String, dynamic>>> historyByUser(String userId, {int limit = 50});
Future<List<Map<String, dynamic>>> recent({int limit = 100});
```

Every important change (create/update/delete/status change/approval/
fee or marks change) MUST call `logChange`. If it returns null, the
audit write failed — surface that, do not pretend it logged.

### NotificationService — `lib/services/notification_service.dart` (singleton `NotificationService.instance`)

```dart
bool get fcmReady;                          // true only when FCM initialised
bool get isDemoMode;
Stream<AppNotification> get incoming;       // fires while the app is open
Future<void> init();                        // called once from main()
Future<AppNotification?> send({required String userId, required String title,
    required String body, String? module, String? recordId});
Future<List<AppNotification>> forUser(String userId);
Future<int> unreadCount(String userId);
Future<void> markRead(String notificationId);
Future<void> markAllRead(String userId);
```

`AppNotification` fields: `id, userId, title, body, module, recordId,
isRead, createdAt` (+ `fromJson` / `toJson` / `copyWith(isRead:)`).

## Providers — `lib/providers/providers.dart` (Riverpod)

```dart
authServiceProvider            // Provider<AuthService>
currentUserProvider            // Provider<User?>
authBusyProvider               // Provider<bool>
databaseServiceProvider        // Provider<DatabaseService>
syncStatusProvider             // Provider<SyncStatus>
syncStatusStreamProvider       // StreamProvider<SyncStatus>
auditServiceProvider           // Provider<AuditService>
notificationServiceProvider    // Provider<NotificationService>
incomingNotificationsProvider  // StreamProvider<AppNotification>
isDemoModeProvider             // Provider<bool>
```

Do not create parallel providers for auth, current user, sync status or
notifications.

## Models — `lib/models/models.dart`

```dart
enum AppRole { principal, administrator, hod, teacher, student, parent }
  // + AppRole.label, AppRole.fromString(String)

enum AppModule { dashboards, admissions, students, faculty, attendance,
  timetable, syllabus, notices, notes, feedback, notifications,
  examinations, events, logbook, fees, assignments, leave, reports }
  // + AppModule.label — 18 values only; never add placement/library/digitalId

class User { id, email, fullName, role, departmentId, isActive, createdAt, lastLoginAt
  // + fromJson, toJson, copyWith({isActive, lastLoginAt}) }
class Department { id, name, code, hodUserId, createdAt }
class Course { id, name, code, departmentId, durationYears, createdAt }
class Division { id, name, courseId, academicYearId, capacity, createdAt }
class AcademicYear { id, label, startDate, endDate, isCurrent, createdAt }
class Semester { id, academicYearId, number, label, startDate, endDate, isCurrent, createdAt }
class Student { id, userId, rollNumber, divisionId, courseId, semesterNumber,
  guardianName, guardianPhone, admissionStatus, createdAt }
class Parent { id, userId, studentId, relationship, phone, createdAt }
class Teacher { id, userId, employeeId, departmentId, designation,
  qualification, joiningDate, createdAt }
class LoginHistoryEntry { email, at, success, reason }
```

JSON keys are snake_case and match the SQL columns (`full_name`,
`department_id`, `roll_number`, …). Do not rename fields; if a new
model is needed, add it to `models.dart` and mirror it in SQL.

## Theme — `lib/core/theme/app_theme.dart`

Use ONLY these colours and the helpers. No new colours, no gradients,
no emojis anywhere.

```dart
AppTheme.background   // #FFFDF5  page background
AppTheme.surface      // #FFFFFF  cards
AppTheme.primary      // #F4C84A  primary accent
AppTheme.secondary    // #F9E8A5  secondary accent
AppTheme.textPrimary  // #252525
AppTheme.textSecondary// #777777
AppTheme.success      // #34865A
AppTheme.warning      // #D99A27
AppTheme.error        // #D9534F
AppTheme.border       // #EAE6D8
AppTheme.cardRadius   // 16
AppTheme.cardPadding  // EdgeInsets.all(16)
AppTheme.pagePadding  // EdgeInsets.all(16)
AppTheme.light        // ThemeData (already wired in main.dart)

AppTheme.card({required Widget child, EdgeInsetsGeometry? padding})
AppTheme.statusChip(String label, Color color)  // colour = one of the theme colours
```

Demo-mode banner: `DemoModeBanner` in `lib/widgets/app_shell.dart` —
shown automatically by `AppShell` when `AuthService.isDemoMode`.
Sync indicator: `SyncStatusChip` (same file) — already in the app bar.

## Config

```dart
// lib/config/supabase_config.dart
SupabaseConfig.url        // --dart-define SUPABASE_URL ('' when unset)
SupabaseConfig.anonKey    // --dart-define SUPABASE_ANON_KEY ('' when unset)
SupabaseConfig.isConfigured
SupabaseConfig.isDemoMode // true when either value is missing
```

Never hardcode credentials. Never read `.env` at runtime — values come
only from `--dart-define`.

## Demo data — `lib/data/demo_seed.dart`

```dart
DemoSeed.demoPassword   // 'Demo@1234' (demo accounts only)
DemoSeed.demoStudentId  // 'student-demo-001'
DemoSeed.tables()       // Map<String, List<Map<String, dynamic>>> — all demo tables
// + users(), departments(), courses(), academicYears(), semesters(),
//   divisions(), teachers(), students(), parents(), subjects(),
//   lectureSchedules(), notices(), admissions(), feeStructures(),
//   attendanceRecords()
```

Demo accounts (password `Demo@1234`): `principal@demo.sies.edu`,
`admin@demo.sies.edu`, `hod@demo.sies.edu` (dept BCom),
`teacher@demo.sies.edu`, `student@demo.sies.edu`,
`parent@demo.sies.edu` (linked to demo student Aarav Mehta).
Keep `demo_seed.dart` and `supabase/seed.sql` in sync when adding seed data.

## Extension points (the ONLY sanctioned ways to change Phase 1 files)

1. **New route**: ask the Phase 1 owner to register it in
   `app_router.dart` (with its `AppModule` for the role check). Do not
   edit the router yourself.
2. **New model / field**: add to `lib/models/models.dart` AND the
   matching SQL migration (new file under `supabase/migrations/`,
   never edit `0001_initial_schema.sql` after it is applied) AND
   `demo_seed.dart` / `seed.sql` if it needs seed data.
3. **New service method**: add it to the existing service class in
   `lib/services/` (do not create a parallel service for the same
   concern) and document it here.
4. **New theme need**: ask first — the palette is fixed. `statusChip`
   and `card` cover the standard cases.
5. **New provider**: only for your own feature's local state; never
   duplicate auth/user/sync/notifications providers.

## Verification before handing over

- `flutter analyze` — 0 issues.
- `flutter test` — all tests pass (add tests for your logic in
  `test/<module>_test.dart`).
- No fake statistics: every number on screen comes from a real record.
- No emojis, no gradients, only `AppTheme` colours.
- Every write goes through `DatabaseService` + `AuditService.logChange`.
- Role checks on every page (the router enforces the module check;
  you enforce the scoping inside the page).
