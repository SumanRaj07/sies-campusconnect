-- SIES CampusConnect — academic modules (Phase 2)
--
-- Additive columns ONLY for the academic modules (attendance, timetable,
-- syllabus, logbook, notes, notices). Never edits
-- 0001_initial_schema.sql. Apply with `supabase db push` (or paste into
-- the Supabase SQL editor) before running the app against a real
-- Supabase project; demo mode (local store) is schemaless, so these
-- columns are optional there and the code treats a missing value as the
-- documented default.
--
-- lecture_schedules.status: 'active' | 'cancelled' (cancel keeps the
--   row + audit trail instead of deleting it).
-- lecture_schedules.session_type: 'lecture' | 'practical' | 'lab'.
-- faculty_logbooks.status: 'pending' -> 'verified' (HOD) -> 'reviewed'
--   (Principal); reviewed_by / reviewed_at record who/when.
-- faculty_logbooks.activity_type: 'lecture' | 'practical' | 'activity'.
-- notices.attachment_*: optional PDF/image attachment metadata.
-- notices.view_count / study_materials.download_count: counters
--   incremented by the app; never shown unless a real record exists.

alter table public.lecture_schedules
  add column if not exists status text not null default 'active'
    check (status in ('active', 'cancelled')),
  add column if not exists session_type text not null default 'lecture'
    check (session_type in ('lecture', 'practical', 'lab'));

alter table public.faculty_logbooks
  add column if not exists activity_type text not null default 'lecture'
    check (activity_type in ('lecture', 'practical', 'activity')),
  add column if not exists status text not null default 'pending'
    check (status in ('pending', 'verified', 'reviewed')),
  add column if not exists reviewed_by uuid
    references public.users (id) on delete set null,
  add column if not exists reviewed_at timestamptz;

alter table public.notices
  add column if not exists attachment_name text,
  add column if not exists attachment_size_bytes bigint,
  add column if not exists attachment_url text,
  add column if not exists view_count bigint not null default 0;

alter table public.study_materials
  add column if not exists download_count bigint not null default 0;
