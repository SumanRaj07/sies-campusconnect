-- SIES CampusConnect — migration 0003: role-aware Row Level Security.
--
-- Replaces the permissive starter policies from 0001 (any authenticated
-- user could read/write every table) with role-aware policies:
-- * Principal / Administrator: full access everywhere.
-- * HOD / Teacher: department-scoped reads (and writes only where the
--   role owns the action: attendance, logbook, syllabus progress,
--   grading, leave review).
-- * Student: own records only (own row, own fees/results/submissions,
--   own division's timetable/assignments/examinations).
-- * Parent: only their linked child's records.
-- * Everyone authenticated can read the shared reference data
--   (departments, courses, academic years, subjects, notices, events,
--   timetable) that the app needs for dropdowns and listings.
--
-- Helpers are SECURITY DEFINER so policy checks can read the `users`
-- table without being blocked by the `users` policy itself.
-- Nothing here changes any table or column. All policies are
-- permissive (OR-ed): a row is visible when ANY applicable policy
-- allows it, and denied otherwise.
--
-- NOTE: apply only after the app's Supabase Auth users exist in the
-- public.users table with matching ids (see AuthService). In demo mode
-- this file is not used.

-- ------------------------------------------------------------------
-- Helpers
-- ------------------------------------------------------------------
create or replace function public.current_app_role()
returns text
language sql
stable
security definer
as $$
  select role from public.users where id = auth.uid()
$$;

create or replace function public.current_department_id()
returns uuid
language sql
stable
security definer
as $$
  -- Only HOD / Teacher are department-scoped. For every other role
  -- this returns NULL, so a `= public.current_department_id()`
  -- comparison in a policy can never match a student, parent,
  -- principal or administrator (admins are covered by is_admin()).
  select department_id from public.users
  where id = auth.uid() and role in ('hod', 'teacher')
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
as $$
  select public.current_app_role() in ('principal', 'administrator')
$$;

create or replace function public.own_teacher_id()
returns uuid
language sql
stable
security definer
as $$
  select id from public.teachers where user_id = auth.uid()
$$;

create or replace function public.own_student_id()
returns uuid
language sql
stable
security definer
as $$
  select id from public.students where user_id = auth.uid()
$$;

create or replace function public.is_parent_of(p_student_id uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.parents
    where user_id = auth.uid() and student_id = p_student_id
  )
$$;

create or replace function public.student_department_id(p_student_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select c.department_id
  from public.students s
  join public.courses c on c.id = s.course_id
  where s.id = p_student_id
$$;

create or replace function public.division_department_id(p_division_id uuid)
returns uuid
language sql
stable
security definer
as $$
  select c.department_id
  from public.divisions d
  join public.courses c on c.id = d.course_id
  where d.id = p_division_id
$$;

-- ------------------------------------------------------------------
-- Drop the starter policies on all 50 tables.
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
    execute format('drop policy if exists "authenticated read %I" on public.%I', t, t);
    execute format('drop policy if exists "authenticated write %I" on public.%I', t, t);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- Admin-only tables: roles, permissions, user_roles, app_settings,
-- backup_logs, audit_logs (audit select is admin-only; inserts are
-- allowed for every authenticated user so the app can log changes).
-- ------------------------------------------------------------------
create policy "admin all roles" on public.roles
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all permissions" on public.permissions
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all user_roles" on public.user_roles
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all app_settings" on public.app_settings
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all backup_logs" on public.backup_logs
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin select audit_logs" on public.audit_logs
  for select to authenticated using (public.is_admin());
create policy "anyone insert audit_logs" on public.audit_logs
  for insert to authenticated with check (true);

-- ------------------------------------------------------------------
-- users: admins see all; anyone sees their own row; HOD/teacher see
-- users in their own department; writes are admin-only.
-- ------------------------------------------------------------------
create policy "users select scoped" on public.users
  for select to authenticated using (
    public.is_admin()
    or id = auth.uid()
    or department_id = public.current_department_id()
  );
create policy "admin write users" on public.users
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- Shared reference data: readable by every authenticated user
-- (dropdowns, timetables, notice board); writes are admin-only.
-- ------------------------------------------------------------------
do $$
declare
  t text;
begin
  for t in select unnest(array[
    'departments','courses','academic_years','semesters','divisions',
    'classrooms','subjects','syllabus_units','syllabus_topics',
    'notices','notice_targets','events'
  ]) loop
    execute format(
      'create policy "read %I" on public.%I for select to authenticated using (true)',
      t, t);
    execute format(
      'create policy "admin write %I" on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())',
      t, t);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- teachers: admins all; HOD own department; teacher own row.
-- ------------------------------------------------------------------
create policy "teachers select scoped" on public.teachers
  for select to authenticated using (
    public.is_admin()
    or department_id = public.current_department_id()
    or user_id = auth.uid()
  );
create policy "admin write teachers" on public.teachers
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- students: admins all; HOD/teacher own department (via course);
-- student own row; parent own child.
-- ------------------------------------------------------------------
create policy "students select scoped" on public.students
  for select to authenticated using (
    public.is_admin()
    or public.student_department_id(id) = public.current_department_id()
    or user_id = auth.uid()
    or public.is_parent_of(id)
  );
create policy "admin write students" on public.students
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- parents + student_enrollments: admins all; the student / the parent.
-- ------------------------------------------------------------------
create policy "parents select scoped" on public.parents
  for select to authenticated using (
    public.is_admin()
    or user_id = auth.uid()
    or student_id = public.own_student_id()
  );
create policy "admin write parents" on public.parents
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "enrollments select scoped" on public.student_enrollments
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "admin write enrollments" on public.student_enrollments
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- admissions: admins all; HOD reads their department's applications.
-- ------------------------------------------------------------------
create policy "admissions select scoped" on public.admissions
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.courses c
      where c.id = admissions.course_id
        and c.department_id = public.current_department_id()
    )
  );
create policy "admin write admissions" on public.admissions
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- teacher_assignments: admins all; HOD own department; teacher own.
-- ------------------------------------------------------------------
create policy "teacher_assignments select scoped" on public.teacher_assignments
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.teachers t
      where t.id = teacher_assignments.teacher_id
        and t.department_id = public.current_department_id()
    )
    or teacher_id = public.own_teacher_id()
  );
create policy "admin write teacher_assignments" on public.teacher_assignments
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- lecture_schedules: readable by all; HOD may manage their
-- department's slots; other writes are admin-only.
-- ------------------------------------------------------------------
create policy "lecture_schedules select all" on public.lecture_schedules
  for select to authenticated using (true);
create policy "lecture_schedules write scoped" on public.lecture_schedules
  for all to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  ) with check (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  );

-- ------------------------------------------------------------------
-- syllabus_progress: admins all; HOD own department; teacher own
-- rows; student own division. Teachers update their own progress.
-- ------------------------------------------------------------------
create policy "syllabus_progress select scoped" on public.syllabus_progress
  for select to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
    or teacher_id = public.own_teacher_id()
    or division_id = (
      select division_id from public.students
      where id = public.own_student_id()
    )
  );
create policy "syllabus_progress write scoped" on public.syllabus_progress
  for all to authenticated using (
    public.is_admin() or teacher_id = public.own_teacher_id()
  ) with check (
    public.is_admin() or teacher_id = public.own_teacher_id()
  );

-- ------------------------------------------------------------------
-- Attendance sessions + records: admins all; HOD/teacher own
-- department; student own records; parent own child. Teachers in the
-- department may write (marking attendance).
-- ------------------------------------------------------------------
create policy "attendance_sessions select scoped" on public.attendance_sessions
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and public.division_department_id(l.division_id) = public.current_department_id()
    )
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and l.division_id = (
          select division_id from public.students
          where id = public.own_student_id()
        )
    )
  );
create policy "attendance_sessions write scoped" on public.attendance_sessions
  for all to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and public.division_department_id(l.division_id) = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.lecture_schedules l
      where l.id = attendance_sessions.lecture_schedule_id
        and public.division_department_id(l.division_id) = public.current_department_id()
    )
  );

create policy "attendance_records select scoped" on public.attendance_records
  for select to authenticated using (
    public.is_admin()
    or public.student_department_id(student_id) = public.current_department_id()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "attendance_records write scoped" on public.attendance_records
  for all to authenticated using (
    public.is_admin()
    or public.student_department_id(student_id) = public.current_department_id()
  ) with check (
    public.is_admin()
    or public.student_department_id(student_id) = public.current_department_id()
  );

-- ------------------------------------------------------------------
-- attendance_corrections: admins all; HOD/teacher own department;
-- student own requests. Students may insert their own requests.
-- ------------------------------------------------------------------
create policy "attendance_corrections select scoped" on public.attendance_corrections
  for select to authenticated using (
    public.is_admin()
    or requested_by = auth.uid()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and public.student_department_id(r.student_id) = public.current_department_id()
    )
  );
create policy "attendance_corrections insert own" on public.attendance_corrections
  for insert to authenticated with check (
    public.is_admin() or requested_by = auth.uid()
  );
create policy "attendance_corrections update scoped" on public.attendance_corrections
  for update to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and public.student_department_id(r.student_id) = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.attendance_records r
      where r.id = attendance_corrections.attendance_record_id
        and public.student_department_id(r.student_id) = public.current_department_id()
    )
  );

-- ------------------------------------------------------------------
-- study_materials: readable by all; teachers upload their own,
-- admins manage all.
-- ------------------------------------------------------------------
create policy "study_materials select all" on public.study_materials
  for select to authenticated using (true);
create policy "study_materials write scoped" on public.study_materials
  for all to authenticated using (
    public.is_admin() or uploaded_by = auth.uid()
  ) with check (
    public.is_admin() or uploaded_by = auth.uid()
  );

-- ------------------------------------------------------------------
-- assignments: admins all; HOD/teacher own department; student own
-- division. Teachers in the department may write.
-- ------------------------------------------------------------------
create policy "assignments select scoped" on public.assignments
  for select to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
    or division_id = (
      select division_id from public.students
      where id = public.own_student_id()
    )
  );
create policy "assignments write scoped" on public.assignments
  for all to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  ) with check (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  );

-- ------------------------------------------------------------------
-- assignment_submissions: admins all; teacher of the division;
-- student own. Students insert their own; teachers grade.
-- ------------------------------------------------------------------
create policy "assignment_submissions select scoped" on public.assignment_submissions
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  );
create policy "assignment_submissions insert own" on public.assignment_submissions
  for insert to authenticated with check (
    public.is_admin() or student_id = public.own_student_id()
  );
create policy "assignment_submissions update scoped" on public.assignment_submissions
  for update to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.assignments a
      where a.id = assignment_submissions.assignment_id
        and public.division_department_id(a.division_id) = public.current_department_id()
    )
  );

-- ------------------------------------------------------------------
-- feedback forms + questions: readable by all; writes admin-only.
-- feedback responses: admins all; the form's teacher; the student.
-- Students insert their own responses.
-- ------------------------------------------------------------------
create policy "feedback_forms select all" on public.feedback_forms
  for select to authenticated using (true);
create policy "admin write feedback_forms" on public.feedback_forms
  for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "feedback_questions select all" on public.feedback_questions
  for select to authenticated using (true);
create policy "admin write feedback_questions" on public.feedback_questions
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "feedback_responses select scoped" on public.feedback_responses
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or exists (
      select 1 from public.feedback_forms f
      where f.id = feedback_responses.form_id
        and f.teacher_id = public.own_teacher_id()
    )
  );
create policy "feedback_responses insert own" on public.feedback_responses
  for insert to authenticated with check (
    public.is_admin() or student_id = public.own_student_id()
  );

-- ------------------------------------------------------------------
-- examinations + question banks + examination questions: admins all;
-- HOD/teacher own department; student own division. Department
-- teachers may write.
-- ------------------------------------------------------------------
create policy "examinations select scoped" on public.examinations
  for select to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
    or division_id = (
      select division_id from public.students
      where id = public.own_student_id()
    )
    or exists (
      select 1 from public.students s
      where s.division_id = examinations.division_id
        and public.is_parent_of(s.id)
    )
  );
create policy "examinations write scoped" on public.examinations
  for all to authenticated using (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  ) with check (
    public.is_admin()
    or public.division_department_id(division_id) = public.current_department_id()
  );

create policy "question_banks select scoped" on public.question_banks
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.subjects s
      join public.courses c on c.id = s.course_id
      where s.id = question_banks.subject_id
        and c.department_id = public.current_department_id()
    )
  );
create policy "question_banks write scoped" on public.question_banks
  for all to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.subjects s
      join public.courses c on c.id = s.course_id
      where s.id = question_banks.subject_id
        and c.department_id = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.subjects s
      join public.courses c on c.id = s.course_id
      where s.id = question_banks.subject_id
        and c.department_id = public.current_department_id()
    )
  );

create policy "examination_questions select scoped" on public.examination_questions
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and e.division_id = (
          select division_id from public.students
          where id = public.own_student_id()
        )
    )
  );
create policy "examination_questions write scoped" on public.examination_questions
  for all to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_questions.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );

-- ------------------------------------------------------------------
-- examination_submissions: admins all; teacher of the division;
-- student own. Students insert their own.
-- ------------------------------------------------------------------
create policy "examination_submissions select scoped" on public.examination_submissions
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_submissions.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_submissions insert own" on public.examination_submissions
  for insert to authenticated with check (
    public.is_admin() or student_id = public.own_student_id()
  );

-- ------------------------------------------------------------------
-- examination_results: admins all; teacher of the division; student
-- own; parent own child. Teachers in the department may write.
-- ------------------------------------------------------------------
create policy "examination_results select scoped" on public.examination_results
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );
create policy "examination_results write scoped" on public.examination_results
  for all to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.examinations e
      where e.id = examination_results.examination_id
        and public.division_department_id(e.division_id) = public.current_department_id()
    )
  );

-- ------------------------------------------------------------------
-- fee_structures: admins all; staff of the department; student own
-- course; parent own child. Writes admin-only.
-- ------------------------------------------------------------------
create policy "fee_structures select scoped" on public.fee_structures
  for select to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.courses c
      where c.id = fee_structures.course_id
        and c.department_id = public.current_department_id()
    )
    or course_id = (
      select course_id from public.students
      where id = public.own_student_id()
    )
    or exists (
      select 1 from public.students s
      where s.course_id = fee_structures.course_id
        and public.is_parent_of(s.id)
    )
  );
create policy "admin write fee_structures" on public.fee_structures
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- student_fees + payment_records: admins all; student own; parent
-- own child. Writes admin-only (payments are recorded by staff).
-- ------------------------------------------------------------------
create policy "student_fees select scoped" on public.student_fees
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "admin write student_fees" on public.student_fees
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "payment_records select scoped" on public.payment_records
  for select to authenticated using (
    public.is_admin()
    or student_id = public.own_student_id()
    or public.is_parent_of(student_id)
  );
create policy "admin write payment_records" on public.payment_records
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- notifications: admins all; each user sees only their own.
-- Writes are admin-only (the app sends on behalf of staff).
-- ------------------------------------------------------------------
create policy "notifications select scoped" on public.notifications
  for select to authenticated using (
    public.is_admin() or user_id = auth.uid()
  );
create policy "admin write notifications" on public.notifications
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- notification_preferences: each user manages only their own rows.
-- ------------------------------------------------------------------
create policy "notification_preferences own" on public.notification_preferences
  for all to authenticated using (
    public.is_admin() or user_id = auth.uid()
  ) with check (
    public.is_admin() or user_id = auth.uid()
  );

-- ------------------------------------------------------------------
-- event_registrations / event_attendance: admins all; own rows.
-- Users insert their own registrations.
-- ------------------------------------------------------------------
create policy "event_registrations select scoped" on public.event_registrations
  for select to authenticated using (
    public.is_admin() or user_id = auth.uid()
  );
create policy "event_registrations insert own" on public.event_registrations
  for insert to authenticated with check (
    public.is_admin() or user_id = auth.uid()
  );
create policy "admin delete event_registrations" on public.event_registrations
  for delete to authenticated using (public.is_admin());

create policy "event_attendance select scoped" on public.event_attendance
  for select to authenticated using (
    public.is_admin() or user_id = auth.uid()
  );
create policy "admin write event_attendance" on public.event_attendance
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ------------------------------------------------------------------
-- faculty_logbooks: admins all; HOD own department; teacher own.
-- Teachers write their own entries.
-- ------------------------------------------------------------------
create policy "faculty_logbooks select scoped" on public.faculty_logbooks
  for select to authenticated using (
    public.is_admin()
    or teacher_id = public.own_teacher_id()
    or exists (
      select 1 from public.teachers t
      where t.id = faculty_logbooks.teacher_id
        and t.department_id = public.current_department_id()
    )
  );
create policy "faculty_logbooks write scoped" on public.faculty_logbooks
  for all to authenticated using (
    public.is_admin() or teacher_id = public.own_teacher_id()
  ) with check (
    public.is_admin() or teacher_id = public.own_teacher_id()
  );

-- ------------------------------------------------------------------
-- leave_applications: admins all; HOD sees their department's
-- applicants; the applicant sees their own. Applicants insert their
-- own; admins/HOD update (review).
-- ------------------------------------------------------------------
create policy "leave_applications select scoped" on public.leave_applications
  for select to authenticated using (
    public.is_admin()
    or applicant_user_id = auth.uid()
    or exists (
      select 1 from public.users u
      where u.id = leave_applications.applicant_user_id
        and public.current_app_role() = 'hod' and u.department_id = public.current_department_id()
    )
  );
create policy "leave_applications insert own" on public.leave_applications
  for insert to authenticated with check (
    public.is_admin() or applicant_user_id = auth.uid()
  );
create policy "leave_applications update scoped" on public.leave_applications
  for update to authenticated using (
    public.is_admin()
    or exists (
      select 1 from public.users u
      where u.id = leave_applications.applicant_user_id
        and public.current_app_role() = 'hod' and u.department_id = public.current_department_id()
    )
  ) with check (
    public.is_admin()
    or exists (
      select 1 from public.users u
      where u.id = leave_applications.applicant_user_id
        and public.current_app_role() = 'hod' and u.department_id = public.current_department_id()
    )
  );
