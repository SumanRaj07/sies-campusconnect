# Principal Manual — SIES CampusConnect

You see everything in the college. Nothing is hidden from the Principal
role, and nothing is department-scoped for you.

## Login

* **Demo account:** `principal@demo.sies.edu` — password `Demo@1234`
  (Dr. Ananya Deshmukh).
* Tap the demo account on the login screen to fill it in automatically.
* In online mode, sign in with the Principal account created in Supabase.

## Your daily tasks

1. **Dashboard** — open the app and check the college overview: total
   students, faculty, today's attendance, pending fees, and pending leave
   requests. All counts are computed from live data.
2. **Attendance** — check department-wise attendance %. Any class below
   the expected level shows up in the low-attendance list.
3. **Leave requests** — approve or reject leave requests from faculty and
   students (Leave module).
4. **Notices** — publish college-wide notices (Notices module). Students,
   parents, and staff see them on their dashboards.
5. **Feedback** — read student and parent feedback (Feedback module) and
   act on recurring issues.
6. **Reports** — download department, attendance, and fee reports
   (Reports module) for meetings and audits.

## Where each module lives

| What you want | Module |
| --- | --- |
| College overview, counts, trends | Dashboards |
| New admissions, applications | Admissions |
| Student records, profiles | Students |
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
| Leave approvals | Leave |
| Exportable reports | Reports |

## Things to know

* You can access every module. HODs see only their own department;
  teachers see only their assigned classes — if someone reports they
  "cannot see" something, check their role and department first.
* Fee records are receipts and dues only — no money moves through the
  app and no payment gateway is connected.
* In demo mode, data lives on this device only. Export reports regularly;
  there is no cloud backup until Supabase is connected (see
  `docs/SETUP.md`).
