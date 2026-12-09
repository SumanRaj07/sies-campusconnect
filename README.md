# SIES CampusConnect

**College management app for SIES College of Commerce and Economics, Mumbai.**

SIES CampusConnect brings students, parents, teachers, heads of departments,
administrators and the principal into one system — attendance, timetable,
syllabus, fees, examinations, notices, assignments, leave and reports, all in
one place instead of registers and scattered files.

- **Platform:** Android (Flutter), with Flutter Web support
- **Backend:** Supabase (cloud database with offline sync), plus a fully
  working local **demo mode** when no Supabase project is configured
- **Version:** 1.0.0
- **Roles:** 6 — Principal, Administrator, HOD, Teacher, Student, Parent
- **Modules:** 18
- **Theme:** Light yellow and white

## Features — the 18 modules

| Module | What it does |
| --- | --- |
| Dashboards / Analytics | Live overview with counts and charts: students, faculty, today's attendance, pending fees, pending leave, admission and exam trends. Each role sees its own dashboard. |
| Admissions | Applications, document verification, merit lists, confirm or reject admissions, enrolment. |
| Student Management | Student profiles, divisions, promotion, parent linking, complete records. |
| Faculty Management | Teacher profiles, departments, subjects and classes assigned, workload. |
| Attendance | Teachers mark attendance lecture by lecture; attendance % is computed automatically per student, per subject and per department. |
| Lecture Scheduler / Timetable | Weekly timetables. Clashes — same teacher, room or class in two places — are flagged as conflicts. |
| Syllabus Tracker | Subject-wise topics; teachers mark topics completed after each lecture; coverage % updates automatically. |
| Notice Board | Notices for the whole college, a department, or a role. |
| Notes Sharing | Teachers upload study notes; students download them. |
| Faculty Feedback | Students and parents send feedback about teaching; HOD and Principal act on it. |
| Notifications | In-app alerts for notices, fee dues, exam schedules, results and leave decisions. |
| Examinations | Exam schedules, marks entry, results, and online examinations inside the app. |
| Events | College events with registrations and attendance. |
| Faculty Logbook | Daily teaching log, reviewed by the HOD. Students cannot see it. |
| Fees | Fee structures, collection, receipts and pending dues. Records and receipts only — no money moves through the app. |
| Assignments | Teachers create assignments with due dates; students submit; teachers review and grade. |
| Leave Management | Students and faculty apply for leave; the Principal approves or rejects; balances tracked. |
| Reports | Department, attendance, fee, admission and examination reports, exportable for meetings and audits. |

Extra features: **Principal Control Center** (whole-college overview, principal-only),
**global search** across students, teachers, notices and events, an **audit log**
of who changed what, and **offline sync** — the app keeps working without
internet and syncs when the connection returns.

## Roles and access

Access is enforced in the app **and** in the database (row-level security), so a
role can never open what it is not allowed to see — even through the API.

| Module | Principal | Administrator | HOD | Teacher | Student | Parent |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| Dashboards / Analytics | Full | Full | Dept | Class | Own | Child |
| Admissions | Full | Full | Dept | — | — | — |
| Student Management | Full | Full | Dept | Class | — | — |
| Faculty Management | Full | Full | Dept | — | — | — |
| Attendance | Full | Full | Dept | Class | Own | Child |
| Timetable | Full | Full | Dept | Class | Own | Child |
| Syllabus Tracker | Full | Full | Dept | Class | Own | — |
| Notice Board | Full | Full | Dept | Class | Own | Child |
| Notes Sharing | Full | Full | Dept | Class | Own | — |
| Faculty Feedback | Full | Full | Dept | Class | Own | — |
| Notifications | Full | Full | Dept | Class | Own | Child |
| Examinations | Full | Full | Dept | Class | Own | Child |
| Events | Full | Full | Dept | Class | Own | — |
| Faculty Logbook | Full | Full | Dept | Class | — | — |
| Fees | Full | Full | Dept | — | Own | Child |
| Assignments | Full | Full | Dept | Class | Own | — |
| Leave Management | Full | Full | Dept | Class | Own | Child |
| Reports | Full | Full | Dept | Class | Own | Child |

**Full** — the whole college. **Dept** — only the user's own department.
**Class** — only the teacher's assigned classes. **Own** — only the student's own
records. **Child** — only the parent's linked child. **—** — no access.

- **Principal** — sees everything; nothing is hidden or department-scoped.
- **Administrator** — runs day-to-day operations; every module, except the
  Principal Control Center.
- **HOD** — every module, scoped to their own department only.
- **Teacher** — assigned classes only; cannot open Admissions, Faculty or Fees.
- **Student** — own records only; cannot open Admissions, Students, Faculty or
  Logbook.
- **Parent** — only their linked child(ren); cannot see syllabus, notes,
  feedback, events or assignments.

## Tech stack

| Layer | Technology |
| --- | --- |
| App | Flutter 3.47 / Dart 3.13 (Android + Web) |
| State | flutter_riverpod, go_router |
| Backend | Supabase (Postgres + Auth + RLS), supabase_flutter |
| Charts / export | fl_chart, pdf, csv |
| Local storage | shared_preferences, path_provider (demo mode) |
| Push (optional) | firebase_core, firebase_messaging — only when `google-services.json` exists |

## Getting started

### Requirements

- Flutter SDK 3.x stable (Dart 3.x), JDK 17, Android SDK (compileSdk 36,
  minSdk 24), Gradle 9.3.1

### 1. Get the code

```bash
git clone https://github.com/SumanRaj07/sies-campusconnect.git
cd sies-campusconnect
flutter pub get
```

### 2. Run in demo mode (no setup needed)

```bash
flutter run
```

With no Supabase credentials the app runs in **demo mode**: all data is stored
locally on the device (SharedPreferences JSON store, salted SHA-256 passwords)
and a "Demo mode" banner is shown. Demo data mirrors `supabase/seed.sql`.

### 3. Connect Supabase (online mode)

1. Create a free project at https://supabase.com (no card needed).
2. In the Supabase SQL editor, run the migrations **in this order**:

   | Order | File |
   | --- | --- |
   | 1 | `supabase/migrations/0001_initial_schema.sql` |
   | 2 | `supabase/migrations/0002_academic_modules.sql` |
   | 2 | `supabase/migrations/0002_admin_extensions.sql` |
   | 2 | `supabase/migrations/0002_student_learning.sql` |
   | 3 | `supabase/migrations/0003_role_aware_rls.sql` |

   The three `0002_*` files are independent of each other and may run in any
   order, but all three must run after `0001` and before `0003`.
3. **Grant table access** — the RLS policies alone are not enough; the
   signed-in role also needs table privileges, or every query is denied
   (`42501 permission denied`). Run `supabase/fix_grants.sql`.
4. Optionally run `supabase/seed.sql` to load the demo records.
5. If the demo Auth users were created in the dashboard, their UUIDs differ
   from the seeded profile IDs — run `supabase/fix_auth_ids.sql` to link them
   (edit the email→UID mapping in the file first if your Auth UUIDs differ).
6. Copy your project URL and anon (publishable) key from
   **Project Settings → API**, then run:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<your-project>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```

Never commit these values. `.env.example` shows the same two keys; the app
reads them only from `--dart-define`, never from a committed file. Never share
the **service_role** key.

### 4. Build APKs

```bash
flutter build apk --debug     # debug APK, for testing
flutter build apk --release   # release APK (signed with the debug key — see limits)
```

APKs are written to `build/app/outputs/flutter-apk/`.

## Demo accounts

All six accounts use the password **`Demo@1234`**. Tap a demo account on the
login screen to fill it in automatically.

| Role | Name | Email |
| --- | --- | --- |
| Principal | Dr. Ananya Deshmukh | principal@demo.sies.edu |
| Administrator | Rohit Shetty | admin@demo.sies.edu |
| HOD | Prof. Kavita Iyer (BCom) | hod@demo.sies.edu |
| Teacher | Prof. Sunil Nair (BSc IT) | teacher@demo.sies.edu |
| Student | Aarav Mehta (BSc IT) | student@demo.sies.edu |
| Parent | Rajesh Mehta | parent@demo.sies.edu |

## Project structure

```
lib/
  main.dart            Entry point; initialises Supabase only when configured
  config/              Supabase configuration (dart-define values)
  models/              AppRole, AppModule, data models
  services/            20 services (auth, attendance, fees, exams, …)
  features/            22 feature areas (dashboard, admissions, …)
  widgets/             Shared UI (app shell, cards, …)
  data/demo_seed.dart  Demo-mode seed data (mirrors supabase/seed.sql)
supabase/
  migrations/          0001, three 0002s, 0003 (apply in order)
  seed.sql             Demo records for the cloud database
  fix_auth_ids.sql     Link seeded profiles to dashboard-created Auth users
  fix_grants.sql       Table grants for the authenticated role (required)
docs/
  SETUP.md             Full setup guide
  ARCHITECTURE.md      Architecture and offline-build notes
  DATABASE.md          Database reference (50 entities)
  MANUAL_PRINCIPAL.md  Principal user manual
  MANUAL_ADMIN.md      Administrator user manual
  MANUAL_FACULTY.md    HOD / Teacher user manual
  MANUAL_STUDENT.md    Student / Parent user manual
test/                  80 tests, incl. the role-isolation matrix
```

## Tests

```bash
flutter analyze   # 0 issues
flutter test      # 80/80 passing
```

## Known limits

- **Push notifications (FCM)** need a `google-services.json` in
  `android/app/` — not included. Without it, notifications are in-app only.
- **Fees / payments** are records and receipts only. No payment gateway is
  wired; no money moves through the app.
- **Notice / note attachments** are stored on-device only in demo mode.
- **Online-exam integrity** is human review only — no automated proctoring or
  cheating detection.
- **Release APK is signed with the debug key.** For a Play Store release,
  create a real upload key and configure signing in
  `android/app/build.gradle.kts`.
- Demo-mode data lives on one device only — no sync, no cloud backup. Export
  reports regularly.
