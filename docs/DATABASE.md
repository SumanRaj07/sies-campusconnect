# SIES CampusConnect — Database (Phase 1)

Schema: `supabase/migrations/0001_initial_schema.sql` (50 tables, RLS
enabled on all, starter policies — see the TODO in the migration for
the admin agent to tighten them). Seed: `supabase/seed.sql` (same
realistic records as `lib/data/demo_seed.dart`).

- Primary keys: `uuid` via `gen_random_uuid()` (pgcrypto).
- Mutable tables carry `created_at` / `updated_at` (trigger-maintained).
- No placement, library or digital-ID tables exist.

## ERD (Mermaid)

```mermaid
erDiagram
    users ||--o{ user_roles : has
    roles ||--o{ user_roles : has
    users ||--o{ teachers : "is a"
    users ||--o{ students : "is a"
    users ||--o{ parents : "is a"
    departments ||--o{ users : scopes
    departments ||--o{ courses : has
    departments ||--o{ teachers : employs
    courses ||--o{ divisions : has
    courses ||--o{ subjects : has
    courses ||--o{ admissions : receives
    courses ||--o{ fee_structures : prices
    academic_years ||--o{ semesters : has
    academic_years ||--o{ divisions : has
    divisions ||--o{ students : enrols
    divisions ||--o{ lecture_schedules : timetables
    students ||--o{ parents : "linked to"
    students ||--o{ student_enrollments : has
    students ||--o{ attendance_records : has
    students ||--o{ assignment_submissions : submits
    students ||--o{ examination_submissions : submits
    students ||--o{ examination_results : receives
    students ||--o{ student_fees : owes
    students ||--o{ feedback_responses : gives
    teachers ||--o{ teacher_assignments : teaches
    teachers ||--o{ lecture_schedules : delivers
    teachers ||--o{ faculty_logbooks : writes
    teachers ||--o{ feedback_forms : rated_in
    subjects ||--o{ teacher_assignments : assigned
    subjects ||--o{ syllabus_units : has
    subjects ||--o{ study_materials : has
    subjects ||--o{ assignments : has
    subjects ||--o{ examinations : examined_in
    syllabus_units ||--o{ syllabus_topics : has
    syllabus_topics ||--o{ syllabus_progress : tracked_in
    lecture_schedules ||--o{ attendance_sessions : holds
    attendance_sessions ||--o{ attendance_records : contains
    attendance_records ||--o{ attendance_corrections : corrected_by
    notices ||--o{ notice_targets : targets
    assignments ||--o{ assignment_submissions : receives
    feedback_forms ||--o{ feedback_questions : has
    feedback_forms ||--o{ feedback_responses : receives
    feedback_questions ||--o{ feedback_responses : answered_in
    examinations ||--o{ examination_questions : has
    examinations ||--o{ examination_submissions : receives
    examinations ||--o{ examination_results : produces
    question_banks ||--o{ examination_questions : supplies
    fee_structures ||--o{ student_fees : bills
    student_fees ||--o{ payment_records : paid_by
    users ||--o{ notifications : receives
    users ||--o{ notification_preferences : configures
    users ||--o{ event_registrations : registers
    users ||--o{ event_attendance : attends
    events ||--o{ event_registrations : has
    events ||--o{ event_attendance : has
    users ||--o{ leave_applications : files
    users ||--o{ audit_logs : acts_in
    users ||--o{ app_settings : updates
    users ||--o{ backup_logs : runs
    classrooms ||--o{ lecture_schedules : hosts
```

## Table list (key columns)

| Table | Key columns |
|---|---|
| users | id, email (unique), full_name, role (principal/administrator/hod/teacher/student/parent), department_id, is_active, last_login_at |
| roles | id, name (unique), description |
| permissions | id, name (unique), description |
| user_roles | user_id, role_id (unique pair) |
| departments | id, name, code (unique), hod_user_id |
| courses | id, name, code (unique), department_id, duration_years |
| academic_years | id, label (unique), start_date, end_date, is_current |
| semesters | id, academic_year_id, number, label, start/end_date, is_current |
| divisions | id, name, course_id, academic_year_id, capacity |
| classrooms | id, name, building, capacity |
| teachers | id, user_id (unique), employee_id (unique), department_id, designation, qualification, joining_date |
| students | id, user_id (unique), roll_number (unique), division_id, course_id, semester_number, guardian_name/phone, admission_status |
| parents | id, user_id, student_id (unique pair), relationship, phone |
| student_enrollments | student_id, course_id, academic_year_id, semester_number, status |
| admissions | applicant_name, email, phone, course_id, status (applied → document_verification → merit_list → fee_payment → enrolled / rejected / waitlisted), applied_at, decided_by |
| subjects | id, name, code (unique), course_id, semester_number, credits |
| teacher_assignments | teacher_id, subject_id, division_id, academic_year_id |
| lecture_schedules | subject_id, teacher_id, division_id, classroom_id, day_of_week (1–7), start_time, end_time, academic_year_id, semester_id |
| syllabus_units | subject_id, title, unit_number |
| syllabus_topics | unit_id, title, topic_number, planned_hours |
| syllabus_progress | topic_id, teacher_id, division_id, status (pending/in_progress/completed), completed_at |
| attendance_sessions | lecture_schedule_id, date, status |
| attendance_records | session_id, student_id (unique pair), status (present/absent/late/excused), marked_by, marked_at |
| attendance_corrections | attendance_record_id, requested_by, requested_status, reason, status (pending/approved/rejected), reviewed_by |
| notices | title, body, author_user_id, category, is_pinned, published_at, expires_at |
| notice_targets | notice_id, target_type (all/department/course/division/role), target_id |
| study_materials | title, description, subject_id, uploaded_by, file_url/name/size |
| assignments | title, description, subject_id, division_id, created_by, due_at, total_marks |
| assignment_submissions | assignment_id, student_id (unique pair), file_url, text_answer, submitted_at, marks_obtained, feedback, graded_by |
| feedback_forms | title, description, teacher_id, subject_id, academic_year_id, is_active, opens_at, closes_at, created_by |
| feedback_questions | form_id, question_text, question_type (rating/text/choice), sort_order |
| feedback_responses | form_id, question_id, student_id (unique triple), rating_value (1–5), text_value |
| examinations | title, exam_type (internal/semester/unit_test/online), subject_id, division_id, academic_year_id, total_marks, duration_minutes, scheduled_at, created_by |
| question_banks | subject_id, title, created_by |
| examination_questions | examination_id / question_bank_id, question_text, question_type (mcq/short_answer/long_answer/true_false), options (jsonb), correct_answer, marks |
| examination_submissions | examination_id, student_id (unique pair), answers (jsonb), submitted_at |
| examination_results | examination_id, student_id (unique pair), marks_obtained, grade, remarks, published, published_at |
| fee_structures | course_id, academic_year_id (unique pair), tuition_fee, exam_fee, other_fee, total_fee |
| student_fees | student_id, fee_structure_id (unique pair), amount_due, amount_paid, due_date, status (pending/partial/paid/overdue) |
| payment_records | student_fee_id, student_id, amount, payment_mode (online/cash/cheque/dd/upi), transaction_ref, receipt_number (unique), paid_at, recorded_by |
| notifications | user_id, title, body, module, record_id, is_read |
| notification_preferences | user_id, module (unique pair), push_enabled, email_enabled |
| events | title, description, event_type, venue, starts_at, ends_at, organised_by |
| event_registrations | event_id, user_id (unique pair), registered_at |
| event_attendance | event_id, user_id (unique pair), status, marked_at |
| faculty_logbooks | teacher_id, date, lecture_schedule_id, topic_covered, remarks |
| leave_applications | applicant_user_id, applicant_type (teacher/student), leave_type, start/end_date, reason, status (pending/approved/rejected), reviewed_by |
| audit_logs | user_id, user_role, record_type, record_id, action, old_value (jsonb), new_value (jsonb), reason, approval_status |
| app_settings | key (unique), value (jsonb), updated_by |
| backup_logs | backup_type (manual/scheduled), status, file_url, size_bytes, started_by, started/finished_at, error_message |

## Seed data (supabase/seed.sql + lib/data/demo_seed.dart)

- Departments: BCom, BAF, BMS, BSc IT, BMM. Courses to match.
- Academic year 2026-27 (current), Semesters III (current) and IV.
- Divisions: BSc IT A, BCom A, BMS A.
- Teachers: 3 (Sunil Nair — BSc IT, Meera Pillai — BCom, Farhan Khan — BMS).
- Students: 12 (4 BSc IT, 4 BCom, 4 BMS). Demo student: Aarav Mehta.
- Parent: Rajesh Mehta linked to Aarav Mehta.
- Subjects: Data Structures, DBMS, Python (BSc IT); Financial Accounting
  (BCom); Principles of Marketing (BMS).
- Timetable: 8 lecture rows, Mon–Sat.
- Notices: 3 (exams, cultural fest, fees).
- Admissions: 6 — one in each stage (applied, document_verification,
  merit_list, fee_payment, enrolled, rejected).
- Fee structures: BSc IT ₹32,000; BCom ₹21,000; BMS ₹25,000.
- Attendance: 10 lecture days × 12 students; each student absent exactly
  once (overall 90% — computed, not hardcoded).
