-- SIES CampusConnect — migration 0002: Student Learning modules
-- (Assignments, Examinations incl. online exams + marks, Feedback,
--  Events, Leave). Adds only columns to tables created in 0001; no new
-- tables, no placement / library / digital-ID objects.
--
-- Every statement is idempotent (`if not exists`) so the migration can
-- be re-run safely.

-- ------------------------------------------------------------------
-- Assignments: document attachments on the assignment itself and on
-- the submission (the submission already had file_url).
-- ------------------------------------------------------------------
alter table public.assignments
  add column if not exists attachment_name text;
alter table public.assignments
  add column if not exists attachment_path text;
alter table public.assignment_submissions
  add column if not exists file_name text;

-- ------------------------------------------------------------------
-- Examinations: passing marks, hall and question-paper upload.
-- ------------------------------------------------------------------
alter table public.examinations
  add column if not exists passing_marks numeric(6,2);
alter table public.examinations
  add column if not exists hall text;
alter table public.examinations
  add column if not exists question_paper_name text;
alter table public.examinations
  add column if not exists question_paper_path text;

-- ------------------------------------------------------------------
-- Online-exam submissions: automatic objective marks, manual
-- descriptive marks, and the human-review integrity queue. Nothing
-- here ever records a cheating verdict: `flagged_for_review` only
-- means "a teacher should look at this", and `review_status` is the
-- teacher's decision after that review.
-- ------------------------------------------------------------------
alter table public.examination_submissions
  add column if not exists auto_marks numeric(6,2);
alter table public.examination_submissions
  add column if not exists descriptive_marks numeric(6,2);
alter table public.examination_submissions
  add column if not exists flagged_for_review boolean not null default false;
alter table public.examination_submissions
  add column if not exists flag_note text;
alter table public.examination_submissions
  add column if not exists review_status text not null default 'none'
    check (review_status in ('none', 'pending', 'cleared', 'follow_up'));

-- ------------------------------------------------------------------
-- Feedback: per-form anonymity. When a form is anonymous, responses
-- store NO student identity: student_id stays null and only a
-- one-way token (hash of student + form) is kept so a student can
-- update their own response without being identified.
-- ------------------------------------------------------------------
alter table public.feedback_forms
  add column if not exists is_anonymous boolean not null default true;
alter table public.feedback_responses
  alter column student_id drop not null;
alter table public.feedback_responses
  add column if not exists anonymous_token text;

-- The original unique (form_id, question_id, student_id) constraint
-- cannot express "one identified response, or one anonymous token".
-- Replace it with two partial unique indexes.
alter table public.feedback_responses
  drop constraint if exists feedback_responses_form_id_question_id_student_id_key;
create unique index if not exists idx_feedback_resp_identified
  on public.feedback_responses (form_id, question_id, student_id)
  where student_id is not null;
create unique index if not exists idx_feedback_resp_anonymous
  on public.feedback_responses (form_id, question_id, anonymous_token)
  where anonymous_token is not null;

-- ------------------------------------------------------------------
-- Events: coordinator, publish flag and uploaded photo names.
-- ------------------------------------------------------------------
alter table public.events
  add column if not exists coordinator_user_id uuid
    references public.users(id) on delete set null;
alter table public.events
  add column if not exists is_published boolean not null default false;
alter table public.events
  add column if not exists photo_names jsonb not null default '[]'::jsonb;

-- ------------------------------------------------------------------
-- Leave: supporting-document reference and the two-stage approval
-- workflow (HOD review, then Principal approval when required).
-- ------------------------------------------------------------------
alter table public.leave_applications
  add column if not exists document_name text;
alter table public.leave_applications
  add column if not exists document_path text;
alter table public.leave_applications
  add column if not exists review_stage text not null default 'hod'
    check (review_stage in ('hod', 'principal', 'done'));
