/// Core data models for SIES CampusConnect.
///
/// Field names here are the contract: feature agents must use these exact
/// class and field names (see docs/CONTRACTS.md). The same names are used
/// as column names in supabase/migrations/0001_initial_schema.sql so the
/// Supabase layer and the demo store stay interchangeable.
library;

/// The six roles in the app. Order matters for the permission matrix in
/// docs/ARCHITECTURE.md.
enum AppRole {
  principal,
  administrator,
  hod,
  teacher,
  student,
  parent;

  String get label {
    switch (this) {
      case AppRole.principal:
        return 'Principal';
      case AppRole.administrator:
        return 'Administrator';
      case AppRole.hod:
        return 'HOD';
      case AppRole.teacher:
        return 'Teacher';
      case AppRole.student:
        return 'Student';
      case AppRole.parent:
        return 'Parent';
    }
  }

  static AppRole fromString(String value) {
    return AppRole.values.firstWhere(
      (r) => r.name == value,
      orElse: () => AppRole.student,
    );
  }
}

/// All 18 in-scope modules. Placement, library and digital ID are
/// deliberately NOT in this list and must never be added.
enum AppModule {
  dashboards,
  admissions,
  students,
  faculty,
  attendance,
  timetable,
  syllabus,
  notices,
  notes,
  feedback,
  notifications,
  examinations,
  events,
  logbook,
  fees,
  assignments,
  leave,
  reports;

  String get label {
    switch (this) {
      case AppModule.dashboards:
        return 'Dashboards';
      case AppModule.admissions:
        return 'Admissions';
      case AppModule.students:
        return 'Student Management';
      case AppModule.faculty:
        return 'Faculty Management';
      case AppModule.attendance:
        return 'Attendance';
      case AppModule.timetable:
        return 'Lecture Scheduler / Timetable';
      case AppModule.syllabus:
        return 'Syllabus Tracker';
      case AppModule.notices:
        return 'Notice Board';
      case AppModule.notes:
        return 'Notes Sharing';
      case AppModule.feedback:
        return 'Faculty Feedback';
      case AppModule.notifications:
        return 'Notifications';
      case AppModule.examinations:
        return 'Examinations';
      case AppModule.events:
        return 'Events';
      case AppModule.logbook:
        return 'Faculty Logbook';
      case AppModule.fees:
        return 'Fees & Payments';
      case AppModule.assignments:
        return 'Assignments';
      case AppModule.leave:
        return 'Leave Management';
      case AppModule.reports:
        return 'Reports';
    }
  }
}

class User {
  final String id;
  final String email;
  final String fullName;
  final AppRole role;
  final String? departmentId;
  final bool isActive;
  final DateTime createdAt;
  final DateTime? lastLoginAt;

  const User({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    this.departmentId,
    this.isActive = true,
    required this.createdAt,
    this.lastLoginAt,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as String,
      email: json['email'] as String,
      fullName: json['full_name'] as String? ?? '',
      role: AppRole.fromString(json['role'] as String? ?? 'student'),
      departmentId: json['department_id'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      createdAt: DateTime.parse(json['created_at'] as String),
      lastLoginAt: json['last_login_at'] == null
          ? null
          : DateTime.parse(json['last_login_at'] as String),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'email': email,
    'full_name': fullName,
    'role': role.name,
    'department_id': departmentId,
    'is_active': isActive,
    'created_at': createdAt.toIso8601String(),
    'last_login_at': lastLoginAt?.toIso8601String(),
  };

  User copyWith({bool? isActive, DateTime? lastLoginAt}) {
    return User(
      id: id,
      email: email,
      fullName: fullName,
      role: role,
      departmentId: departmentId,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
    );
  }
}

class Department {
  final String id;
  final String name;
  final String code;
  final String? hodUserId;
  final DateTime createdAt;

  const Department({
    required this.id,
    required this.name,
    required this.code,
    this.hodUserId,
    required this.createdAt,
  });

  factory Department.fromJson(Map<String, dynamic> json) => Department(
    id: json['id'] as String,
    name: json['name'] as String,
    code: json['code'] as String,
    hodUserId: json['hod_user_id'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'code': code,
    'hod_user_id': hodUserId,
    'created_at': createdAt.toIso8601String(),
  };
}

class Course {
  final String id;
  final String name;
  final String code;
  final String departmentId;
  final int durationYears;
  final DateTime createdAt;

  const Course({
    required this.id,
    required this.name,
    required this.code,
    required this.departmentId,
    this.durationYears = 3,
    required this.createdAt,
  });

  factory Course.fromJson(Map<String, dynamic> json) => Course(
    id: json['id'] as String,
    name: json['name'] as String,
    code: json['code'] as String,
    departmentId: json['department_id'] as String,
    durationYears: json['duration_years'] as int? ?? 3,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'code': code,
    'department_id': departmentId,
    'duration_years': durationYears,
    'created_at': createdAt.toIso8601String(),
  };
}

class Division {
  final String id;
  final String name;
  final String courseId;
  final String academicYearId;
  final int? capacity;
  final DateTime createdAt;

  const Division({
    required this.id,
    required this.name,
    required this.courseId,
    required this.academicYearId,
    this.capacity,
    required this.createdAt,
  });

  factory Division.fromJson(Map<String, dynamic> json) => Division(
    id: json['id'] as String,
    name: json['name'] as String,
    courseId: json['course_id'] as String,
    academicYearId: json['academic_year_id'] as String,
    capacity: json['capacity'] as int?,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'course_id': courseId,
    'academic_year_id': academicYearId,
    'capacity': capacity,
    'created_at': createdAt.toIso8601String(),
  };
}

class AcademicYear {
  final String id;
  final String label;
  final DateTime startDate;
  final DateTime endDate;
  final bool isCurrent;
  final DateTime createdAt;

  const AcademicYear({
    required this.id,
    required this.label,
    required this.startDate,
    required this.endDate,
    this.isCurrent = false,
    required this.createdAt,
  });

  factory AcademicYear.fromJson(Map<String, dynamic> json) => AcademicYear(
    id: json['id'] as String,
    label: json['label'] as String,
    startDate: DateTime.parse(json['start_date'] as String),
    endDate: DateTime.parse(json['end_date'] as String),
    isCurrent: json['is_current'] as bool? ?? false,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'start_date': startDate.toIso8601String(),
    'end_date': endDate.toIso8601String(),
    'is_current': isCurrent,
    'created_at': createdAt.toIso8601String(),
  };
}

class Semester {
  final String id;
  final String academicYearId;
  final int number;
  final String label;
  final DateTime startDate;
  final DateTime endDate;
  final bool isCurrent;
  final DateTime createdAt;

  const Semester({
    required this.id,
    required this.academicYearId,
    required this.number,
    required this.label,
    required this.startDate,
    required this.endDate,
    this.isCurrent = false,
    required this.createdAt,
  });

  factory Semester.fromJson(Map<String, dynamic> json) => Semester(
    id: json['id'] as String,
    academicYearId: json['academic_year_id'] as String,
    number: json['number'] as int,
    label: json['label'] as String,
    startDate: DateTime.parse(json['start_date'] as String),
    endDate: DateTime.parse(json['end_date'] as String),
    isCurrent: json['is_current'] as bool? ?? false,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'academic_year_id': academicYearId,
    'number': number,
    'label': label,
    'start_date': startDate.toIso8601String(),
    'end_date': endDate.toIso8601String(),
    'is_current': isCurrent,
    'created_at': createdAt.toIso8601String(),
  };
}

class Student {
  final String id;
  final String userId;
  final String rollNumber;
  final String divisionId;
  final String courseId;
  final int semesterNumber;
  final String? guardianName;
  final String? guardianPhone;
  final String admissionStatus;
  final DateTime createdAt;

  const Student({
    required this.id,
    required this.userId,
    required this.rollNumber,
    required this.divisionId,
    required this.courseId,
    required this.semesterNumber,
    this.guardianName,
    this.guardianPhone,
    this.admissionStatus = 'enrolled',
    required this.createdAt,
  });

  factory Student.fromJson(Map<String, dynamic> json) => Student(
    id: json['id'] as String,
    userId: json['user_id'] as String,
    rollNumber: json['roll_number'] as String,
    divisionId: json['division_id'] as String,
    courseId: json['course_id'] as String,
    semesterNumber: json['semester_number'] as int,
    guardianName: json['guardian_name'] as String?,
    guardianPhone: json['guardian_phone'] as String?,
    admissionStatus: json['admission_status'] as String? ?? 'enrolled',
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'roll_number': rollNumber,
    'division_id': divisionId,
    'course_id': courseId,
    'semester_number': semesterNumber,
    'guardian_name': guardianName,
    'guardian_phone': guardianPhone,
    'admission_status': admissionStatus,
    'created_at': createdAt.toIso8601String(),
  };
}

class Parent {
  final String id;
  final String userId;
  final String studentId;
  final String relationship;
  final String? phone;
  final DateTime createdAt;

  const Parent({
    required this.id,
    required this.userId,
    required this.studentId,
    this.relationship = 'parent',
    this.phone,
    required this.createdAt,
  });

  factory Parent.fromJson(Map<String, dynamic> json) => Parent(
    id: json['id'] as String,
    userId: json['user_id'] as String,
    studentId: json['student_id'] as String,
    relationship: json['relationship'] as String? ?? 'parent',
    phone: json['phone'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'student_id': studentId,
    'relationship': relationship,
    'phone': phone,
    'created_at': createdAt.toIso8601String(),
  };
}

class Teacher {
  final String id;
  final String userId;
  final String employeeId;
  final String departmentId;
  final String? designation;
  final String? qualification;
  final DateTime? joiningDate;
  final DateTime createdAt;

  const Teacher({
    required this.id,
    required this.userId,
    required this.employeeId,
    required this.departmentId,
    this.designation,
    this.qualification,
    this.joiningDate,
    required this.createdAt,
  });

  factory Teacher.fromJson(Map<String, dynamic> json) => Teacher(
    id: json['id'] as String,
    userId: json['user_id'] as String,
    employeeId: json['employee_id'] as String,
    departmentId: json['department_id'] as String,
    designation: json['designation'] as String?,
    qualification: json['qualification'] as String?,
    joiningDate: json['joining_date'] == null
        ? null
        : DateTime.parse(json['joining_date'] as String),
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'employee_id': employeeId,
    'department_id': departmentId,
    'designation': designation,
    'qualification': qualification,
    'joining_date': joiningDate?.toIso8601String(),
    'created_at': createdAt.toIso8601String(),
  };
}

/// One entry in the local login-history list (kept in SharedPreferences in
/// demo mode; mirrored to `audit_logs` in Supabase mode).
class LoginHistoryEntry {
  final String email;
  final DateTime at;
  final bool success;
  final String? reason;

  const LoginHistoryEntry({
    required this.email,
    required this.at,
    required this.success,
    this.reason,
  });

  factory LoginHistoryEntry.fromJson(Map<String, dynamic> json) =>
      LoginHistoryEntry(
        email: json['email'] as String,
        at: DateTime.parse(json['at'] as String),
        success: json['success'] as bool,
        reason: json['reason'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'email': email,
    'at': at.toIso8601String(),
    'success': success,
    'reason': reason,
  };
}
