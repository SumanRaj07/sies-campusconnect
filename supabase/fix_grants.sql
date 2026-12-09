-- SIES CampusConnect — grant table access to signed-in users (RLS fix)
-- Run ONCE in the Supabase SQL Editor (Project -> SQL Editor -> New query).
--
-- The problem: the RLS policies from 0003_role_aware_rls.sql exist, but
-- the "authenticated" role had NO table-level privilege at all. In
-- Postgres, a policy can only allow what the role is already granted, so
-- every query from the app was denied with
--   42501 "permission denied for table users"
--   hint: GRANT SELECT ON public.users TO authenticated
-- before RLS could even apply. That is why login kept saying
-- "Your account is deactivated" even though the profile row exists with
-- the right id and is_active = true — the app simply could not read it.
--
-- These grants open the coarse gate. The RLS policies still decide who
-- sees or changes each row (admins see all, others see their own row,
-- HOD/teachers see their department), so this does not make data public.
-- The "anon" role needs nothing: sign-in itself is handled by Auth, and
-- the lockout / login-history checks live on the phone, not in the DB.
--
-- Safe to re-run.

grant select, insert, update, delete
  on all tables in schema public
  to authenticated;

grant usage, select
  on all sequences in schema public
  to authenticated;

-- Same grants for any tables created later
alter default privileges in schema public
  grant select, insert, update, delete on tables to authenticated;

alter default privileges in schema public
  grant usage, select on sequences to authenticated;
