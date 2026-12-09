# SIES CampusConnect — Setup Guide

College management app for **SIES College of Commerce and Economics**.
Flutter (Android + Web), Supabase backend with a fully working local
**demo mode** when no Supabase project is configured.

## 1. Requirements

| Tool | Version used |
| --- | --- |
| Flutter SDK | 3.x stable (Dart 3.x) |
| Android SDK / cmdline-tools | compileSdk 36, minSdk 21 |
| JDK | 17 |
| Gradle wrapper | 9.3.1 (see `android/gradle/wrapper/gradle-wrapper.properties`) |

## 2. Get the code

```bash
unzip sies-campusconnect.zip
cd sies-campusconnect
flutter pub get
```

## 3. Run in demo mode (no setup needed)

```bash
flutter run
```

With no Supabase credentials the app runs in **demo mode**: all data is
stored locally on the device (SharedPreferences JSON store, salted
SHA-256 passwords) and a "Demo mode" banner is shown. Demo data mirrors
`supabase/seed.sql`, so the demo store and the cloud database contain the
same realistic records.

## 4. Connect Supabase (online mode)

1. Create a free project at https://supabase.com (no card needed).
2. In the Supabase SQL editor, run the migrations **in this order**:

   | Order | File | Contents |
   | --- | --- | --- |
   | 1 | `supabase/migrations/0001_initial_schema.sql` | Core tables: users, departments, students, faculty, attendance, timetable |
   | 2 | `supabase/migrations/0002_academic_modules.sql` | Academic modules |
   | 2 | `supabase/migrations/0002_admin_extensions.sql` | Admin extensions |
   | 2 | `supabase/migrations/0002_student_learning.sql` | Student-learning modules |
   | 3 | `supabase/migrations/0003_role_aware_rls.sql` | Row Level Security policies (role-aware) |

   The three `0002_*` files are independent of each other and may run in
   any order, but all three must run after `0001` and before `0003`.
3. Optionally run `supabase/seed.sql` to load the same demo records used
   in demo mode.
4. Copy your project URL and anon (publishable) key from
   **Project Settings → API**, then run with `--dart-define`:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<your-project>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```

Never commit these values. `.env.example` shows the same two keys; the
app reads them only from `--dart-define`, never from a committed file.

## 5. Demo accounts

All six accounts use the password **`Demo@1234`**. Tap a demo account on
the login screen to fill it in automatically.

| Email | Name | Role |
| --- | --- | --- |
| `principal@demo.sies.edu` | Dr. Ananya Deshmukh | Principal |
| `admin@demo.sies.edu` | Rohit Shetty | Administrator |
| `hod@demo.sies.edu` | Prof. Kavita Iyer | HOD — BCom |
| `teacher@demo.sies.edu` | Prof. Sunil Nair | Teacher — BSc IT |
| `student@demo.sies.edu` | Aarav Mehta | Student — BSc IT |
| `parent@demo.sies.edu` | Rajesh Mehta | Parent (linked to Aarav Mehta) |

## 6. Build APKs

```bash
# Debug APK (fast, for testing)
flutter build apk --debug

# Release APK (signed with the debug key — see Known limits below)
flutter build apk --release
```

APKs are written to `build/app/outputs/flutter-apk/`.

If Gradle cannot reach Maven Central / Google Maven (proxy stalls the
TLS handshake), build offline against a pre-fetched local Maven repo —
see `docs/ARCHITECTURE.md` for the offline-build notes.

## 7. Project layout

```
lib/
  main.dart            Entry point; initialises Supabase only when configured
  models/              AppRole, AppModule, data models
  services/            20 services (auth, attendance, fees, exams, …)
  features/            22 feature areas (dashboard, admissions, …)
  data/demo_seed.dart  Demo-mode seed data (mirrors supabase/seed.sql)
supabase/
  migrations/          0001, three 0002s, 0003 (apply in order)
  seed.sql             Demo records for the cloud database
test/                  80 tests, incl. role-isolation matrix
```

## 8. Roles and access (summary)

* **Principal / Administrator** — every module, full access.
* **HOD** — every module, but scoped to their own department only.
* **Teacher** — scoped to assigned classes; no admissions, faculty, or fees.
* **Student** — own records only; no admissions, students, faculty, or logbook.
* **Parent** — only their linked child(ren); no syllabus, notes, feedback,
  events, or assignments.

Full matrix: `test/role_isolation_test.dart` and `docs/TESTING.md`.

## 9. Known limits (honest)

* **Push notifications (FCM)** need a `google-services.json` in
  `android/app/` — not included. Without it, notifications are in-app only.
* **Fees / payments** are records and receipts only. No payment gateway is
  wired to a real provider; no money moves through the app.
* **Notice / note attachments** are stored on-device only in demo mode.
* **Online-exam integrity** is human review only — there is no automated
  proctoring or cheating detection.
* **RLS policies** (`0003_role_aware_rls.sql`) are parse-validated but have
  not been tested against a live Supabase project; verify them on your own
  project before relying on them in production.
* **Release APK is signed with the debug key.** For a Play Store release,
  create a real upload key and configure `android/app/build.gradle.kts`
  signing.
* Demo mode data lives on one device only — no sync, no cloud backup.
  Export reports regularly.
