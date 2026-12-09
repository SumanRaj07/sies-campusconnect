# Administrator Manual — SIES CampusConnect

You run the day-to-day operations of the college: users, admissions,
students, faculty, fees, and reports. Like the Principal, you can access
every module.

## Login

* **Demo account:** `admin@demo.sies.edu` — password `Demo@1234`
  (Rohit Shetty).
* Tap the demo account on the login screen to fill it in automatically.
* In online mode, sign in with the Administrator account created in
  Supabase.

## Your daily tasks

1. **Admissions** — review new applications, verify documents, and
   confirm or reject admissions (Admissions module).
2. **Students** — add new students, update profiles, and link a parent
   account to each student (Students module). When you create a student
   with a password, they can sign in immediately; without one, only the
   profile is created.
3. **Faculty** — add faculty, assign departments and classes
   (Faculty module).
4. **Attendance** — check that teachers have marked attendance for the
   day; follow up on missing entries (Attendance module).
5. **Fees** — record fee payments, check dues, and issue receipts
   (Fees module). Fees are records only — no payment gateway is wired.
6. **Notices & Events** — publish notices and create college events
   (Notices, Events modules).
7. **Reports** — export attendance, fee, and department reports
   (Reports module).

## Where each module lives

| What you want | Module |
| --- | --- |
| College overview, counts, trends | Dashboards |
| New admissions, applications | Admissions |
| Student records, profiles, parent linking | Students |
| Faculty records, departments | Faculty |
| Daily attendance, attendance % | Attendance |
| Class timetables, conflicts | Timetable |
| Syllabus coverage % | Syllabus |
| Publish / read notices | Notices |
| Study notes | Notes |
| Student & parent feedback | Feedback |
| In-app notifications | Notifications |
| Exams, results | Examinations |
| College events | Events |
| Faculty logbook | Logbook |
| Fee collection, dues, receipts | Fees |
| Assignments | Assignments |
| Leave requests | Leave |
| Exportable reports | Reports |

## Things to know

* New accounts: use **Students → Add student** (with a password) so the
  student can sign in. Duplicate emails and short passwords are rejected.
* A parent can only see the student(s) linked to them — link parents
  when you create the student record.
* In demo mode, data lives on this device only. Export reports regularly;
  there is no cloud backup until Supabase is connected (see
  `docs/SETUP.md`).
