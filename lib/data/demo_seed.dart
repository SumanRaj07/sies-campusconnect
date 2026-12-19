/// Demo-mode seed data for SIES College of Commerce and Economics.
///
/// Used ONLY when Supabase is not configured (see [SupabaseConfig]).
/// Mirrors supabase/seed.sql so the demo store and the cloud database
/// contain the same realistic records. Dashboard counts are computed from
/// these records — never hardcoded.
///
/// Demo accounts (password `Demo@1234` for every account) are seeded by
/// [AuthService] with salted SHA-256 hashes; only the hash is ever stored.
library;

/// The single demo password, shared by all six demo accounts.
/// Demo-only: never use for a real account.
const String demoPassword = 'Demo@1234';

/// Fixed seed timestamp so demo data is deterministic.
final DateTime _seedAt = DateTime.utc(2026, 12, 1, 9, 0);

class DemoSeed {
  DemoSeed._();

  static const String demoStudentId = 'student-demo-001';
  static const String demoStudentUserId = 'user-student-demo';
  static const String demoParentUserId = 'user-parent-demo';

  static List<Map<String, dynamic>> users() => [
    {
      'id': 'user-principal-demo',
      'email': 'principal@demo.sies.edu',
      'full_name': 'Dr. Ananya Deshmukh',
      'role': 'principal',
      'department_id': null,
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'user-admin-demo',
      'email': 'admin@demo.sies.edu',
      'full_name': 'Rohit Shetty',
      'role': 'administrator',
      'department_id': null,
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'user-hod-demo',
      'email': 'hod@demo.sies.edu',
      'full_name': 'Prof. Kavita Iyer',
      'role': 'hod',
      'department_id': 'dept-bcom',
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'user-teacher-demo',
      'email': 'teacher@demo.sies.edu',
      'full_name': 'Prof. Sunil Nair',
      'role': 'teacher',
      'department_id': 'dept-bscit',
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': demoStudentUserId,
      'email': 'student@demo.sies.edu',
      'full_name': 'Aarav Mehta',
      'role': 'student',
      'department_id': 'dept-bscit',
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': demoParentUserId,
      'email': 'parent@demo.sies.edu',
      'full_name': 'Rajesh Mehta',
      'role': 'parent',
      'department_id': null,
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    // Extra teachers backing the 3-teacher seed.
    {
      'id': 'user-teacher-2',
      'email': 'meera.pillai@sies.edu',
      'full_name': 'Prof. Meera Pillai',
      'role': 'teacher',
      'department_id': 'dept-bcom',
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'user-teacher-3',
      'email': 'farhan.khan@sies.edu',
      'full_name': 'Prof. Farhan Khan',
      'role': 'teacher',
      'department_id': 'dept-bms',
      'is_active': true,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> departments() => [
    {
      'id': 'dept-bcom',
      'name': 'Bachelor of Commerce',
      'code': 'BCOM',
      'hod_user_id': 'user-hod-demo',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'dept-baf',
      'name': 'BCom Accounting & Finance',
      'code': 'BAF',
      'hod_user_id': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'dept-bms',
      'name': 'Bachelor of Management Studies',
      'code': 'BMS',
      'hod_user_id': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'dept-bscit',
      'name': 'BSc Information Technology',
      'code': 'BSCIT',
      'hod_user_id': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'dept-bmm',
      'name': 'Bachelor of Mass Media',
      'code': 'BMM',
      'hod_user_id': null,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> courses() => [
    {
      'id': 'course-bcom',
      'name': 'Bachelor of Commerce',
      'code': 'BCOM',
      'department_id': 'dept-bcom',
      'duration_years': 3,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'course-baf',
      'name': 'BCom (Accounting & Finance)',
      'code': 'BAF',
      'department_id': 'dept-baf',
      'duration_years': 3,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'course-bms',
      'name': 'Bachelor of Management Studies',
      'code': 'BMS',
      'department_id': 'dept-bms',
      'duration_years': 3,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'course-bscit',
      'name': 'BSc Information Technology',
      'code': 'BSCIT',
      'department_id': 'dept-bscit',
      'duration_years': 3,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'course-bmm',
      'name': 'Bachelor of Mass Media',
      'code': 'BMM',
      'department_id': 'dept-bmm',
      'duration_years': 3,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> academicYears() => [
    {
      'id': 'ay-2026-27',
      'label': '2026-27',
      'start_date': '2026-06-15T00:00:00.000Z',
      'end_date': '2027-05-31T00:00:00.000Z',
      'is_current': true,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> semesters() => [
    {
      'id': 'sem-3',
      'academic_year_id': 'ay-2026-27',
      'number': 3,
      'label': 'Semester III',
      'start_date': '2026-06-15T00:00:00.000Z',
      'end_date': '2026-11-30T00:00:00.000Z',
      'is_current': true,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'sem-4',
      'academic_year_id': 'ay-2026-27',
      'number': 4,
      'label': 'Semester IV',
      'start_date': '2026-12-01T00:00:00.000Z',
      'end_date': '2027-05-31T00:00:00.000Z',
      'is_current': false,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> divisions() => [
    {
      'id': 'div-bscit-a',
      'name': 'A',
      'course_id': 'course-bscit',
      'academic_year_id': 'ay-2026-27',
      'capacity': 60,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'div-bcom-a',
      'name': 'A',
      'course_id': 'course-bcom',
      'academic_year_id': 'ay-2026-27',
      'capacity': 120,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'div-bms-a',
      'name': 'A',
      'course_id': 'course-bms',
      'academic_year_id': 'ay-2026-27',
      'capacity': 60,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> teachers() => [
    {
      'id': 'teacher-demo-001',
      'user_id': 'user-teacher-demo',
      'employee_id': 'SIES-T-101',
      'department_id': 'dept-bscit',
      'designation': 'Assistant Professor',
      'qualification': 'M.Sc. IT',
      'joining_date': '2019-06-10T00:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'teacher-demo-002',
      'user_id': 'user-teacher-2',
      'employee_id': 'SIES-T-102',
      'department_id': 'dept-bcom',
      'designation': 'Associate Professor',
      'qualification': 'M.Com, Ph.D.',
      'joining_date': '2015-07-01T00:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'teacher-demo-003',
      'user_id': 'user-teacher-3',
      'employee_id': 'SIES-T-103',
      'department_id': 'dept-bms',
      'designation': 'Assistant Professor',
      'qualification': 'MBA',
      'joining_date': '2021-06-15T00:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> students() {
    final names = [
      ('Aarav Mehta', 'BSCIT-2026-001', 'user-student-demo'),
      ('Diya Sharma', 'BSCIT-2026-002', 'user-student-002'),
      ('Kabir Patel', 'BSCIT-2026-003', 'user-student-003'),
      ('Ananya Rao', 'BSCIT-2026-004', 'user-student-004'),
      ('Rohan Iyer', 'BCOM-2026-001', 'user-student-005'),
      ('Sneha Kulkarni', 'BCOM-2026-002', 'user-student-006'),
      ('Vikram Singh', 'BCOM-2026-003', 'user-student-007'),
      ('Priya Nair', 'BCOM-2026-004', 'user-student-008'),
      ('Arjun Desai', 'BMS-2026-001', 'user-student-009'),
      ('Ishita Verma', 'BMS-2026-002', 'user-student-010'),
      ('Neha Gupta', 'BMS-2026-003', 'user-student-011'),
      ('Aditya Joshi', 'BMS-2026-004', 'user-student-012'),
    ];
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < names.length; i++) {
      final (name, roll, userId) = names[i];
      final isBscIt = roll.startsWith('BSCIT');
      final isBcom = roll.startsWith('BCOM');
      rows.add({
        'id': i == 0
            ? demoStudentId
            : 'student-demo-${(i + 1).toString().padLeft(3, '0')}',
        'user_id': userId,
        'roll_number': roll,
        'division_id': isBscIt
            ? 'div-bscit-a'
            : isBcom
            ? 'div-bcom-a'
            : 'div-bms-a',
        'course_id': isBscIt
            ? 'course-bscit'
            : isBcom
            ? 'course-bcom'
            : 'course-bms',
        'semester_number': 3,
        'guardian_name': 'Guardian of $name',
        'guardian_phone': '98765000${(10 + i).toString().padLeft(2, '0')}',
        'admission_status': 'enrolled',
        'created_at': _seedAt.toIso8601String(),
      });
    }
    return rows;
  }

  /// Extra user rows for the 11 non-demo students (name + email only).
  /// Department must match the student's course (same as supabase/seed.sql):
  /// BSc IT students -> dept-bscit, BCom -> dept-bcom, BMS -> dept-bms.
  static List<Map<String, dynamic>> extraStudentUsers() {
    final names = [
      (
        'Diya Sharma',
        'diya.sharma@student.sies.edu',
        'user-student-002',
        'dept-bscit',
      ),
      (
        'Kabir Patel',
        'kabir.patel@student.sies.edu',
        'user-student-003',
        'dept-bscit',
      ),
      (
        'Ananya Rao',
        'ananya.rao@student.sies.edu',
        'user-student-004',
        'dept-bscit',
      ),
      (
        'Rohan Iyer',
        'rohan.iyer@student.sies.edu',
        'user-student-005',
        'dept-bcom',
      ),
      (
        'Sneha Kulkarni',
        'sneha.kulkarni@student.sies.edu',
        'user-student-006',
        'dept-bcom',
      ),
      (
        'Vikram Singh',
        'vikram.singh@student.sies.edu',
        'user-student-007',
        'dept-bcom',
      ),
      (
        'Priya Nair',
        'priya.nair@student.sies.edu',
        'user-student-008',
        'dept-bcom',
      ),
      (
        'Arjun Desai',
        'arjun.desai@student.sies.edu',
        'user-student-009',
        'dept-bms',
      ),
      (
        'Ishita Verma',
        'ishita.verma@student.sies.edu',
        'user-student-010',
        'dept-bms',
      ),
      (
        'Neha Gupta',
        'neha.gupta@student.sies.edu',
        'user-student-011',
        'dept-bms',
      ),
      (
        'Aditya Joshi',
        'aditya.joshi@student.sies.edu',
        'user-student-012',
        'dept-bms',
      ),
    ];
    return names
        .map(
          (e) => {
            'id': e.$3,
            'email': e.$2,
            'full_name': e.$1,
            'role': 'student',
            'department_id': e.$4,
            'is_active': true,
            'created_at': _seedAt.toIso8601String(),
          },
        )
        .toList();
  }

  static List<Map<String, dynamic>> parents() => [
    {
      'id': 'parent-demo-001',
      'user_id': demoParentUserId,
      'student_id': demoStudentId,
      'relationship': 'father',
      'phone': '9876500010',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> subjects() => [
    {
      'id': 'subj-ds',
      'name': 'Data Structures',
      'code': 'USIT301',
      'course_id': 'course-bscit',
      'semester_number': 3,
      'credits': 2,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'subj-dbms',
      'name': 'Database Management Systems',
      'code': 'USIT302',
      'course_id': 'course-bscit',
      'semester_number': 3,
      'credits': 2,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'subj-python',
      'name': 'Python Programming',
      'code': 'USIT303',
      'course_id': 'course-bscit',
      'semester_number': 3,
      'credits': 2,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'subj-fa',
      'name': 'Financial Accounting',
      'code': 'UCOM301',
      'course_id': 'course-bcom',
      'semester_number': 3,
      'credits': 3,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'subj-marketing',
      'name': 'Principles of Marketing',
      'code': 'UBMS301',
      'course_id': 'course-bms',
      'semester_number': 3,
      'credits': 3,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Timetable rows for the current week (Mon–Sat). `day_of_week` uses
  /// DateTime.weekday (1 = Monday). Times are HH:MM 24-hour strings.
  static List<Map<String, dynamic>> lectureSchedules() => [
    {
      'id': 'lec-001',
      'subject_id': 'subj-ds',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 1,
      'start_time': '09:00',
      'end_time': '10:00',
      'classroom_id': 'room-101',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-002',
      'subject_id': 'subj-dbms',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 1,
      'start_time': '10:00',
      'end_time': '11:00',
      'classroom_id': 'room-101',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-003',
      'subject_id': 'subj-python',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 2,
      'start_time': '09:00',
      'end_time': '10:00',
      'classroom_id': 'room-102',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-004',
      'subject_id': 'subj-fa',
      'teacher_id': 'teacher-demo-002',
      'division_id': 'div-bcom-a',
      'day_of_week': 2,
      'start_time': '11:00',
      'end_time': '12:00',
      'classroom_id': 'room-201',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-005',
      'subject_id': 'subj-marketing',
      'teacher_id': 'teacher-demo-003',
      'division_id': 'div-bms-a',
      'day_of_week': 3,
      'start_time': '09:00',
      'end_time': '10:00',
      'classroom_id': 'room-301',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-006',
      'subject_id': 'subj-ds',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 4,
      'start_time': '09:00',
      'end_time': '10:00',
      'classroom_id': 'room-101',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-007',
      'subject_id': 'subj-dbms',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 5,
      'start_time': '10:00',
      'end_time': '11:00',
      'classroom_id': 'room-101',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'lec-008',
      'subject_id': 'subj-python',
      'teacher_id': 'teacher-demo-001',
      'division_id': 'div-bscit-a',
      'day_of_week': 6,
      'start_time': '09:00',
      'end_time': '10:00',
      'classroom_id': 'room-102',
      'academic_year_id': 'ay-2026-27',
      'semester_id': 'sem-3',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> notices() => [
    {
      'id': 'notice-001',
      'title': 'Semester III Internal Examinations — Timetable Released',
      'body': 'The internal examination timetable for Semester III is now available. Students must report 15 minutes before the scheduled time with their college ID card.',
      'author_user_id': 'user-admin-demo',
      'category': 'examination',
      'is_pinned': true,
      'published_at': '2026-12-01T09:00:00.000Z',
      'expires_at': '2026-12-20T00:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'notice-002',
      'title': 'Annual Cultural Fest — Auditions Open',
      'body': 'Auditions for the annual cultural fest begin next week. Interested students should register at the student council office.',
      'author_user_id': 'user-admin-demo',
      'category': 'event',
      'is_pinned': false,
      'published_at': '2026-12-02T09:00:00.000Z',
      'expires_at': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'notice-003',
      'title': 'Fee Payment — Second Instalment Due 15 December',
      'body': 'The second instalment of tuition fees for academic year 2026-27 is due on 15 December 2026. Pay online or at the accounts office.',
      'author_user_id': 'user-admin-demo',
      'category': 'fees',
      'is_pinned': false,
      'published_at': '2026-12-03T09:00:00.000Z',
      'expires_at': '2026-12-15T00:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// One admission in each workflow stage.
  static List<Map<String, dynamic>> admissions() => [
    {
      'id': 'adm-001',
      'applicant_name': 'Nikhil Verma',
      'email': 'nikhil.verma@example.com',
      'phone': '9811000001',
      'course_id': 'course-bscit',
      'status': 'applied',
      'applied_at': '2026-11-20T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'adm-002',
      'applicant_name': 'Sara Fernandes',
      'email': 'sara.fernandes@example.com',
      'phone': '9811000002',
      'course_id': 'course-bcom',
      'status': 'document_verification',
      'applied_at': '2026-11-18T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'adm-003',
      'applicant_name': 'Omkar Patil',
      'email': 'omkar.patil@example.com',
      'phone': '9811000003',
      'course_id': 'course-bms',
      'status': 'merit_list',
      'applied_at': '2026-11-15T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'adm-004',
      'applicant_name': 'Zara Sheikh',
      'email': 'zara.sheikh@example.com',
      'phone': '9811000004',
      'course_id': 'course-baf',
      'status': 'fee_payment',
      'applied_at': '2026-11-12T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'adm-005',
      'applicant_name': 'Devang Shah',
      'email': 'devang.shah@example.com',
      'phone': '9811000005',
      'course_id': 'course-bmm',
      'status': 'enrolled',
      'applied_at': '2026-11-10T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'adm-006',
      'applicant_name': 'Riya Nambiar',
      'email': 'riya.nambiar@example.com',
      'phone': '9811000006',
      'course_id': 'course-bscit',
      'status': 'rejected',
      'applied_at': '2026-11-08T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> feeStructures() => [
    {
      'id': 'fee-bscit',
      'course_id': 'course-bscit',
      'academic_year_id': 'ay-2026-27',
      'tuition_fee': 28500,
      'exam_fee': 1500,
      'other_fee': 2000,
      'total_fee': 32000,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fee-bcom',
      'course_id': 'course-bcom',
      'academic_year_id': 'ay-2026-27',
      'tuition_fee': 18000,
      'exam_fee': 1200,
      'other_fee': 1800,
      'total_fee': 21000,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fee-bms',
      'course_id': 'course-bms',
      'academic_year_id': 'ay-2026-27',
      'tuition_fee': 22000,
      'exam_fee': 1200,
      'other_fee': 1800,
      'total_fee': 25000,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Attendance records for the demo BSc IT division over 10 lecture days:
  /// 9 present / 1 absent per student (90% — computed, not hardcoded).
  static List<Map<String, dynamic>> attendanceRecords() {
    final rows = <Map<String, dynamic>>[];
    final studentIds = students().map((s) => s['id'] as String).toList();
    var n = 0;
    for (var day = 1; day <= 10; day++) {
      for (final sid in studentIds) {
        // Deterministic pattern: student i is absent on day (i % 10) + 1.
        final idx = studentIds.indexOf(sid);
        final present = day != (idx % 10) + 1;
        rows.add({
          'id': 'att-$n',
          'session_id': 'sess-day-$day',
          'student_id': sid,
          'status': present ? 'present' : 'absent',
          'marked_by': 'user-teacher-demo',
          'marked_at':
              '2026-11-${day.toString().padLeft(2, '0')}T10:00:00.000Z',
          'created_at': _seedAt.toIso8601String(),
        });
        n++;
      }
    }
    return rows;
  }

  /// Assignments for the demo divisions. One is already submitted and
  /// graded for the demo student; the other is still open.
  static List<Map<String, dynamic>> assignments() => [
    {
      'id': 'asg-001',
      'title': 'Linked Lists — Implementation and Analysis',
      'description': 'Implement singly and doubly linked lists in Python with insert, delete and search. Submit a PDF report with time-complexity analysis.',
      'subject_id': 'subj-ds',
      'division_id': 'div-bscit-a',
      'created_by': 'user-teacher-demo',
      'due_at': '2026-12-10T23:59:00.000Z',
      'total_marks': 20,
      'attachment_name': 'linked-lists-brief.pdf',
      'attachment_path': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'asg-002',
      'title': 'ER Diagram and Normalisation — Library Case Study',
      'description': 'Draw the ER diagram for the case study and normalise the schema to 3NF. Submit diagrams and SQL DDL as one PDF.',
      'subject_id': 'subj-dbms',
      'division_id': 'div-bscit-a',
      'created_by': 'user-teacher-demo',
      'due_at': '2026-12-18T23:59:00.000Z',
      'total_marks': 20,
      'attachment_name': null,
      'attachment_path': null,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> assignmentSubmissions() => [
    {
      'id': 'asub-001',
      'assignment_id': 'asg-001',
      'student_id': demoStudentId,
      'file_url': null,
      'file_name': 'aarav-linked-lists.pdf',
      'text_answer': 'Implemented singly and doubly linked lists with all operations and complexity analysis.',
      'submitted_at': '2026-12-05T18:30:00.000Z',
      'marks_obtained': 18,
      'feedback': 'Good implementation. The delete-from-middle analysis could be deeper.',
      'graded_by': 'user-teacher-demo',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'asub-002',
      'assignment_id': 'asg-002',
      'student_id': 'student-demo-002',
      'file_url': null,
      'file_name': 'diya-er-diagram.pdf',
      'text_answer': 'ER diagram and normalised schema attached.',
      'submitted_at': '2026-12-06T11:00:00.000Z',
      'marks_obtained': null,
      'feedback': null,
      'graded_by': null,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Examinations: one internal, one online MCQ exam, one semester exam.
  static List<Map<String, dynamic>> examinations() => [
    {
      'id': 'exam-001',
      'title': 'Internal Examination — Data Structures',
      'exam_type': 'internal',
      'subject_id': 'subj-ds',
      'division_id': 'div-bscit-a',
      'academic_year_id': 'ay-2026-27',
      'total_marks': 30,
      'passing_marks': 12,
      'duration_minutes': 60,
      'scheduled_at': '2026-12-12T10:00:00.000Z',
      'hall': 'Room 101',
      'question_paper_name': 'ds-internal-qp.pdf',
      'question_paper_path': null,
      'created_by': 'user-teacher-demo',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'exam-002',
      'title': 'Online Quiz — Python Programming',
      'exam_type': 'online',
      'subject_id': 'subj-python',
      'division_id': 'div-bscit-a',
      'academic_year_id': 'ay-2026-27',
      'total_marks': 10,
      'passing_marks': 4,
      'duration_minutes': 20,
      'scheduled_at': '2026-12-14T11:00:00.000Z',
      'hall': 'Online',
      'question_paper_name': null,
      'question_paper_path': null,
      'created_by': 'user-teacher-demo',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'exam-003',
      'title': 'Semester Examination — DBMS',
      'exam_type': 'semester',
      'subject_id': 'subj-dbms',
      'division_id': 'div-bscit-a',
      'academic_year_id': 'ay-2026-27',
      'total_marks': 75,
      'passing_marks': 30,
      'duration_minutes': 150,
      'scheduled_at': '2027-01-05T10:00:00.000Z',
      'hall': 'Room 201',
      'question_paper_name': null,
      'question_paper_path': null,
      'created_by': 'user-teacher-demo',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> questionBanks() => [
    {
      'id': 'qb-python',
      'subject_id': 'subj-python',
      'title': 'Python Programming — Unit Test Bank',
      'created_by': 'user-teacher-demo',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Questions for the online Python exam (2 MCQ, 1 short answer) plus
  /// one bank question.
  static List<Map<String, dynamic>> examinationQuestions() => [
    {
      'id': 'q-001',
      'examination_id': 'exam-002',
      'question_bank_id': null,
      'question_text': 'Which keyword defines a function in Python?',
      'question_type': 'mcq',
      'options': ['func', 'def', 'function', 'define'],
      'correct_answer': 'def',
      'marks': 2,
      'sort_order': 0,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'q-002',
      'examination_id': 'exam-002',
      'question_bank_id': null,
      'question_text': 'Python lists are immutable.',
      'question_type': 'true_false',
      'options': ['True', 'False'],
      'correct_answer': 'False',
      'marks': 2,
      'sort_order': 1,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'q-003',
      'examination_id': 'exam-002',
      'question_bank_id': null,
      'question_text': 'Write one line of Python that creates a list of squares of numbers 1 to 5.',
      'question_type': 'short_answer',
      'options': null,
      'correct_answer': null,
      'marks': 6,
      'sort_order': 2,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'q-004',
      'examination_id': null,
      'question_bank_id': 'qb-python',
      'question_text': 'What does the len() function return for a string?',
      'question_type': 'mcq',
      'options': [
        'Number of characters',
        'Number of words',
        'Memory size',
        'Number of lines',
      ],
      'correct_answer': 'Number of characters',
      'marks': 2,
      'sort_order': 0,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> examinationSubmissions() => [
    {
      'id': 'esub-001',
      'examination_id': 'exam-002',
      'student_id': demoStudentId,
      'answers': {
        'q-001': 'def',
        'q-002': 'False',
        'q-003': '[x*x for x in range(1, 6)]',
      },
      'auto_marks': 4,
      'descriptive_marks': 5,
      'flagged_for_review': false,
      'flag_note': null,
      'review_status': 'none',
      'submitted_at': '2026-12-14T11:12:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Published internal-exam results for the demo division (3 of 4
  /// BSc IT students); the semester exam has no results yet.
  static List<Map<String, dynamic>> examinationResults() {
    final marks = {
      demoStudentId: 24,
      'student-demo-002': 21,
      'student-demo-003': 15,
    };
    return marks.entries.map((e) {
      return {
        'id': 'eres-${e.key}',
        'examination_id': 'exam-001',
        'student_id': e.key,
        'marks_obtained': e.value,
        'grade': null,
        'remarks': null,
        'published': true,
        'published_at': '2026-12-13T09:00:00.000Z',
        'created_at': _seedAt.toIso8601String(),
      };
    }).toList()..add({
      'id': 'eres-online-001',
      'examination_id': 'exam-002',
      'student_id': demoStudentId,
      'marks_obtained': 9,
      'grade': null,
      'remarks': 'Descriptive answer evaluated by teacher.',
      'published': true,
      'published_at': '2026-12-14T12:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    });
  }

  /// One open anonymous feedback form for Data Structures.
  static List<Map<String, dynamic>> feedbackForms() => [
    {
      'id': 'fb-001',
      'title': 'Faculty Feedback — Data Structures (Sem III)',
      'description': 'Share your feedback on the teaching of Data Structures this semester. Responses are anonymous.',
      'teacher_id': 'teacher-demo-001',
      'subject_id': 'subj-ds',
      'academic_year_id': 'ay-2026-27',
      'is_active': true,
      'is_anonymous': true,
      'opens_at': '2026-12-01T00:00:00.000Z',
      'closes_at': '2026-12-20T23:59:00.000Z',
      'created_by': 'user-hod-demo',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> feedbackQuestions() => [
    {
      'id': 'fbq-001',
      'form_id': 'fb-001',
      'question_text': 'The teacher explains concepts clearly.',
      'question_type': 'rating',
      'sort_order': 0,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fbq-002',
      'form_id': 'fb-001',
      'question_text':
          'The teacher is punctual and completes the syllabus on time.',
      'question_type': 'rating',
      'sort_order': 1,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fbq-003',
      'form_id': 'fb-001',
      'question_text': 'The teacher encourages questions and discussion.',
      'question_type': 'rating',
      'sort_order': 2,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fbq-004',
      'form_id': 'fb-001',
      'question_text':
          'Any suggestions to improve the teaching of this subject?',
      'question_type': 'text',
      'sort_order': 3,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// Anonymous responses: no student identity is stored, only a token.
  static List<Map<String, dynamic>> feedbackResponses() => [
    {
      'id': 'fbr-001',
      'form_id': 'fb-001',
      'question_id': 'fbq-001',
      'student_id': null,
      'anonymous_token': 'anon-seed-001',
      'rating_value': 5,
      'text_value': null,
      'submitted_at': '2026-12-04T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fbr-002',
      'form_id': 'fb-001',
      'question_id': 'fbq-002',
      'student_id': null,
      'anonymous_token': 'anon-seed-001',
      'rating_value': 4,
      'text_value': null,
      'submitted_at': '2026-12-04T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'fbr-003',
      'form_id': 'fb-001',
      'question_id': 'fbq-004',
      'student_id': null,
      'anonymous_token': 'anon-seed-001',
      'rating_value': null,
      'text_value': 'More solved examples in class would help.',
      'submitted_at': '2026-12-04T10:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> events() => [
    {
      'id': 'evt-001',
      'title': 'Annual Cultural Fest — SIES Utsav',
      'description': 'Three days of music, dance, drama and art. Inter-college competitions and the annual day celebration.',
      'event_type': 'cultural',
      'venue': 'College Auditorium',
      'starts_at': '2026-12-20T09:00:00.000Z',
      'ends_at': '2026-12-22T18:00:00.000Z',
      'organised_by': 'user-admin-demo',
      'coordinator_user_id': 'user-teacher-2',
      'is_published': true,
      'photo_names': ['utsav-poster.jpg'],
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'evt-002',
      'title': 'Tech Talk — Careers in Data Science',
      'description': 'Guest lecture by an industry data scientist on careers, skills and interview preparation.',
      'event_type': 'academic',
      'venue': 'Seminar Hall',
      'starts_at': '2026-12-16T14:00:00.000Z',
      'ends_at': '2026-12-16T16:00:00.000Z',
      'organised_by': 'user-teacher-demo',
      'coordinator_user_id': 'user-teacher-demo',
      'is_published': true,
      'photo_names': [],
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> eventRegistrations() => [
    {
      'id': 'evr-001',
      'event_id': 'evt-001',
      'user_id': demoStudentUserId,
      'registered_at': '2026-12-03T09:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'evr-002',
      'event_id': 'evt-002',
      'user_id': demoStudentUserId,
      'registered_at': '2026-12-05T09:00:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  static List<Map<String, dynamic>> eventAttendance() => [
    {
      'id': 'eva-001',
      'event_id': 'evt-002',
      'user_id': demoStudentUserId,
      'status': 'present',
      'marked_at': '2026-12-16T14:05:00.000Z',
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// One approved student leave and one pending teacher leave (3 days,
  /// so it stays at HOD stage; longer leaves go to the Principal).
  static List<Map<String, dynamic>> leaveApplications() => [
    {
      'id': 'leave-001',
      'applicant_user_id': demoStudentUserId,
      'applicant_type': 'student',
      'leave_type': 'sick',
      'start_date': '2026-11-24',
      'end_date': '2026-11-25',
      'reason': 'Fever — resting at home on doctor advice.',
      'status': 'approved',
      'reviewed_by': 'user-hod-demo',
      'reviewed_at': '2026-11-24T09:00:00.000Z',
      'review_note': 'Approved. Medical certificate seen.',
      'review_stage': 'done',
      'document_name': 'medical-certificate.pdf',
      'document_path': null,
      'created_at': _seedAt.toIso8601String(),
    },
    {
      'id': 'leave-002',
      'applicant_user_id': 'user-teacher-demo',
      'applicant_type': 'teacher',
      'leave_type': 'casual',
      'start_date': '2026-12-21',
      'end_date': '2026-12-23',
      'reason': 'Family function out of station.',
      'status': 'pending',
      'reviewed_by': null,
      'reviewed_at': null,
      'review_note': null,
      'review_stage': 'hod',
      'document_name': null,
      'document_path': null,
      'created_at': _seedAt.toIso8601String(),
    },
  ];

  /// All demo tables, keyed by table name. Used by [DatabaseService] demo
  /// mode and mirrored in supabase/seed.sql.
  static Map<String, List<Map<String, dynamic>>> tables() {
    final allUsers = [...users(), ...extraStudentUsers()];
    return {
      'users': allUsers,
      'departments': departments(),
      'courses': courses(),
      'academic_years': academicYears(),
      'semesters': semesters(),
      'divisions': divisions(),
      'teachers': teachers(),
      'students': students(),
      'parents': parents(),
      'subjects': subjects(),
      'lecture_schedules': lectureSchedules(),
      'notices': notices(),
      'admissions': admissions(),
      'fee_structures': feeStructures(),
      'attendance_records': attendanceRecords(),
      'attendance_sessions': [
        for (var day = 1; day <= 10; day++)
          {
            'id': 'sess-day-$day',
            'lecture_schedule_id': 'lec-001',
            'date': '2026-11-${day.toString().padLeft(2, '0')}',
            'status': 'completed',
            'created_at': _seedAt.toIso8601String(),
          },
      ],
      'assignments': assignments(),
      'assignment_submissions': assignmentSubmissions(),
      'examinations': examinations(),
      'question_banks': questionBanks(),
      'examination_questions': examinationQuestions(),
      'examination_submissions': examinationSubmissions(),
      'examination_results': examinationResults(),
      'feedback_forms': feedbackForms(),
      'feedback_questions': feedbackQuestions(),
      'feedback_responses': feedbackResponses(),
      'events': events(),
      'event_registrations': eventRegistrations(),
      'event_attendance': eventAttendance(),
      'leave_applications': leaveApplications(),
    };
  }
}
