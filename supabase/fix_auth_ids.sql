-- SIES CampusConnect — link seeded profiles to Supabase Auth users (v4)
-- Run the WHOLE script in one go: SQL Editor -> New query -> paste
-- everything from the first line to the last line -> Run.
--
-- Why this is needed: the 6 demo Auth users created in the dashboard got
-- fresh UUIDs, but the seeded profile rows in public.users use fixed ids
-- (d0000000-...). The RLS policies in 0003_role_aware_rls.sql only let a
-- signed-in user see their own row (id = auth.uid()), so the app cannot
-- find the profile and reports "Your account is deactivated".
-- This script rewrites the profile ids (and every reference to them) to
-- the real Auth user ids, so login works. No new APK is needed.
--
-- v4: the v3 run failed with "syntax error at or near as" — one closing
-- bracket was missing from the inline list of accounts. The list is now
-- written with dollar-quoting ($u$ ... $u$) so the brackets are plain to
-- see, and the generated statements were checked before sending.
-- The mapping needs no helper tables, so nothing depends on an earlier
-- line having run. The foreign-key checks are paused for the script only
-- (session_replication_role = replica) because Postgres checks them on
-- every update, then turned back on.
--
-- The Auth ids below are from Authentication -> Users (UID column).
-- NOTE: principal was deleted and recreated, so its UID is the new one.

set session_replication_role = replica;

drop table if exists public._id_map;
drop table if exists public._auth_id_map;

do $fix$
declare
  r record;
  m text := $u$(values
    ('principal@demo.sies.edu', 'cdeea223-2304-4e14-97ac-25b4e069054a'),
    ('admin@demo.sies.edu',     '7603fdfa-fcde-4a9b-a42c-e12891993b9b'),
    ('hod@demo.sies.edu',       '1d4e63f3-ed85-4cf5-a875-7db09f4b4346'),
    ('teacher@demo.sies.edu',   '810aedae-3e09-4f65-9b4d-626a6e8ff145'),
    ('student@demo.sies.edu',   '3e1f7c3d-49ad-4ba7-8ef3-bc9aa2dd5e00'),
    ('parent@demo.sies.edu',    '37087a07-14cf-47f8-b30e-d5df573ce250'))$u$;
begin
  -- 1) Rewrite every foreign key that points at public.users(id)
  --    (teachers, students, parents, departments, notices, events, ...)
  for r in
    select conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a
      on a.attrelid = c.conrelid
     and a.attnum = any (c.conkey)
    where c.contype = 'f'
      and c.confrelid = 'public.users'::regclass
  loop
    execute format('update %s t set %I = x.auth_id::uuid from %s as x(email, auth_id) join public.users u on u.email = x.email where t.%I = u.id',
      r.tbl, r.col, m, r.col);
  end loop;

  -- 2) Rewrite the profile ids themselves
  execute format('update public.users u set id = x.auth_id::uuid from %s as x(email, auth_id) where u.email = x.email', m);
end
$fix$;

set session_replication_role = origin;

-- 3) Check: all 6 demo profiles must now carry their Auth ids
select email, id, role, is_active
from public.users
where email like '%@demo.sies.edu'
order by email;
