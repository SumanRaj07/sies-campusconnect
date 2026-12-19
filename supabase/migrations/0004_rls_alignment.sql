-- SIES CampusConnect — migration 0004: RLS alignment with the app's
-- UI permission model.
--
-- WHY: 0003_role_aware_rls.sql and the app's permission model
-- (AuthService.canWrite + the per-service ownership checks) were
-- written to two different models, so legitimate saves fail live
-- with 42501 (RLS violation). Examples: a student submitting an
-- online exam could not insert their auto-graded
-- examination_results row; HODs could not manage admissions /
-- students / faculty / fees / events in their own department;
-- nobody could insert notifications for someone else or mark their
-- own read; several tables had no UPDATE/DELETE policy at all
-- (examination_submissions evaluation, feedback re-submit,
-- assignment re-submit, leave cancel, event unregister, ...);
-- audit_logs inserts used RETURNING (.select().single() in
-- DatabaseService) but only admins could SELECT, so every audited
-- action by a non-admin failed.
--
-- TARGET MODEL (what these policies implement):
-- * Principal / Administrator: full read/write everywhere.
-- * HOD: manage own department end-to-end — admissions, students,
--   faculty + teacher assignments, fees, events, syllabus structure
--   + progress, timetable lectures, attendance marking + correction
--   review (own dept), leave review (own dept, never own leave),
--   logbook view/verify (own dept), assignments / exams / question
--   banks incl. bank questions (own dept), notices create/edit/
--   delete/pin OWN, notifications to own department + mark own
--   read, department reports (via the dept-scoped SELECTs).
-- * Teacher: mark attendance, assignments create/grade (own dept),
--   syllabus progress, notes upload (+ delete own), notices OWN,
--   exams / question banks (own dept), logbook own entries, leave
--   apply/cancel own, feedback results. No timetable / student /
--   faculty / admissions / fees management.
-- * Student: read own records + own division's timetable /
--   assignments / exams / notices; submit + re-submit assignments;
--   attempt online exams (submission + auto-result both save);
--   submit feedback incl. anonymous; leave apply/cancel own; event
--   register/unregister; mark own notifications read; download
--   notes.
-- * Parent: read linked child's records (attendance, timetable,
--   exams/results, fees, leave, assignments list, notices); mark
--   own notifications read. No other writes.
--
-- HOW TO RUN: paste the whole file into the Supabase SQL editor and
-- run it once. It is IDEMPOTENT and safe to re-run: helpers are
-- CREATE OR REPLACE, the notice_targets type change checks the
-- current type first, and every policy is dropped before it is
-- recreated.
--
-- IMPORTANT MECHANICS:
-- * DatabaseService.insert/update use RETURNING (.select().single()),
--   so the SELECT policy must also cover a row the actor just wrote
--   (this is why audit_logs and notifications have the SELECT
--   branches they do).
-- * Section 3 drops ALL existing policies on the 50 app tables
--   (every 0003 policy name, plus anything added by hand) before
--   recreating the full set, so no stale permissive policy can
--   linger and defeat the scoping (permissive policies OR together).
--   If you added custom policies by hand, they will be removed.
-- * 0003's helper functions are kept and reused as-is
--   (current_app_role, current_department_id, is_admin,
--   own_teacher_id, own_student_id, is_parent_of,
--   student_department_id, division_department_id); section 2 only
--   ADDS helpers. All helpers are SECURITY DEFINER + STABLE so
--   policy subqueries are not themselves blocked by RLS.
-- * current_department_id() returns a department for BOTH hod and
--   teacher, so HOD-only branches additionally check is_hod() and
--   staff (hod+teacher) branches check is_staff() where the
--   distinction matters (fees, admissions, people management).

-- ==================================================================
-- 1. notice_targets.target_id: uuid -> text.
--    Role targets store the role name ('student', 'parent', ...)
--    and 'all' targets store no id, so the column cannot stay uuid:
--    inserting a role target failed with a type error. Existing
--    uuid values (department/course/division targets) are preserved
--    as their text form, which is exactly what the app reads back.
--    Idempotent: only alters when the column is still uuid.
-- ==================================================================
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'notice_targets'
      and column_name = 'target_id'
      and data_type = 'uuid'
  ) then
    alter table public.notice_targets
      alter column target_id type text using target_id::text;
  end if;
end $$;

-- ==================================================================
-- 2. Additional helpers (0003 helpers are reused unchanged).
-- ==================================================================
create or replace function public.is_hod()
returns boolean
language sql
stable
security definer
as $$
  select public.current_app_role() = 'hod'
$$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
as $$
  select public.current_app_role() in ('hod', 'teacher')
$$;

create or replace function public.own_division_id()
returns uuid
language sql
stable
security definer
as $$
  select division_id from public.students where id = public.own_student_id()
$$;

create or replace function public.course_department_id(p_course_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select department_id from public.courses where id = p_course_id
$$;

create or replace function public.subject_department_id(p_subject_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select c.department_id
  from public.subjects s
  join public.courses c on c.id = s.course_id
  where s.id = p_subject_id
$$;

-- Is this user "in" the given department, by any route the app
-- uses? users.department_id is only set for hod/teacher; students
-- belong via their course, parents via their child's course. Used
-- for notification recipients and leave applicants (whose
-- users.department_id is NULL when they are students).
create or replace function public.user_in_department(p_user_id uuid, p_department_id uuid)
returns boolean
language sql
stable
security definer
as $$
  select p_department_id is not null and (
    exists (
      select 1 from public.users u
      where u.id = p_user_id and u.department_id = p_department_id
    )
    or exists (
      select 1 from public.teachers t
      where t.user_id = p_user_id and t.department_id = p_department_id
    )
    or exists (
      select 1 from public.students s
      join public.courses c on c.id = s.course_id
      where s.user_id = p_user_id and c.department_id = p_department_id
    )
    or exists (
      select 1 from public.parents p
      join public.students s on s.id = p.student_id
      join public.courses c on c.id = s.course_id
      where p.user_id = p_user_id and c.department_id = p_department_id
    )
  )
$$;

create or replace function public.is_parent_of_division(p_division_id uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.students s
    where s.division_id = p_division_id and public.is_parent_of(s.id)
  )
$$;

create or replace function public.is_parent_of_course(p_course_id uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.students s
    where s.course_id = p_course_id and public.is_parent_of(s.id)
  )
$$;

create or replace function public.notice_author_id(p_notice_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select author_user_id from public.notices where id = p_notice_id
$$;

create or replace function public.feedback_form_creator_id(p_form_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select created_by from public.feedback_forms where id = p_form_id
$$;

-- Department a feedback form belongs to: via its subject, else via
-- the teacher it is about. NULL when neither is set (general form).
create or replace function public.feedback_form_department_id(p_form_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select coalesce(
    public.subject_department_id(f.subject_id),
    (select t.department_id from public.teachers t where t.id = f.teacher_id)
  )
  from public.feedback_forms f
  where f.id = p_form_id
$$;

-- True when the caller organised or coordinates the event (event
-- deletion must clear other people's registrations/attendance).
create or replace function public.manages_event(p_event_id uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.events e
    where e.id = p_event_id
      and (e.organised_by = auth.uid() or e.coordinator_user_id = auth.uid())
  )
$$;

-- ==================================================================
-- 3. Drop every existing policy on the 50 app tables (all of 0003's
--    names and anything else), and make sure RLS stays enabled.
--    The full policy set is recreated below, table by table.
-- ==================================================================
do $$
declare
  p record;
  t text;
begin
  for p in
    select policyname, tablename
    from pg_policies
    where schemaname = 'public'
      and tablename in (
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
      )
  loop
    execute format('drop policy if exists %I on public.%I', p.policyname, p.tablename);
  end loop;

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
  end loop;
end $$;

-- ==================================================================
-- 4. Admin-only tables + audit log.
-- ==================================================================
-- roles: reference data, readable by all (dropdowns); admin writes.
create policy "roles select" on public.roles
  for select to authenticated using (true);
create policy "roles write admin" on public.roles
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "permissions admin" on public.permissions
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "user_roles select" on public.user_roles
  for select to authenticated
  using (public.is_admin() or user_id = auth.uid());
create policy "user_roles write admin" on public.user_roles
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "app_settings admin" on public.app_settings
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "backup_logs admin" on public.backup_logs
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- audit_logs: everyone inserts their OWN log rows (user_id must be
-- the caller — no forging entries as someone else); SELECT is admin
-- or own rows. The own-rows SELECT branch is required, not a
-- courtesy: DatabaseService.insert uses RETURNING, and Postgres
-- only returns rows the SELECT policy allows, so without it every
-- audited action by a non-admin failed. Audit rows are immutable
-- for non-admins (no update/delete policy below admin).
create policy "audit_logs select" on public.audit_logs
  for select to authenticated
  using (public.is_admin() or user_id = auth.uid());
create policy "audit_logs insert own" on public.audit_logs
  for insert to authenticated
  with check (user_id = auth.uid());
create policy "audit_logs update admin" on public.audit_logs
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "audit_logs delete admin" on public.audit_logs
  for delete to authenticated
  using (public.is_admin());

-- ==================================================================
-- 5. users + teachers.
--    SELECT is open to every authenticated user: the app resolves
--    names/roles from these tables on almost every screen
--    (notice authors, event participants, leave applicants,
--    notification recipients, ...). TRADEOFF, accepted: any
--    signed-in user can read the staff/student directory (name,
--    email, role, department, designation). Writes stay scoped.
-- ==================================================================
create policy "users select" on public.users
  for select to authenticated using (true);
-- HOD creates accounts for own department: teacher rows carry the
-- department; student rows are inserted with department_id NULL
-- (the department comes from the students row created right after,
-- which IS department-scoped), so the student branch cannot be
-- department-checked here — the app only reaches it from the HOD's
-- own-department student/admission flows.
create policy "users insert" on public.users
  for insert to authenticated
  with check (
    public.is_admin()
    or (
      public.is_hod()
      and (
        (role = 'teacher' and department_id = public.current_department_id())
        or (role = 'student' and department_id is null)
      )
    )
  );
-- Self-update (last_login_at, profile fields — the app restricts
-- which fields it sends; RLS cannot restrict columns, accepted
-- tradeoff), HOD updating people in own department (name/email
-- patches from the student/teacher editors, activate/deactivate),
-- admin anywhere.
create policy "users update" on public.users
  for update to authenticated
  using (
    public.is_admin()
    or id = auth.uid()
    or (public.is_hod() and public.user_in_department(id, public.current_department_id()))
  )
  with check (
    public.is_admin()
    or id = auth.uid()
    or (public.is_hod() and public.user_in_department(id, public.current_department_id()))
  );
create policy "users delete admin" on public.users
  for delete to authenticated
  using (public.is_admin());

create policy "teachers select" on public.teachers
  for select to authenticated using (true);
create policy "teachers insert" on public.teachers
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_hod() and department_id = public.current_department_id())
  );
-- HOD manages own-department faculty; a teacher may update their
-- own row (profile fields; app restricts what it sends).
create policy "teachers update" on public.teachers
  for update to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or (public.is_hod() and department_id = public.current_department_id())
  )
  with check (
    public.is_admin()
    or user_id = auth.uid()
    or (public.is_hod() and department_id = public.current_department_id())
  );
create policy "teachers delete" on public.teachers
  for delete to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and department_id = public.current_department_id())
  );

-- ==================================================================
-- 6. Shared reference data: read-all for authenticated users
--    (dropdowns, timetable, notice board). Structure writes:
--    departments/courses/divisions/academic years/semesters are
--    admin-only; subjects and classrooms are admin + HOD
--    (classrooms have no department, so any HOD may add one —
--    the timetable flow creates a classroom inline).
-- ==================================================================
create policy "departments select" on public.departments
  for select to authenticated using (true);
create policy "departments write admin" on public.departments
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "courses select" on public.courses
  for select to authenticated using (true);
create policy "courses write admin" on public.courses
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "academic_years select" on public.academic_years
  for select to authenticated using (true);
create policy "academic_years write admin" on public.academic_years
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "semesters select" on public.semesters
  for select to authenticated using (true);
create policy "semesters write admin" on public.semesters
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "divisions select" on public.divisions
  for select to authenticated using (true);
create policy "divisions write admin" on public.divisions
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy "classrooms select" on public.classrooms
  for select to authenticated using (true);
create policy "classrooms write" on public.classrooms
  for all to authenticated
  using (public.is_admin() or public.is_hod())
  with check (public.is_admin() or public.is_hod());

create policy "subjects select" on public.subjects
  for select to authenticated using (true);
create policy "subjects write" on public.subjects
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  );

-- ==================================================================
-- 7. Students, parents, enrollments, admissions.
--    HOD manages own department; teachers read own-department
--    students (attendance/grading lists) but never write them.
-- ==================================================================
create policy "students select" on public.students
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.course_department_id(course_id) = public.current_department_id())
    or user_id = auth.uid()
    or public.is_parent_of(id)
  );
create policy "students write" on public.students
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  );

create policy "parents select" on public.parents
  for select to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or student_id = public.own_student_id()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  );
create policy "parents write" on public.parents
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  );

create policy "student_enrollments select" on public.student_enrollments
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.student_department_id(student_id) = public.current_department_id())
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "student_enrollments write" on public.student_enrollments
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  );

-- Admissions: HOD runs own department's pipeline end-to-end
-- (create, verify, decide, enrol — enrolment also inserts the
-- users/students rows covered in sections 5 and 7).
create policy "admissions select" on public.admissions
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  );
create policy "admissions write" on public.admissions
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  );

-- ==================================================================
-- 8. Teacher assignments + timetable.
--    Assignments: HOD assigns own-department faculty; the teacher
--    reads their own. Lectures: readable by all (student/parent
--    timetable); only admin/HOD write (teachers do not manage the
--    timetable).
-- ==================================================================
create policy "teacher_assignments select" on public.teacher_assignments
  for select to authenticated
  using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (
      public.is_staff()
      and exists (
        select 1 from public.teachers t
        where t.id = teacher_assignments.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  );
create policy "teacher_assignments write" on public.teacher_assignments
  for all to authenticated
  using (
    public.is_admin()
    or (
      public.is_hod()
      and exists (
        select 1 from public.teachers t
        where t.id = teacher_assignments.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  )
  with check (
    public.is_admin()
    or (
      public.is_hod()
      and exists (
        select 1 from public.teachers t
        where t.id = teacher_assignments.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  );

create policy "lecture_schedules select" on public.lecture_schedules
  for select to authenticated using (true);
create policy "lecture_schedules write" on public.lecture_schedules
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.division_department_id(division_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.division_department_id(division_id) = public.current_department_id())
  );

-- ==================================================================
-- 9. Syllabus structure + progress.
--    Units/topics: read-all, HOD (own dept) writes the structure.
--    Progress: teacher writes own rows; HOD writes any
--    own-department row (not only rows where they are the teacher).
-- ==================================================================
create policy "syllabus_units select" on public.syllabus_units
  for select to authenticated using (true);
create policy "syllabus_units write" on public.syllabus_units
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.subject_department_id(subject_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.subject_department_id(subject_id) = public.current_department_id())
  );

create policy "syllabus_topics select" on public.syllabus_topics
  for select to authenticated using (true);
create policy "syllabus_topics write" on public.syllabus_topics
  for all to authenticated
  using (
    public.is_admin()
    or (
      public.is_hod()
      and exists (
        select 1 from public.syllabus_units u
        where u.id = syllabus_topics.unit_id
          and public.subject_department_id(u.subject_id) = public.current_department_id()
      )
    )
  )
  with check (
    public.is_admin()
    or (
      public.is_hod()
      and exists (
        select 1 from public.syllabus_units u
        where u.id = syllabus_topics.unit_id
          and public.subject_department_id(u.subject_id) = public.current_department_id()
      )
    )
  );

create policy "syllabus_progress select" on public.syllabus_progress
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
    or teacher_id = public.own_teacher_id()
    or division_id = public.own_division_id()
    or public.is_parent_of_division(division_id)
  );
create policy "syllabus_progress write" on public.syllabus_progress
  for all to authenticated
  using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (public.is_hod() and public.division_department_id(division_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (public.is_hod() and public.division_department_id(division_id) = public.current_department_id())
  );

-- ==================================================================
-- 10. Attendance sessions, records, corrections.
--     Staff (hod/teacher) of the department mark attendance — the
--     app restricts a teacher to their own lectures; RLS scopes to
--     the department. Corrections: staff or the student request;
--     HOD of the department reviews (which also updates the
--     underlying record — covered by the records write policy);
--     delete is admin-only.
-- ==================================================================
create policy "attendance_sessions select" on public.attendance_sessions
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and (
          (public.is_staff() and public.division_department_id(l.division_id) = public.current_department_id())
          or l.division_id = public.own_division_id()
          or public.is_parent_of_division(l.division_id)
        )
    )
  );
create policy "attendance_sessions write" on public.attendance_sessions
  for all to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and public.is_staff()
        and public.division_department_id(l.division_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and public.is_staff()
        and public.division_department_id(l.division_id) = public.current_department_id()
    )
  );

create policy "attendance_records select" on public.attendance_records
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.student_department_id(student_id) = public.current_department_id())
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "attendance_records write" on public.attendance_records
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.student_department_id(student_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.student_department_id(student_id) = public.current_department_id())
  );

create policy "attendance_corrections select" on public.attendance_corrections
  for select to authenticated
  using (
    public.is_admin()
    or requested_by = auth.uid()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and (
          (public.is_staff() and public.student_department_id(r.student_id) = public.current_department_id())
          or r.student_id = public.own_student_id()
          or public.is_parent_of(r.student_id)
        )
    )
  );
create policy "attendance_corrections insert" on public.attendance_corrections
  for insert to authenticated
  with check (public.is_admin() or requested_by = auth.uid());
create policy "attendance_corrections update" on public.attendance_corrections
  for update to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and public.is_hod()
        and public.student_department_id(r.student_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and public.is_hod()
        and public.student_department_id(r.student_id) = public.current_department_id()
    )
  );
create policy "attendance_corrections delete admin" on public.attendance_corrections
  for delete to authenticated
  using (public.is_admin());

-- ==================================================================
-- 11. Notices + targets.
--     Read-all (the app filters by target audience client-side;
--     parents/students see notices addressed to them).
--     Staff create their own; edit/delete/pin is author-or-admin
--     (an HOD cannot edit a teacher's notice — matches the app's
--     _requireCanManageNotice). Targets follow the parent notice.
--     recordView: the view-count increment stays author/admin-only,
--     so a non-author reading a notice will NOT increment
--     view_count live. Deliberate: opening UPDATE to every reader
--     would let any user rewrite any notice (RLS cannot restrict
--     columns). The app already treats recordView as best-effort
--     and swallows the failure, and it must not queue the update
--     for offline retry.
-- ==================================================================
create policy "notices select" on public.notices
  for select to authenticated using (true);
create policy "notices insert" on public.notices
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_staff() and author_user_id = auth.uid())
  );
create policy "notices update" on public.notices
  for update to authenticated
  using (public.is_admin() or author_user_id = auth.uid())
  with check (public.is_admin() or author_user_id = auth.uid());
create policy "notices delete" on public.notices
  for delete to authenticated
  using (public.is_admin() or author_user_id = auth.uid());

create policy "notice_targets select" on public.notice_targets
  for select to authenticated using (true);
create policy "notice_targets write" on public.notice_targets
  for all to authenticated
  using (
    public.is_admin()
    or public.notice_author_id(notice_id) = auth.uid()
  )
  with check (
    public.is_admin()
    or public.notice_author_id(notice_id) = auth.uid()
  );

-- ==================================================================
-- 12. Study materials (notes).
--     Read-all; staff upload as themselves; delete is uploader,
--     HOD of the subject's department, or admin.
--     UPDATE is open to every authenticated user, deliberately:
--     students must increment download_count when they download,
--     and RLS cannot restrict an UPDATE to that one column.
--     TRADEOFF, accepted: a signed-in user could technically edit
--     another uploader's note metadata via the API; the app only
--     ever sends download_count for non-uploaders. (A column-level
--     GRANT or an RPC would close this; out of scope here.)
-- ==================================================================
create policy "study_materials select" on public.study_materials
  for select to authenticated using (true);
create policy "study_materials insert" on public.study_materials
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_staff() and uploaded_by = auth.uid())
  );
create policy "study_materials update" on public.study_materials
  for update to authenticated
  using (true) with check (true);
create policy "study_materials delete" on public.study_materials
  for delete to authenticated
  using (
    public.is_admin()
    or uploaded_by = auth.uid()
    or (
      public.is_hod()
      and subject_id is not null
      and public.subject_department_id(subject_id) = public.current_department_id()
    )
  );

-- ==================================================================
-- 13. Assignments + submissions.
--     Staff of the department create/grade; students read their
--     division's assignments, submit and RE-submit their own
--     (update own); parents read the child's division list and the
--     child's submissions. Deleting an assignment first deletes
--     its submissions, so staff-of-department may delete those too.
-- ==================================================================
create policy "assignments select" on public.assignments
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
    or division_id = public.own_division_id()
    or public.is_parent_of_division(division_id)
  );
create policy "assignments write" on public.assignments
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
  );

create policy "assignment_submissions select" on public.assignment_submissions
  for select to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.is_staff()
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  );
create policy "assignment_submissions insert" on public.assignment_submissions
  for insert to authenticated
  with check (public.is_admin() or student_id = public.own_student_id());
-- Update serves two flows: student re-submits own work, staff of
-- the department grade it.
create policy "assignment_submissions update" on public.assignment_submissions
  for update to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.is_staff()
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or student_id = public.own_student_id()
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.is_staff()
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  );
create policy "assignment_submissions delete" on public.assignment_submissions
  for delete to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.is_staff()
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  );

-- ==================================================================
-- 14. Feedback forms, questions, responses.
--     Forms/questions read-all (students must see forms to answer);
--     staff create forms as themselves; edit/delete is creator,
--     HOD of the form's department, or admin. Questions follow the
--     form. Deleting a form first deletes its responses/questions,
--     hence the matching delete branches below.
--     Responses: identified rows belong to the student; ANONYMOUS
--     rows have student_id NULL and only a one-way token, so the
--     database cannot tell whose they are. Students must still
--     read them back (to find and update their prior answers by
--     token) and staff must read them for results, so anonymous
--     rows are selectable by students + staff and updatable by
--     students. TRADEOFF, accepted: identity is never stored, so
--     nothing identifies the author; a malicious student could
--     tamper with anonymous rows via the API (the app only ever
--     touches the row matching its own token).
-- ==================================================================
create policy "feedback_forms select" on public.feedback_forms
  for select to authenticated using (true);
create policy "feedback_forms insert" on public.feedback_forms
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_staff() and created_by = auth.uid())
  );
create policy "feedback_forms update" on public.feedback_forms
  for update to authenticated
  using (
    public.is_admin()
    or created_by = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or created_by = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(id) = public.current_department_id())
  );
create policy "feedback_forms delete" on public.feedback_forms
  for delete to authenticated
  using (
    public.is_admin()
    or created_by = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(id) = public.current_department_id())
  );

create policy "feedback_questions select" on public.feedback_questions
  for select to authenticated using (true);
create policy "feedback_questions write" on public.feedback_questions
  for all to authenticated
  using (
    public.is_admin()
    or public.feedback_form_creator_id(form_id) = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(form_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or public.feedback_form_creator_id(form_id) = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(form_id) = public.current_department_id())
  );

create policy "feedback_responses select" on public.feedback_responses
  for select to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or (student_id is null and public.current_app_role() in ('student', 'hod', 'teacher'))
    or exists (
      select 1 from public.feedback_forms f
      where f.id = feedback_responses.form_id
        and (
          f.teacher_id = public.own_teacher_id()
          or f.created_by = auth.uid()
          or (public.is_hod() and public.feedback_form_department_id(f.id) = public.current_department_id())
        )
    )
  );
create policy "feedback_responses insert" on public.feedback_responses
  for insert to authenticated
  with check (
    public.is_admin()
    or student_id = public.own_student_id()
    or (student_id is null and public.current_app_role() = 'student')
  );
create policy "feedback_responses update" on public.feedback_responses
  for update to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or (student_id is null and public.current_app_role() = 'student')
    or exists (
      select 1 from public.feedback_forms f
      where f.id = feedback_responses.form_id
        and (
          f.teacher_id = public.own_teacher_id()
          or f.created_by = auth.uid()
          or (public.is_hod() and public.feedback_form_department_id(f.id) = public.current_department_id())
        )
    )
  )
  with check (
    public.is_admin()
    or student_id = public.own_student_id()
    or (student_id is null and public.current_app_role() = 'student')
    or exists (
      select 1 from public.feedback_forms f
      where f.id = feedback_responses.form_id
        and (
          f.teacher_id = public.own_teacher_id()
          or f.created_by = auth.uid()
          or (public.is_hod() and public.feedback_form_department_id(f.id) = public.current_department_id())
        )
    )
  );
create policy "feedback_responses delete" on public.feedback_responses
  for delete to authenticated
  using (
    public.is_admin()
    or public.feedback_form_creator_id(form_id) = auth.uid()
    or (public.is_hod() and public.feedback_form_department_id(form_id) = public.current_department_id())
  );

-- ==================================================================
-- 15. Examinations, question banks, questions, submissions,
--     results.
--     Staff of the department write exams/banks/questions — bank
--     questions have examination_id NULL, so their department comes
--     via question_bank_id -> subject -> course. Students read
--     questions for their own division's exams (online attempt),
--     insert their submission AND their auto-graded result row;
--     staff then evaluate/flag the submission and update/publish
--     the result. Deleting an exam first deletes its questions,
--     submissions and results, hence staff delete branches.
-- ==================================================================
create policy "examinations select" on public.examinations
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
    or division_id = public.own_division_id()
    or public.is_parent_of_division(division_id)
  );
create policy "examinations write" on public.examinations
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.division_department_id(division_id) = public.current_department_id())
  );

create policy "question_banks select" on public.question_banks
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.subject_department_id(subject_id) = public.current_department_id())
  );
create policy "question_banks write" on public.question_banks
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.subject_department_id(subject_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.subject_department_id(subject_id) = public.current_department_id())
  );

create policy "examination_questions select" on public.examination_questions
  for select to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and (
          (public.is_staff() and public.division_department_id(e.division_id) = public.current_department_id())
          or e.division_id = public.own_division_id()
        )
    )
    or exists (
      select 1 from public.question_banks b
      where b.id = examination_questions.question_bank_id
        and public.is_staff()
        and public.subject_department_id(b.subject_id) = public.current_department_id()
    )
  );
create policy "examination_questions write" on public.examination_questions
  for all to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
    or exists (
      select 1 from public.question_banks b
      where b.id = examination_questions.question_bank_id
        and public.is_staff()
        and public.subject_department_id(b.subject_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
    or exists (
      select 1 from public.question_banks b
      where b.id = examination_questions.question_bank_id
        and public.is_staff()
        and public.subject_department_id(b.subject_id) = public.current_department_id()
    )
  );

create policy "examination_submissions select" on public.examination_submissions
  for select to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
    or exists (
      select 1 from public.examinations e
      where e.id = examination_submissions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_submissions insert" on public.examination_submissions
  for insert to authenticated
  with check (public.is_admin() or student_id = public.own_student_id());
-- Staff evaluate descriptive answers / flag for review. Students
-- get no update (one attempt; the app rejects a second submit).
create policy "examination_submissions update" on public.examination_submissions
  for update to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_submissions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_submissions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_submissions delete" on public.examination_submissions
  for delete to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_submissions.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );

create policy "examination_results select" on public.examination_results
  for select to authenticated
  using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
-- Insert: staff enter marks; a student inserts their OWN
-- auto-graded result when submitting an online exam.
create policy "examination_results insert" on public.examination_results
  for insert to authenticated
  with check (
    public.is_admin()
    or student_id = public.own_student_id()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_results update" on public.examination_results
  for update to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_results delete" on public.examination_results
  for delete to authenticated
  using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.is_staff()
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );

-- ==================================================================
-- 16. Fees. HOD manages own department's fee structures, student
--     fees and payment records (teachers have no fees access);
--     students/parents read their own / child's.
-- ==================================================================
create policy "fee_structures select" on public.fee_structures
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
    or course_id = (select course_id from public.students where id = public.own_student_id())
    or public.is_parent_of_course(course_id)
  );
create policy "fee_structures write" on public.fee_structures
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.course_department_id(course_id) = public.current_department_id())
  );

create policy "student_fees select" on public.student_fees
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "student_fees write" on public.student_fees
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  );

create policy "payment_records select" on public.payment_records
  for select to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "payment_records write" on public.payment_records
  for all to authenticated
  using (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  )
  with check (
    public.is_admin()
    or (public.is_hod() and public.student_department_id(student_id) = public.current_department_id())
  );

-- ==================================================================
-- 17. Notifications + preferences.
--     Staff send to people in their own department (attendance
--     alerts to student + parent, fee reminders, timetable-change
--     alerts — recipients resolve to a department via
--     user_in_department); admin sends anywhere. The recipient
--     reads and marks their own read. The staff SELECT branch
--     (own-department recipients) exists because insert uses
--     RETURNING: without it the sender could not read back the row
--     they just created and the insert would fail. It also means
--     staff can see notifications addressed to their department —
--     accepted, there is no sender column to scope by instead.
-- ==================================================================
create policy "notifications select" on public.notifications
  for select to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or (public.is_staff() and public.user_in_department(user_id, public.current_department_id()))
  );
create policy "notifications insert" on public.notifications
  for insert to authenticated
  with check (
    public.is_admin()
    or user_id = auth.uid()
    or (public.is_staff() and public.user_in_department(user_id, public.current_department_id()))
  );
create policy "notifications update" on public.notifications
  for update to authenticated
  using (public.is_admin() or user_id = auth.uid())
  with check (public.is_admin() or user_id = auth.uid());
create policy "notifications delete" on public.notifications
  for delete to authenticated
  using (public.is_admin() or user_id = auth.uid());

create policy "notification_preferences own" on public.notification_preferences
  for all to authenticated
  using (public.is_admin() or user_id = auth.uid())
  with check (public.is_admin() or user_id = auth.uid());

-- ==================================================================
-- 18. Events, registrations, event attendance.
--     Events read-all; staff create as organiser; edit is
--     organiser/coordinator/admin; delete organiser/admin.
--     Registrations: student/teacher register + unregister own;
--     staff read all registrations/attendance for counts (events
--     carry no department, so counts cannot be dept-scoped).
--     Deleting an event first deletes everyone's registrations
--     and attendance, hence the manages_event delete branches;
--     unregistering also deletes the user's own attendance row.
-- ==================================================================
create policy "events select" on public.events
  for select to authenticated using (true);
create policy "events insert" on public.events
  for insert to authenticated
  with check (
    public.is_admin()
    or (public.is_staff() and organised_by = auth.uid())
  );
create policy "events update" on public.events
  for update to authenticated
  using (
    public.is_admin()
    or organised_by = auth.uid()
    or coordinator_user_id = auth.uid()
  )
  with check (
    public.is_admin()
    or organised_by = auth.uid()
    or coordinator_user_id = auth.uid()
  );
create policy "events delete" on public.events
  for delete to authenticated
  using (public.is_admin() or organised_by = auth.uid());

create policy "event_registrations select" on public.event_registrations
  for select to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or public.is_staff()
  );
create policy "event_registrations insert" on public.event_registrations
  for insert to authenticated
  with check (public.is_admin() or user_id = auth.uid());
create policy "event_registrations update" on public.event_registrations
  for update to authenticated
  using (public.is_admin() or user_id = auth.uid())
  with check (public.is_admin() or user_id = auth.uid());
create policy "event_registrations delete" on public.event_registrations
  for delete to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or public.manages_event(event_id)
  );

create policy "event_attendance select" on public.event_attendance
  for select to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or public.is_staff()
  );
create policy "event_attendance insert" on public.event_attendance
  for insert to authenticated
  with check (public.is_admin() or public.is_staff());
create policy "event_attendance update" on public.event_attendance
  for update to authenticated
  using (public.is_admin() or public.is_staff())
  with check (public.is_admin() or public.is_staff());
create policy "event_attendance delete" on public.event_attendance
  for delete to authenticated
  using (
    public.is_admin()
    or user_id = auth.uid()
    or public.manages_event(event_id)
  );

-- ==================================================================
-- 19. Faculty logbooks. Teacher writes own entries; HOD views and
--     verifies (updates) own-department entries; admin all.
-- ==================================================================
create policy "faculty_logbooks select" on public.faculty_logbooks
  for select to authenticated
  using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (
      public.is_hod()
      and exists (
        select 1 from public.teachers t
        where t.id = faculty_logbooks.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  );
create policy "faculty_logbooks insert" on public.faculty_logbooks
  for insert to authenticated
  with check (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
  );
create policy "faculty_logbooks update" on public.faculty_logbooks
  for update to authenticated
  using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (
      public.is_hod()
      and exists (
        select 1 from public.teachers t
        where t.id = faculty_logbooks.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  )
  with check (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or (
      public.is_hod()
      and exists (
        select 1 from public.teachers t
        where t.id = faculty_logbooks.teacher_id
          and t.department_id = public.current_department_id()
      )
    )
  );
create policy "faculty_logbooks delete" on public.faculty_logbooks
  for delete to authenticated
  using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
  );

-- ==================================================================
-- 20. Leave applications.
--     Student/teacher/HOD apply and cancel their own while
--     pending. HOD reviews applicants in own department —
--     applicants are resolved via user_in_department, so a student
--     applicant (users.department_id NULL) still matches through
--     students -> course -> department. An HOD can NEVER review
--     their own leave (applicant_user_id <> auth.uid() on the HOD
--     branch; it goes to admin/principal). Parents read the
--     child's applications. The two-stage workflow (HOD, then
--     principal for long faculty leave) is the app's review_stage
--     column; the principal acts via is_admin().
-- ==================================================================
create policy "leave_applications select" on public.leave_applications
  for select to authenticated
  using (
    public.is_admin()
    or applicant_user_id = auth.uid()
    or (
      public.is_hod()
      and public.user_in_department(applicant_user_id, public.current_department_id())
    )
    or exists (
      select 1 from public.students s
      where s.user_id = leave_applications.applicant_user_id
        and public.is_parent_of(s.id)
    )
  );
create policy "leave_applications insert" on public.leave_applications
  for insert to authenticated
  with check (public.is_admin() or applicant_user_id = auth.uid());
create policy "leave_applications update" on public.leave_applications
  for update to authenticated
  using (
    public.is_admin()
    or (applicant_user_id = auth.uid() and status = 'pending')
    or (
      public.is_hod()
      and applicant_user_id <> auth.uid()
      and public.user_in_department(applicant_user_id, public.current_department_id())
    )
  )
  with check (
    public.is_admin()
    or (applicant_user_id = auth.uid() and status = 'pending')
    or (
      public.is_hod()
      and applicant_user_id <> auth.uid()
      and public.user_in_department(applicant_user_id, public.current_department_id())
    )
  );
create policy "leave_applications delete" on public.leave_applications
  for delete to authenticated
  using (
    public.is_admin()
    or (applicant_user_id = auth.uid() and status = 'pending')
  );

-- End of 0004. Re-running this file is safe: section 1 checks the
-- column type, section 2 replaces helpers, section 3 drops all
-- policies on the app tables before sections 4-20 recreate them.
