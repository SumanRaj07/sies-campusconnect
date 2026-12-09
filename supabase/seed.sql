-- SIES CampusConnect — demo seed data (Phase 1)
-- SIES College of Commerce and Economics, Mumbai.
-- Mirrors lib/data/demo_seed.dart (same realistic records, same demo
-- accounts). Run after 0001_initial_schema.sql in the Supabase SQL
-- editor. Demo accounts use password Demo@1234 in the app's demo mode;
-- in Supabase mode these rows are profile records only — create the
-- matching Supabase Auth users (same emails) in the dashboard, or run
-- the app in demo mode first.
--
-- Fixed UUIDs are used so foreign keys stay stable and repeatable.

-- ------------------------------------------------------------------
-- Roles & permissions
-- ------------------------------------------------------------------
insert into public.roles (id, name, description) values
  ('a0000000-0000-0000-0000-000000000001', 'principal', 'Principal / Super Admin'),
  ('a0000000-0000-0000-0000-000000000002', 'administrator', 'Administrator'),
  ('a0000000-0000-0000-0000-000000000003', 'hod', 'Head of Department'),
  ('a0000000-0000-0000-0000-000000000004', 'teacher', 'Teacher'),
  ('a0000000-0000-0000-0000-000000000005', 'student', 'Student'),
  ('a0000000-0000-0000-0000-000000000006', 'parent', 'Parent')
on conflict (name) do nothing;

insert into public.permissions (id, name, description) values
  ('b0000000-0000-0000-0000-000000000001', 'dashboard.view', 'View dashboards'),
  ('b0000000-0000-0000-0000-000000000002', 'students.manage', 'Manage students'),
  ('b0000000-0000-0000-0000-000000000003', 'attendance.mark', 'Mark attendance'),
  ('b0000000-0000-0000-0000-000000000004', 'fees.manage', 'Manage fees and payments'),
  ('b0000000-0000-0000-0000-000000000005', 'admin.manage', 'Admin / Principal Control Center')
on conflict (name) do nothing;

-- ------------------------------------------------------------------
-- Departments (BCom, BAF, BMS, BSc IT, BMM)
-- ------------------------------------------------------------------
insert into public.departments (id, name, code) values
  ('c1000000-0000-0000-0000-000000000001', 'Bachelor of Commerce', 'BCOM'),
  ('c1000000-0000-0000-0000-000000000002', 'BCom Accounting & Finance', 'BAF'),
  ('c1000000-0000-0000-0000-000000000003', 'Bachelor of Management Studies', 'BMS'),
  ('c1000000-0000-0000-0000-000000000004', 'BSc Information Technology', 'BSCIT'),
  ('c1000000-0000-0000-0000-000000000005', 'Bachelor of Mass Media', 'BMM')
on conflict (code) do nothing;

insert into public.courses (id, name, code, department_id, duration_years) values
  ('c2000000-0000-0000-0000-000000000001', 'Bachelor of Commerce', 'BCOM', 'c1000000-0000-0000-0000-000000000001', 3),
  ('c2000000-0000-0000-0000-000000000002', 'BCom (Accounting & Finance)', 'BAF', 'c1000000-0000-0000-0000-000000000002', 3),
  ('c2000000-0000-0000-0000-000000000003', 'Bachelor of Management Studies', 'BMS', 'c1000000-0000-0000-0000-000000000003', 3),
  ('c2000000-0000-0000-0000-000000000004', 'BSc Information Technology', 'BSCIT', 'c1000000-0000-0000-0000-000000000004', 3),
  ('c2000000-0000-0000-0000-000000000005', 'Bachelor of Mass Media', 'BMM', 'c1000000-0000-0000-0000-000000000005', 3)
on conflict (code) do nothing;

insert into public.academic_years (id, label, start_date, end_date, is_current) values
  ('c3000000-0000-0000-0000-000000000001', '2026-27', '2026-06-15', '2027-05-31', true)
on conflict (label) do nothing;

insert into public.semesters (id, academic_year_id, number, label, start_date, end_date, is_current) values
  ('c4000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 3, 'Semester III', '2026-06-15', '2026-11-30', true),
  ('c4000000-0000-0000-0000-000000000002', 'c3000000-0000-0000-0000-000000000001', 4, 'Semester IV', '2026-12-01', '2027-05-31', false)
on conflict (academic_year_id, number) do nothing;

insert into public.divisions (id, name, course_id, academic_year_id, capacity) values
  ('c5000000-0000-0000-0000-000000000001', 'A', 'c2000000-0000-0000-0000-000000000004', 'c3000000-0000-0000-0000-000000000001', 60),
  ('c5000000-0000-0000-0000-000000000002', 'A', 'c2000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 120),
  ('c5000000-0000-0000-0000-000000000003', 'A', 'c2000000-0000-0000-0000-000000000003', 'c3000000-0000-0000-0000-000000000001', 60)
on conflict (course_id, academic_year_id, name) do nothing;

insert into public.classrooms (id, name, building, capacity) values
  ('c6000000-0000-0000-0000-000000000001', 'Room 101', 'Main Building', 60),
  ('c6000000-0000-0000-0000-000000000002', 'Room 102', 'Main Building', 60),
  ('c6000000-0000-0000-0000-000000000003', 'Room 201', 'Main Building', 120),
  ('c6000000-0000-0000-0000-000000000004', 'Room 301', 'Annex', 60)
on conflict (name, building) do nothing;

-- ------------------------------------------------------------------
-- Users: 6 demo accounts + 2 extra teachers + 11 extra students
-- ------------------------------------------------------------------
insert into public.users (id, email, full_name, role, department_id) values
  ('d0000000-0000-0000-0000-000000000001', 'principal@demo.sies.edu', 'Dr. Ananya Deshmukh', 'principal', null),
  ('d0000000-0000-0000-0000-000000000002', 'admin@demo.sies.edu', 'Rohit Shetty', 'administrator', null),
  ('d0000000-0000-0000-0000-000000000003', 'hod@demo.sies.edu', 'Prof. Kavita Iyer', 'hod', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000004', 'teacher@demo.sies.edu', 'Prof. Sunil Nair', 'teacher', 'c1000000-0000-0000-0000-000000000004'),
  ('d0000000-0000-0000-0000-000000000005', 'student@demo.sies.edu', 'Aarav Mehta', 'student', 'c1000000-0000-0000-0000-000000000004'),
  ('d0000000-0000-0000-0000-000000000006', 'parent@demo.sies.edu', 'Rajesh Mehta', 'parent', null),
  ('d0000000-0000-0000-0000-000000000007', 'meera.pillai@sies.edu', 'Prof. Meera Pillai', 'teacher', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000008', 'farhan.khan@sies.edu', 'Prof. Farhan Khan', 'teacher', 'c1000000-0000-0000-0000-000000000003'),
  ('d0000000-0000-0000-0000-000000000011', 'diya.sharma@student.sies.edu', 'Diya Sharma', 'student', 'c1000000-0000-0000-0000-000000000004'),
  ('d0000000-0000-0000-0000-000000000012', 'kabir.patel@student.sies.edu', 'Kabir Patel', 'student', 'c1000000-0000-0000-0000-000000000004'),
  ('d0000000-0000-0000-0000-000000000013', 'ananya.rao@student.sies.edu', 'Ananya Rao', 'student', 'c1000000-0000-0000-0000-000000000004'),
  ('d0000000-0000-0000-0000-000000000014', 'rohan.iyer@student.sies.edu', 'Rohan Iyer', 'student', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000015', 'sneha.kulkarni@student.sies.edu', 'Sneha Kulkarni', 'student', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000016', 'vikram.singh@student.sies.edu', 'Vikram Singh', 'student', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000017', 'priya.nair@student.sies.edu', 'Priya Nair', 'student', 'c1000000-0000-0000-0000-000000000001'),
  ('d0000000-0000-0000-0000-000000000018', 'arjun.desai@student.sies.edu', 'Arjun Desai', 'student', 'c1000000-0000-0000-0000-000000000003'),
  ('d0000000-0000-0000-0000-000000000019', 'ishita.verma@student.sies.edu', 'Ishita Verma', 'student', 'c1000000-0000-0000-0000-000000000003'),
  ('d0000000-0000-0000-0000-000000000020', 'neha.gupta@student.sies.edu', 'Neha Gupta', 'student', 'c1000000-0000-0000-0000-000000000003'),
  ('d0000000-0000-0000-0000-000000000021', 'aditya.joshi@student.sies.edu', 'Aditya Joshi', 'student', 'c1000000-0000-0000-0000-000000000003')
on conflict (email) do nothing;

-- HOD link for BCom
update public.departments
  set hod_user_id = 'd0000000-0000-0000-0000-000000000003'
  where id = 'c1000000-0000-0000-0000-000000000001';

insert into public.user_roles (user_id, role_id)
select u.id, r.id
from public.users u
join public.roles r on r.name = u.role
on conflict (user_id, role_id) do nothing;

-- ------------------------------------------------------------------
-- Teachers (3) and students (12)
-- ------------------------------------------------------------------
insert into public.teachers (id, user_id, employee_id, department_id, designation, qualification, joining_date) values
  ('e1000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000004', 'SIES-T-101', 'c1000000-0000-0000-0000-000000000004', 'Assistant Professor', 'M.Sc. IT', '2019-06-10'),
  ('e1000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000007', 'SIES-T-102', 'c1000000-0000-0000-0000-000000000001', 'Associate Professor', 'M.Com, Ph.D.', '2015-07-01'),
  ('e1000000-0000-0000-0000-000000000003', 'd0000000-0000-0000-0000-000000000008', 'SIES-T-103', 'c1000000-0000-0000-0000-000000000003', 'Assistant Professor', 'MBA', '2021-06-15')
on conflict (employee_id) do nothing;

insert into public.students (id, user_id, roll_number, division_id, course_id, semester_number, guardian_name, guardian_phone) values
  ('e2000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000005', 'BSCIT-2026-001', 'c5000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000004', 3, 'Rajesh Mehta', '9876500010'),
  ('e2000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000011', 'BSCIT-2026-002', 'c5000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000004', 3, 'Guardian of Diya Sharma', '9876500011'),
  ('e2000000-0000-0000-0000-000000000003', 'd0000000-0000-0000-0000-000000000012', 'BSCIT-2026-003', 'c5000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000004', 3, 'Guardian of Kabir Patel', '9876500012'),
  ('e2000000-0000-0000-0000-000000000004', 'd0000000-0000-0000-0000-000000000013', 'BSCIT-2026-004', 'c5000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000004', 3, 'Guardian of Ananya Rao', '9876500013'),
  ('e2000000-0000-0000-0000-000000000005', 'd0000000-0000-0000-0000-000000000014', 'BCOM-2026-001', 'c5000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000001', 3, 'Guardian of Rohan Iyer', '9876500014'),
  ('e2000000-0000-0000-0000-000000000006', 'd0000000-0000-0000-0000-000000000015', 'BCOM-2026-002', 'c5000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000001', 3, 'Guardian of Sneha Kulkarni', '9876500015'),
  ('e2000000-0000-0000-0000-000000000007', 'd0000000-0000-0000-0000-000000000016', 'BCOM-2026-003', 'c5000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000001', 3, 'Guardian of Vikram Singh', '9876500016'),
  ('e2000000-0000-0000-0000-000000000008', 'd0000000-0000-0000-0000-000000000017', 'BCOM-2026-004', 'c5000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000001', 3, 'Guardian of Priya Nair', '9876500017'),
  ('e2000000-0000-0000-0000-000000000009', 'd0000000-0000-0000-0000-000000000018', 'BMS-2026-001', 'c5000000-0000-0000-0000-000000000003', 'c2000000-0000-0000-0000-000000000003', 3, 'Guardian of Arjun Desai', '9876500018'),
  ('e2000000-0000-0000-0000-000000000010', 'd0000000-0000-0000-0000-000000000019', 'BMS-2026-002', 'c5000000-0000-0000-0000-000000000003', 'c2000000-0000-0000-0000-000000000003', 3, 'Guardian of Ishita Verma', '9876500019'),
  ('e2000000-0000-0000-0000-000000000011', 'd0000000-0000-0000-0000-000000000020', 'BMS-2026-003', 'c5000000-0000-0000-0000-000000000003', 'c2000000-0000-0000-0000-000000000003', 3, 'Guardian of Neha Gupta', '9876500020'),
  ('e2000000-0000-0000-0000-000000000012', 'd0000000-0000-0000-0000-000000000021', 'BMS-2026-004', 'c5000000-0000-0000-0000-000000000003', 'c2000000-0000-0000-0000-000000000003', 3, 'Guardian of Aditya Joshi', '9876500021')
on conflict (roll_number) do nothing;

-- Parent linked to the demo student (Aarav Mehta)
insert into public.parents (id, user_id, student_id, relationship, phone) values
  ('e3000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000006', 'e2000000-0000-0000-0000-000000000001', 'father', '9876500010')
on conflict (user_id, student_id) do nothing;

-- ------------------------------------------------------------------
-- Subjects and timetable
-- ------------------------------------------------------------------
insert into public.subjects (id, name, code, course_id, semester_number, credits) values
  ('f1000000-0000-0000-0000-000000000001', 'Data Structures', 'USIT301', 'c2000000-0000-0000-0000-000000000004', 3, 2),
  ('f1000000-0000-0000-0000-000000000002', 'Database Management Systems', 'USIT302', 'c2000000-0000-0000-0000-000000000004', 3, 2),
  ('f1000000-0000-0000-0000-000000000003', 'Python Programming', 'USIT303', 'c2000000-0000-0000-0000-000000000004', 3, 2),
  ('f1000000-0000-0000-0000-000000000004', 'Financial Accounting', 'UCOM301', 'c2000000-0000-0000-0000-000000000001', 3, 3),
  ('f1000000-0000-0000-0000-000000000005', 'Principles of Marketing', 'UBMS301', 'c2000000-0000-0000-0000-000000000003', 3, 3)
on conflict (code) do nothing;

insert into public.lecture_schedules (id, subject_id, teacher_id, division_id, classroom_id, day_of_week, start_time, end_time, academic_year_id, semester_id) values
  ('f2000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000001', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000001', 1, '09:00', '10:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000002', 'f1000000-0000-0000-0000-000000000002', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000001', 1, '10:00', '11:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000003', 'f1000000-0000-0000-0000-000000000003', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000002', 2, '09:00', '10:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000004', 'f1000000-0000-0000-0000-000000000004', 'e1000000-0000-0000-0000-000000000002', 'c5000000-0000-0000-0000-000000000002', 'c6000000-0000-0000-0000-000000000003', 2, '11:00', '12:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000005', 'f1000000-0000-0000-0000-000000000005', 'e1000000-0000-0000-0000-000000000003', 'c5000000-0000-0000-0000-000000000003', 'c6000000-0000-0000-0000-000000000004', 3, '09:00', '10:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000006', 'f1000000-0000-0000-0000-000000000001', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000001', 4, '09:00', '10:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000007', 'f1000000-0000-0000-0000-000000000002', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000001', 5, '10:00', '11:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001'),
  ('f2000000-0000-0000-0000-000000000008', 'f1000000-0000-0000-0000-000000000003', 'e1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c6000000-0000-0000-0000-000000000002', 6, '09:00', '10:00', 'c3000000-0000-0000-0000-000000000001', 'c4000000-0000-0000-0000-000000000001');

-- ------------------------------------------------------------------
-- Notices
-- ------------------------------------------------------------------
insert into public.notices (id, title, body, author_user_id, category, is_pinned, published_at, expires_at) values
  ('f3000000-0000-0000-0000-000000000001', 'Semester III Internal Examinations — Timetable Released',
   'The internal examination timetable for Semester III is now available. Students must report 15 minutes before the scheduled time with their college ID card.',
   'd0000000-0000-0000-0000-000000000002', 'examination', true, '2026-12-01 09:00:00+00', '2026-12-20 00:00:00+00'),
  ('f3000000-0000-0000-0000-000000000002', 'Annual Cultural Fest — Auditions Open',
   'Auditions for the annual cultural fest begin next week. Interested students should register at the student council office.',
   'd0000000-0000-0000-0000-000000000002', 'event', false, '2026-12-02 09:00:00+00', null),
  ('f3000000-0000-0000-0000-000000000003', 'Fee Payment — Second Instalment Due 15 December',
   'The second instalment of tuition fees for academic year 2026-27 is due on 15 December 2026. Pay online or at the accounts office.',
   'd0000000-0000-0000-0000-000000000002', 'fees', false, '2026-12-03 09:00:00+00', '2026-12-15 00:00:00+00');

-- ------------------------------------------------------------------
-- Admissions: one application in each workflow stage
-- ------------------------------------------------------------------
insert into public.admissions (id, applicant_name, email, phone, course_id, status, applied_at) values
  ('f4000000-0000-0000-0000-000000000001', 'Nikhil Verma', 'nikhil.verma@example.com', '9811000001', 'c2000000-0000-0000-0000-000000000004', 'applied', '2026-11-20 10:00:00+00'),
  ('f4000000-0000-0000-0000-000000000002', 'Sara Fernandes', 'sara.fernandes@example.com', '9811000002', 'c2000000-0000-0000-0000-000000000001', 'document_verification', '2026-11-18 10:00:00+00'),
  ('f4000000-0000-0000-0000-000000000003', 'Omkar Patil', 'omkar.patil@example.com', '9811000003', 'c2000000-0000-0000-0000-000000000003', 'merit_list', '2026-11-15 10:00:00+00'),
  ('f4000000-0000-0000-0000-000000000004', 'Zara Sheikh', 'zara.sheikh@example.com', '9811000004', 'c2000000-0000-0000-0000-000000000002', 'fee_payment', '2026-11-12 10:00:00+00'),
  ('f4000000-0000-0000-0000-000000000005', 'Devang Shah', 'devang.shah@example.com', '9811000005', 'c2000000-0000-0000-0000-000000000005', 'enrolled', '2026-11-10 10:00:00+00'),
  ('f4000000-0000-0000-0000-000000000006', 'Riya Nambiar', 'riya.nambiar@example.com', '9811000006', 'c2000000-0000-0000-0000-000000000004', 'rejected', '2026-11-08 10:00:00+00');

-- ------------------------------------------------------------------
-- Fee structures
-- ------------------------------------------------------------------
insert into public.fee_structures (id, course_id, academic_year_id, tuition_fee, exam_fee, other_fee, total_fee) values
  ('f5000000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-000000000004', 'c3000000-0000-0000-0000-000000000001', 28500, 1500, 2000, 32000),
  ('f5000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 18000, 1200, 1800, 21000),
  ('f5000000-0000-0000-0000-000000000003', 'c2000000-0000-0000-0000-000000000003', 'c3000000-0000-0000-0000-000000000001', 22000, 1200, 1800, 25000)
on conflict (course_id, academic_year_id) do nothing;

-- ------------------------------------------------------------------
-- Attendance: 10 lecture days x 12 students.
-- Deterministic pattern: student n is absent on day (n mod 10) + 1,
-- mirroring lib/data/demo_seed.dart so both stores agree.
-- ------------------------------------------------------------------
insert into public.attendance_sessions (id, lecture_schedule_id, date, status)
select
  gen_random_uuid(),
  'f2000000-0000-0000-0000-000000000001',
  date '2026-11-01' + (d - 1),
  'completed'
from generate_series(1, 10) as d;

insert into public.attendance_records (session_id, student_id, status, marked_by, marked_at)
select
  s.id,
  st.id,
  case when extract(day from s.date)::int = (row_number() over (partition by s.id order by st.roll_number) - 1) % 10 + 1
       then 'absent' else 'present' end,
  'd0000000-0000-0000-0000-000000000004',
  s.date + time '10:00'
from public.attendance_sessions s
cross join public.students st
on conflict (session_id, student_id) do nothing;

-- ------------------------------------------------------------------
-- App settings
-- ------------------------------------------------------------------
insert into public.app_settings (key, value) values
  ('college_name', '"SIES College of Commerce and Economics"'::jsonb),
  ('academic_year', '"2026-27"'::jsonb),
  ('attendance_threshold_pct', '75'::jsonb)
on conflict (key) do nothing;

-- ------------------------------------------------------------------
-- Student Learning modules (migration 0002) — mirrors
-- lib/data/demo_seed.dart so both stores agree.
-- ------------------------------------------------------------------
insert into public.assignments (id, title, description, subject_id, division_id, created_by, due_at, total_marks, attachment_name) values
  ('f6000000-0000-0000-0000-000000000001', 'Linked Lists — Implementation and Analysis', 'Implement singly and doubly linked lists in Python with insert, delete and search. Submit a PDF report with time-complexity analysis.', 'f1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000004', '2026-12-10 23:59:00+00', 20, 'linked-lists-brief.pdf'),
  ('f6000000-0000-0000-0000-000000000002', 'ER Diagram and Normalisation — Library Case Study', 'Draw the ER diagram for the case study and normalise the schema to 3NF. Submit diagrams and SQL DDL as one PDF.', 'f1000000-0000-0000-0000-000000000002', 'c5000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000004', '2026-12-18 23:59:00+00', 20, null)
on conflict (id) do nothing;

insert into public.assignment_submissions (id, assignment_id, student_id, file_name, text_answer, submitted_at, marks_obtained, feedback, graded_by) values
  ('f7000000-0000-0000-0000-000000000001', 'f6000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000001', 'aarav-linked-lists.pdf', 'Implemented singly and doubly linked lists with all operations and complexity analysis.', '2026-12-05 18:30:00+00', 18, 'Good implementation. The delete-from-middle analysis could be deeper.', 'd0000000-0000-0000-0000-000000000004'),
  ('f7000000-0000-0000-0000-000000000002', 'f6000000-0000-0000-0000-000000000002', 'e2000000-0000-0000-0000-000000000002', 'diya-er-diagram.pdf', 'ER diagram and normalised schema attached.', '2026-12-06 11:00:00+00', null, null, null)
on conflict (assignment_id, student_id) do nothing;

insert into public.examinations (id, title, exam_type, subject_id, division_id, academic_year_id, total_marks, passing_marks, duration_minutes, scheduled_at, hall, question_paper_name, created_by) values
  ('f8000000-0000-0000-0000-000000000001', 'Internal Examination — Data Structures', 'internal', 'f1000000-0000-0000-0000-000000000001', 'c5000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 30, 12, 60, '2026-12-12 10:00:00+00', 'Room 101', 'ds-internal-qp.pdf', 'd0000000-0000-0000-0000-000000000004'),
  ('f8000000-0000-0000-0000-000000000002', 'Online Quiz — Python Programming', 'online', 'f1000000-0000-0000-0000-000000000003', 'c5000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 10, 4, 20, '2026-12-14 11:00:00+00', 'Online', null, 'd0000000-0000-0000-0000-000000000004'),
  ('f8000000-0000-0000-0000-000000000003', 'Semester Examination — DBMS', 'semester', 'f1000000-0000-0000-0000-000000000002', 'c5000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', 75, 30, 150, '2027-01-05 10:00:00+00', 'Room 201', null, 'd0000000-0000-0000-0000-000000000004')
on conflict (id) do nothing;

insert into public.question_banks (id, subject_id, title, created_by) values
  ('f9000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000003', 'Python Programming — Unit Test Bank', 'd0000000-0000-0000-0000-000000000004')
on conflict (id) do nothing;

insert into public.examination_questions (id, examination_id, question_bank_id, question_text, question_type, options, correct_answer, marks, sort_order) values
  ('fa000000-0000-0000-0000-000000000001', 'f8000000-0000-0000-0000-000000000002', null, 'Which keyword defines a function in Python?', 'mcq', '["func", "def", "function", "define"]'::jsonb, 'def', 2, 0),
  ('fa000000-0000-0000-0000-000000000002', 'f8000000-0000-0000-0000-000000000002', null, 'Python lists are immutable.', 'true_false', '["True", "False"]'::jsonb, 'False', 2, 1),
  ('fa000000-0000-0000-0000-000000000003', 'f8000000-0000-0000-0000-000000000002', null, 'Write one line of Python that creates a list of squares of numbers 1 to 5.', 'short_answer', null, null, 6, 2),
  ('fa000000-0000-0000-0000-000000000004', null, 'f9000000-0000-0000-0000-000000000001', 'What does the len() function return for a string?', 'mcq', '["Number of characters", "Number of words", "Memory size", "Number of lines"]'::jsonb, 'Number of characters', 2, 0)
on conflict (id) do nothing;

insert into public.examination_submissions (id, examination_id, student_id, answers, auto_marks, descriptive_marks, submitted_at) values
  ('fa000000-0000-0000-0000-000000000011', 'f8000000-0000-0000-0000-000000000002', 'e2000000-0000-0000-0000-000000000001', '{"q-001": "def", "q-002": "False", "q-003": "[x*x for x in range(1, 6)]"}'::jsonb, 4, 5, '2026-12-14 11:12:00+00')
on conflict (examination_id, student_id) do nothing;

insert into public.examination_results (id, examination_id, student_id, marks_obtained, remarks, published, published_at) values
  ('fa000000-0000-0000-0000-000000000021', 'f8000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000001', 24, null, true, '2026-12-13 09:00:00+00'),
  ('fa000000-0000-0000-0000-000000000022', 'f8000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000002', 21, null, true, '2026-12-13 09:00:00+00'),
  ('fa000000-0000-0000-0000-000000000023', 'f8000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000003', 15, null, true, '2026-12-13 09:00:00+00'),
  ('fa000000-0000-0000-0000-000000000024', 'f8000000-0000-0000-0000-000000000002', 'e2000000-0000-0000-0000-000000000001', 9, 'Descriptive answer evaluated by teacher.', true, '2026-12-14 12:00:00+00')
on conflict (examination_id, student_id) do nothing;

insert into public.feedback_forms (id, title, description, teacher_id, subject_id, academic_year_id, is_active, is_anonymous, opens_at, closes_at, created_by) values
  ('fb000000-0000-0000-0000-000000000001', 'Faculty Feedback — Data Structures (Sem III)', 'Share your feedback on the teaching of Data Structures this semester. Responses are anonymous.', 'e1000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000001', 'c3000000-0000-0000-0000-000000000001', true, true, '2026-12-01 00:00:00+00', '2026-12-20 23:59:00+00', 'd0000000-0000-0000-0000-000000000003')
on conflict (id) do nothing;

insert into public.feedback_questions (id, form_id, question_text, question_type, sort_order) values
  ('fb000000-0000-0000-0000-000000000011', 'fb000000-0000-0000-0000-000000000001', 'The teacher explains concepts clearly.', 'rating', 0),
  ('fb000000-0000-0000-0000-000000000012', 'fb000000-0000-0000-0000-000000000001', 'The teacher is punctual and completes the syllabus on time.', 'rating', 1),
  ('fb000000-0000-0000-0000-000000000013', 'fb000000-0000-0000-0000-000000000001', 'The teacher encourages questions and discussion.', 'rating', 2),
  ('fb000000-0000-0000-0000-000000000014', 'fb000000-0000-0000-0000-000000000001', 'Any suggestions to improve the teaching of this subject?', 'text', 3)
on conflict (id) do nothing;

insert into public.feedback_responses (id, form_id, question_id, student_id, anonymous_token, rating_value, text_value, submitted_at) values
  ('fb000000-0000-0000-0000-000000000021', 'fb000000-0000-0000-0000-000000000001', 'fb000000-0000-0000-0000-000000000011', null, 'anon-seed-001', 5, null, '2026-12-04 10:00:00+00'),
  ('fb000000-0000-0000-0000-000000000022', 'fb000000-0000-0000-0000-000000000001', 'fb000000-0000-0000-0000-000000000012', null, 'anon-seed-001', 4, null, '2026-12-04 10:00:00+00'),
  ('fb000000-0000-0000-0000-000000000023', 'fb000000-0000-0000-0000-000000000001', 'fb000000-0000-0000-0000-000000000014', null, 'anon-seed-001', null, 'More solved examples in class would help.', '2026-12-04 10:00:00+00')
on conflict (id) do nothing;

insert into public.events (id, title, description, event_type, venue, starts_at, ends_at, organised_by, coordinator_user_id, is_published, photo_names) values
  ('fc000000-0000-0000-0000-000000000001', 'Annual Cultural Fest — SIES Utsav', 'Three days of music, dance, drama and art. Inter-college competitions and the annual day celebration.', 'cultural', 'College Auditorium', '2026-12-20 09:00:00+00', '2026-12-22 18:00:00+00', 'd0000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000007', true, '["utsav-poster.jpg"]'::jsonb),
  ('fc000000-0000-0000-0000-000000000002', 'Tech Talk — Careers in Data Science', 'Guest lecture by an industry data scientist on careers, skills and interview preparation.', 'academic', 'Seminar Hall', '2026-12-16 14:00:00+00', '2026-12-16 16:00:00+00', 'd0000000-0000-0000-0000-000000000004', 'd0000000-0000-0000-0000-000000000004', true, '[]'::jsonb)
on conflict (id) do nothing;

insert into public.event_registrations (id, event_id, user_id, registered_at) values
  ('fc000000-0000-0000-0000-000000000011', 'fc000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000005', '2026-12-03 09:00:00+00'),
  ('fc000000-0000-0000-0000-000000000012', 'fc000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000005', '2026-12-05 09:00:00+00')
on conflict (event_id, user_id) do nothing;

insert into public.event_attendance (id, event_id, user_id, status, marked_at) values
  ('fc000000-0000-0000-0000-000000000021', 'fc000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000005', 'present', '2026-12-16 14:05:00+00')
on conflict (event_id, user_id) do nothing;

insert into public.leave_applications (id, applicant_user_id, applicant_type, leave_type, start_date, end_date, reason, status, reviewed_by, reviewed_at, review_note, review_stage, document_name) values
  ('fd000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000005', 'student', 'sick', '2026-11-24', '2026-11-25', 'Fever — resting at home on doctor advice.', 'approved', 'd0000000-0000-0000-0000-000000000003', '2026-11-24 09:00:00+00', 'Approved. Medical certificate seen.', 'done', 'medical-certificate.pdf'),
  ('fd000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000004', 'teacher', 'casual', '2026-12-21', '2026-12-23', 'Family function out of station.', 'pending', null, null, null, 'hod', null)
on conflict (id) do nothing;
