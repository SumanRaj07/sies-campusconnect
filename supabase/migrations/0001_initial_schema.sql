-- SIES CampusConnect — initial schema (Phase 1)
-- SIES College of Commerce and Economics, Mumbai.
--
-- 50 entities. Supabase / PostgreSQL.
-- * UUID primary keys via gen_random_uuid() (pgcrypto).
-- * created_at / updated_at timestamps on mutable tables.
-- * Foreign keys, unique constraints and indexes throughout.
-- * Row Level Security is ENABLED on every table. The policies below are
--   permissive-but-role-aware starter policies (authenticated users can
--   read; writes are allowed for authenticated users) — the admin agent
--   must tighten them per role/department before production use.
--   TODO(admin): replace the starter policies with strict per-role
--   policies (principal = all, HOD/teacher = own department,
--   student = own records, parent = own child's records).
-- * NO placement, library or digital-ID tables exist in this schema and
--   none may be added (out of scope).

create extension if not exists pgcrypto;

-- ------------------------------------------------------------------
-- Generic updated_at trigger
-- ------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ------------------------------------------------------------------
-- Identity & access
-- ------------------------------------------------------------------
create table public.roles (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  description text,
  created_at timestamptz not null default now()
);

create table public.permissions (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  description text,
  created_at timestamptz not null default now()
);

create table public.users (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  full_name text not null default '',
  role text not null check (role in
    ('principal','administrator','hod','teacher','student','parent')),
  department_id uuid,
  is_active boolean not null default true,
  last_login_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_users_role on public.users (role);
create index idx_users_department on public.users (department_id);

create table public.user_roles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  role_id uuid not null references public.roles(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, role_id)
);
create index idx_user_roles_user on public.user_roles (user_id);

-- ------------------------------------------------------------------
-- Organisation
-- ------------------------------------------------------------------
create table public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  hod_user_id uuid references public.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- users.department_id references departments, which is created after users
-- (circular dependency: departments.hod_user_id references users), so the
-- foreign key is added here, after both tables exist.
alter table public.users
  add constraint users_department_id_fkey
  foreign key (department_id) references public.departments(id) on delete set null;

create table public.courses (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  department_id uuid not null references public.departments(id) on delete cascade,
  duration_years integer not null default 3,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_courses_department on public.courses (department_id);

create table public.academic_years (
  id uuid primary key default gen_random_uuid(),
  label text not null unique,
  start_date date not null,
  end_date date not null,
  is_current boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.semesters (
  id uuid primary key default gen_random_uuid(),
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  number integer not null,
  label text not null,
  start_date date not null,
  end_date date not null,
  is_current boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (academic_year_id, number)
);
create index idx_semesters_year on public.semesters (academic_year_id);

create table public.divisions (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  course_id uuid not null references public.courses(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  capacity integer,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (course_id, academic_year_id, name)
);
create index idx_divisions_course on public.divisions (course_id);

create table public.classrooms (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  building text,
  capacity integer,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (name, building)
);

-- ------------------------------------------------------------------
-- People
-- ------------------------------------------------------------------
create table public.teachers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.users(id) on delete cascade,
  employee_id text not null unique,
  department_id uuid not null references public.departments(id) on delete cascade,
  designation text,
  qualification text,
  joining_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_teachers_department on public.teachers (department_id);

create table public.students (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.users(id) on delete cascade,
  roll_number text not null unique,
  division_id uuid not null references public.divisions(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  semester_number integer not null default 1,
  guardian_name text,
  guardian_phone text,
  admission_status text not null default 'enrolled'
    check (admission_status in ('enrolled','suspended','alumni','transferred')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_students_division on public.students (division_id);
create index idx_students_course on public.students (course_id);

create table public.parents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  relationship text not null default 'parent',
  phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, student_id)
);
create index idx_parents_student on public.parents (student_id);

create table public.student_enrollments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  semester_number integer not null,
  status text not null default 'active'
    check (status in ('active','completed','dropped')),
  enrolled_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, course_id, academic_year_id, semester_number)
);
create index idx_enrollments_student on public.student_enrollments (student_id);

-- ------------------------------------------------------------------
-- Admissions
-- ------------------------------------------------------------------
create table public.admissions (
  id uuid primary key default gen_random_uuid(),
  applicant_name text not null,
  email text not null,
  phone text,
  course_id uuid not null references public.courses(id) on delete cascade,
  status text not null default 'applied' check (status in
    ('applied','document_verification','merit_list','fee_payment',
     'enrolled','rejected','waitlisted')),
  applied_at timestamptz not null default now(),
  decided_by uuid references public.users(id) on delete set null,
  decision_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_admissions_course on public.admissions (course_id);
create index idx_admissions_status on public.admissions (status);

-- ------------------------------------------------------------------
-- Academics: subjects, assignments, timetable, syllabus
-- ------------------------------------------------------------------
create table public.subjects (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  course_id uuid not null references public.courses(id) on delete cascade,
  semester_number integer not null,
  credits integer not null default 2,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_subjects_course on public.subjects (course_id);

create table public.teacher_assignments (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  division_id uuid not null references public.divisions(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (teacher_id, subject_id, division_id, academic_year_id)
);
create index idx_teacher_assignments_teacher on public.teacher_assignments (teacher_id);

create table public.lecture_schedules (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  division_id uuid not null references public.divisions(id) on delete cascade,
  classroom_id uuid references public.classrooms(id) on delete set null,
  day_of_week integer not null check (day_of_week between 1 and 7),
  start_time time not null,
  end_time time not null,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  semester_id uuid references public.semesters(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint lecture_end_after_start check (end_time > start_time)
);
create index idx_lecture_schedules_division on public.lecture_schedules (division_id);
create index idx_lecture_schedules_teacher on public.lecture_schedules (teacher_id);

create table public.syllabus_units (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  title text not null,
  unit_number integer not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (subject_id, unit_number)
);

create table public.syllabus_topics (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.syllabus_units(id) on delete cascade,
  title text not null,
  topic_number integer not null,
  planned_hours numeric(5,2) not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (unit_id, topic_number)
);

create table public.syllabus_progress (
  id uuid primary key default gen_random_uuid(),
  topic_id uuid not null references public.syllabus_topics(id) on delete cascade,
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  division_id uuid not null references public.divisions(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending','in_progress','completed')),
  completed_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (topic_id, teacher_id, division_id)
);
create index idx_syllabus_progress_teacher on public.syllabus_progress (teacher_id);

-- ------------------------------------------------------------------
-- Attendance
-- ------------------------------------------------------------------
create table public.attendance_sessions (
  id uuid primary key default gen_random_uuid(),
  lecture_schedule_id uuid not null references public.lecture_schedules(id) on delete cascade,
  date date not null,
  status text not null default 'scheduled'
    check (status in ('scheduled','completed','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (lecture_schedule_id, date)
);
create index idx_attendance_sessions_date on public.attendance_sessions (date);

create table public.attendance_records (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.attendance_sessions(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  status text not null check (status in ('present','absent','late','excused')),
  marked_by uuid references public.users(id) on delete set null,
  marked_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (session_id, student_id)
);
create index idx_attendance_records_student on public.attendance_records (student_id);
create index idx_attendance_records_session on public.attendance_records (session_id);

create table public.attendance_corrections (
  id uuid primary key default gen_random_uuid(),
  attendance_record_id uuid not null references public.attendance_records(id) on delete cascade,
  requested_by uuid not null references public.users(id) on delete cascade,
  requested_status text not null check (requested_status in ('present','absent','late','excused')),
  reason text not null,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  reviewed_by uuid references public.users(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_attendance_corrections_record on public.attendance_corrections (attendance_record_id);

-- ------------------------------------------------------------------
-- Notices & study materials
-- ------------------------------------------------------------------
create table public.notices (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  author_user_id uuid not null references public.users(id) on delete cascade,
  category text not null default 'general',
  is_pinned boolean not null default false,
  published_at timestamptz not null default now(),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_notices_published on public.notices (published_at desc);

create table public.notice_targets (
  id uuid primary key default gen_random_uuid(),
  notice_id uuid not null references public.notices(id) on delete cascade,
  target_type text not null check (target_type in
    ('all','department','course','division','role')),
  target_id uuid,
  created_at timestamptz not null default now(),
  unique (notice_id, target_type, target_id)
);
create index idx_notice_targets_notice on public.notice_targets (notice_id);

create table public.study_materials (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  subject_id uuid references public.subjects(id) on delete set null,
  uploaded_by uuid not null references public.users(id) on delete cascade,
  file_url text,
  file_name text,
  file_size_bytes bigint,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_study_materials_subject on public.study_materials (subject_id);

-- ------------------------------------------------------------------
-- Assignments
-- ------------------------------------------------------------------
create table public.assignments (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  division_id uuid not null references public.divisions(id) on delete cascade,
  created_by uuid not null references public.users(id) on delete cascade,
  due_at timestamptz not null,
  total_marks integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_assignments_subject on public.assignments (subject_id);
create index idx_assignments_due on public.assignments (due_at);

create table public.assignment_submissions (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.assignments(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  file_url text,
  text_answer text,
  submitted_at timestamptz not null default now(),
  marks_obtained numeric(6,2),
  feedback text,
  graded_by uuid references public.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (assignment_id, student_id)
);
create index idx_assignment_submissions_assignment on public.assignment_submissions (assignment_id);

-- ------------------------------------------------------------------
-- Feedback
-- ------------------------------------------------------------------
create table public.feedback_forms (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  teacher_id uuid references public.teachers(id) on delete set null,
  subject_id uuid references public.subjects(id) on delete set null,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  is_active boolean not null default true,
  opens_at timestamptz,
  closes_at timestamptz,
  created_by uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_feedback_forms_teacher on public.feedback_forms (teacher_id);

create table public.feedback_questions (
  id uuid primary key default gen_random_uuid(),
  form_id uuid not null references public.feedback_forms(id) on delete cascade,
  question_text text not null,
  question_type text not null default 'rating'
    check (question_type in ('rating','text','choice')),
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);
create index idx_feedback_questions_form on public.feedback_questions (form_id);

create table public.feedback_responses (
  id uuid primary key default gen_random_uuid(),
  form_id uuid not null references public.feedback_forms(id) on delete cascade,
  question_id uuid not null references public.feedback_questions(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  rating_value integer check (rating_value between 1 and 5),
  text_value text,
  submitted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (form_id, question_id, student_id)
);
create index idx_feedback_responses_form on public.feedback_responses (form_id);

-- ------------------------------------------------------------------
-- Examinations (incl. online exams; marks live here)
-- ------------------------------------------------------------------
create table public.examinations (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  exam_type text not null check (exam_type in
    ('internal','semester','unit_test','online')),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  division_id uuid not null references public.divisions(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  total_marks integer not null,
  duration_minutes integer,
  scheduled_at timestamptz not null,
  created_by uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_examinations_subject on public.examinations (subject_id);

create table public.question_banks (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  title text not null,
  created_by uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.examination_questions (
  id uuid primary key default gen_random_uuid(),
  examination_id uuid references public.examinations(id) on delete cascade,
  question_bank_id uuid references public.question_banks(id) on delete cascade,
  question_text text not null,
  question_type text not null default 'mcq'
    check (question_type in ('mcq','short_answer','long_answer','true_false')),
  options jsonb,
  correct_answer text,
  marks numeric(6,2) not null default 1,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  constraint exam_question_source check
    (examination_id is not null or question_bank_id is not null)
);
create index idx_examination_questions_exam on public.examination_questions (examination_id);

create table public.examination_submissions (
  id uuid primary key default gen_random_uuid(),
  examination_id uuid not null references public.examinations(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  answers jsonb not null default '{}'::jsonb,
  submitted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (examination_id, student_id)
);
create index idx_examination_submissions_exam on public.examination_submissions (examination_id);

create table public.examination_results (
  id uuid primary key default gen_random_uuid(),
  examination_id uuid not null references public.examinations(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  marks_obtained numeric(6,2) not null,
  grade text,
  remarks text,
  published boolean not null default false,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (examination_id, student_id)
);
create index idx_examination_results_student on public.examination_results (student_id);

-- ------------------------------------------------------------------
-- Fees & payments
-- ------------------------------------------------------------------
create table public.fee_structures (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.courses(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete cascade,
  tuition_fee numeric(12,2) not null default 0,
  exam_fee numeric(12,2) not null default 0,
  other_fee numeric(12,2) not null default 0,
  total_fee numeric(12,2) not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (course_id, academic_year_id)
);

create table public.student_fees (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  fee_structure_id uuid not null references public.fee_structures(id) on delete cascade,
  amount_due numeric(12,2) not null,
  amount_paid numeric(12,2) not null default 0,
  due_date date,
  status text not null default 'pending'
    check (status in ('pending','partial','paid','overdue')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, fee_structure_id)
);
create index idx_student_fees_student on public.student_fees (student_id);

create table public.payment_records (
  id uuid primary key default gen_random_uuid(),
  student_fee_id uuid not null references public.student_fees(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  amount numeric(12,2) not null,
  payment_mode text not null check (payment_mode in
    ('online','cash','cheque','dd','upi')),
  transaction_ref text,
  receipt_number text unique,
  paid_at timestamptz not null default now(),
  recorded_by uuid references public.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index idx_payment_records_student on public.payment_records (student_id);

-- ------------------------------------------------------------------
-- Notifications, events, logbook, leave
-- ------------------------------------------------------------------
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  title text not null,
  body text not null,
  module text,
  record_id uuid,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
create index idx_notifications_user on public.notifications (user_id, created_at desc);

create table public.notification_preferences (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  module text not null,
  push_enabled boolean not null default true,
  email_enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, module)
);

create table public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  description text,
  event_type text not null default 'cultural',
  venue text,
  starts_at timestamptz not null,
  ends_at timestamptz,
  organised_by uuid references public.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index idx_events_starts on public.events (starts_at);

create table public.event_registrations (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  user_id uuid not null references public.users(id) on delete cascade,
  registered_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (event_id, user_id)
);

create table public.event_attendance (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  user_id uuid not null references public.users(id) on delete cascade,
  status text not null default 'present'
    check (status in ('present','absent')),
  marked_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (event_id, user_id)
);

create table public.faculty_logbooks (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  date date not null,
  lecture_schedule_id uuid references public.lecture_schedules(id) on delete set null,
  topic_covered text,
  remarks text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (teacher_id, date, lecture_schedule_id)
);
create index idx_logbooks_teacher_date on public.faculty_logbooks (teacher_id, date);

create table public.leave_applications (
  id uuid primary key default gen_random_uuid(),
  applicant_user_id uuid not null references public.users(id) on delete cascade,
  applicant_type text not null check (applicant_type in ('teacher','student')),
  leave_type text not null,
  start_date date not null,
  end_date date not null,
  reason text not null,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  reviewed_by uuid references public.users(id) on delete set null,
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint leave_end_after_start check (end_date >= start_date)
);
create index idx_leave_applications_applicant on public.leave_applications (applicant_user_id);

-- ------------------------------------------------------------------
-- Audit, settings, backups
-- ------------------------------------------------------------------
create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.users(id) on delete set null,
  user_role text,
  record_type text not null,
  record_id text not null,
  action text not null,
  old_value jsonb,
  new_value jsonb,
  reason text,
  approval_status text not null default 'approved'
    check (approval_status in ('approved','pending','rejected')),
  created_at timestamptz not null default now()
);
create index idx_audit_logs_record on public.audit_logs (record_type, record_id);
create index idx_audit_logs_user on public.audit_logs (user_id, created_at desc);

create table public.app_settings (
  id uuid primary key default gen_random_uuid(),
  key text not null unique,
  value jsonb not null,
  updated_by uuid references public.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.backup_logs (
  id uuid primary key default gen_random_uuid(),
  backup_type text not null check (backup_type in ('manual','scheduled')),
  status text not null check (status in ('success','failed','in_progress')),
  file_url text,
  size_bytes bigint,
  started_by uuid references public.users(id) on delete set null,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  error_message text,
  created_at timestamptz not null default now()
);

-- ------------------------------------------------------------------
-- updated_at triggers (mutable tables)
-- ------------------------------------------------------------------
do $$
declare
  t text;
begin
  for t in select unnest(array[
    'users','departments','courses','academic_years','semesters','divisions',
    'classrooms','teachers','students','parents','student_enrollments',
    'admissions','subjects','teacher_assignments','lecture_schedules',
    'syllabus_units','syllabus_topics','syllabus_progress',
    'attendance_sessions','attendance_records','attendance_corrections',
    'notices','study_materials','assignments','assignment_submissions',
    'feedback_forms','examinations','question_banks',
    'examination_submissions','examination_results','fee_structures',
    'student_fees','notification_preferences','events','faculty_logbooks',
    'leave_applications','app_settings'
  ]) loop
    execute format(
      'create trigger trg_%s_updated_at before update on public.%I '
      'for each row execute function public.set_updated_at()',
      t, t);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- Row Level Security: enabled everywhere; starter policies below.
-- TODO(admin): tighten per role/department before production.
-- ------------------------------------------------------------------
do $$
declare
  t text;
begin
  for t in select unnest(array[
    'roles','permissions','users','user_roles','departments','courses',
    'academic_years','semesters','divisions','classrooms','teachers',
    'students','parents','student_enrollments','admissions','subjects',
    'teacher_assignments','lecture_schedules','syllabus_units',
    'syllabus_topics','syllabus_progress','attendance_sessions',
    'attendance_records','attendance_corrections','notices','notice_targets',
    'study_materials','assignments','assignment_submissions',
    'feedback_forms','feedback_questions','feedback_responses',
    'examinations','question_banks','examination_questions',
    'examination_submissions','examination_results','fee_structures',
    'student_fees','payment_records','notifications',
    'notification_preferences','events','event_registrations',
    'event_attendance','faculty_logbooks','leave_applications',
    'audit_logs','app_settings','backup_logs'
  ]) loop
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy "authenticated read %I" on public.%I '
      'for select to authenticated using (true)', t, t);
    execute format(
      'create policy "authenticated write %I" on public.%I '
      'for all to authenticated using (true) with check (true)', t, t);
  end loop;
end $$;
