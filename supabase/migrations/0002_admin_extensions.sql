-- SIES CampusConnect — migration 0002: admin & analytics extensions.
--
-- Adds, without changing any existing table or column:
-- * Soft-delete columns (is_deleted / deleted_at) on every mutable
--   business table. "Delete" in the UI archives the row; "Restore"
--   clears the flag. Nothing is ever hard-deleted by the app.
-- * Extended profile columns the Students / Teachers / Admissions
--   modules need (date of birth, gender, contact, address, emergency
--   contact, admission date, photo URL, guardian + academic history,
--   application number, uploaded-document list).
-- * Installment tracking on student_fees (one row per instalment).
--
-- All additions use IF NOT EXISTS so the migration is safe to re-run.
-- Existing rows get NULL (unknown) for the new profile columns and
-- is_deleted = false.

-- ------------------------------------------------------------------
-- Soft-delete columns
-- ------------------------------------------------------------------
do $$
declare
  t text;
begin
  for t in select unnest(array[
    'users','departments','courses','academic_years','semesters',
    'divisions','classrooms','teachers','students','parents',
    'student_enrollments','admissions','subjects','teacher_assignments',
    'lecture_schedules','syllabus_units','syllabus_topics',
    'syllabus_progress','attendance_sessions','attendance_records',
    'attendance_corrections','notices','notice_targets','study_materials',
    'assignments','assignment_submissions','feedback_forms',
    'feedback_questions','feedback_responses','examinations',
    'question_banks','examination_questions','examination_submissions',
    'examination_results','fee_structures','student_fees',
    'payment_records','notifications','notification_preferences',
    'events','event_registrations','event_attendance',
    'faculty_logbooks','leave_applications','app_settings','backup_logs'
  ]) loop
    execute format(
      'alter table public.%I add column if not exists is_deleted '
      'boolean not null default false', t);
    execute format(
      'alter table public.%I add column if not exists deleted_at '
      'timestamptz', t);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- Students: full profile fields
-- ------------------------------------------------------------------
alter table public.students
  add column if not exists date_of_birth date,
  add column if not exists gender text
    check (gender is null or gender in ('male','female','other')),
  add column if not exists phone text,
  add column if not exists address text,
  add column if not exists emergency_contact_name text,
  add column if not exists emergency_contact_phone text,
  add column if not exists admission_date date,
  add column if not exists photo_url text;

-- ------------------------------------------------------------------
-- Teachers: contact + photo
-- ------------------------------------------------------------------
alter table public.teachers
  add column if not exists phone text,
  add column if not exists photo_url text;

-- ------------------------------------------------------------------
-- Admissions: guardian + academic history + documents + application no.
-- ------------------------------------------------------------------
alter table public.admissions
  add column if not exists application_number text,
  add column if not exists guardian_name text,
  add column if not exists guardian_phone text,
  add column if not exists previous_school text,
  add column if not exists previous_percentage numeric(5,2),
  add column if not exists documents jsonb not null default '[]'::jsonb,
  add column if not exists photo_url text;

create unique index if not exists idx_admissions_application_number
  on public.admissions (application_number)
  where application_number is not null;

-- ------------------------------------------------------------------
-- Student fees: instalment tracking (one row per instalment).
-- ------------------------------------------------------------------
alter table public.student_fees
  add column if not exists installment_number integer not null default 1,
  add column if not exists installment_label text;

-- The (student, fee structure) uniqueness in 0001 assumed one row per
-- student per structure. With instalments there is one row per
-- instalment, so replace it with a per-instalment unique key.
do $$
begin
  if exists (
    select 1 from pg_constraint
    where conname = 'student_fees_student_id_fee_structure_id_key'
  ) then
    alter table public.student_fees
      drop constraint student_fees_student_id_fee_structure_id_key;
  end if;
end $$;

create unique index if not exists
  idx_student_fees_student_structure_installment
  on public.student_fees (student_id, fee_structure_id, installment_number);
