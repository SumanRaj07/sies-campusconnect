import 'package:flutter_test/flutter_test.dart';
import 'package:sies_campusconnect/services/admission_service.dart';
import 'package:sies_campusconnect/services/fee_service.dart';
import 'package:sies_campusconnect/services/report_service.dart';
import 'package:sies_campusconnect/services/student_service.dart';
import 'package:sies_campusconnect/services/teacher_service.dart';

void main() {
  group('StudentService', () {
    test('nextRollNumber continues the sequence per course and year', () {
      expect(
        StudentService.nextRollNumber(
          'BSCIT',
          2026,
          ['BSCIT-2026-001', 'BSCIT-2026-012', 'BCOM-2026-009'],
        ),
        'BSCIT-2026-013',
      );
      expect(
        StudentService.nextRollNumber('BCOM', 2026, ['BCOM-2026-009']),
        'BCOM-2026-010',
      );
      expect(
        StudentService.nextRollNumber('BMS', 2026, []),
        'BMS-2026-001',
      );
    });

    test('matchesQuery finds name, roll number and email', () {
      const row = {
        'full_name': 'Aarav Mehta',
        'roll_number': 'BSCIT-2026-001',
        'email': 'aarav@student.sies.edu',
        'id': 'student-demo-001',
      };
      expect(StudentService.matchesQuery(row, 'aarav'), isTrue);
      expect(StudentService.matchesQuery(row, 'BSCIT-2026-001'), isTrue);
      expect(StudentService.matchesQuery(row, 'student.sies'), isTrue);
      expect(StudentService.matchesQuery(row, 'zzz'), isFalse);
      expect(StudentService.matchesQuery(row, ''), isTrue);
    });

    test('CSV export and import round-trip', () {
      final rows = [
        {
          'roll_number': 'BSCIT-2026-001',
          'full_name': 'Aarav Mehta',
          'email': 'aarav@student.sies.edu',
          'course_id': 'course-bscit',
          'division_id': 'div-bscit-a',
          'semester_number': 3,
          'guardian_name': 'Rajesh Mehta',
          'guardian_phone': '9876500010',
          'admission_status': 'enrolled',
        },
        {
          'roll_number': 'BSCIT-2026-002',
          'full_name': 'Diya, Sharma',
          'email': 'diya@student.sies.edu',
          'course_id': 'course-bscit',
          'division_id': 'div-bscit-a',
          'semester_number': 3,
          'guardian_name': 'Guardian',
          'guardian_phone': '9876500011',
          'admission_status': 'enrolled',
        },
      ];
      final csv = StudentService.buildExportCsv(rows);
      final parsed = StudentService.parseImportCsv(csv);
      expect(parsed.length, 2);
      expect(parsed[0]['roll_number'], 'BSCIT-2026-001');
      expect(parsed[0]['full_name'], 'Aarav Mehta');
      // Name with a comma survives the round-trip via quoting.
      expect(parsed[1]['full_name'], 'Diya, Sharma');
    });

    test('attendancePercent computes from records only', () {
      final records = [
        {'student_id': 's1', 'status': 'present'},
        {'student_id': 's1', 'status': 'present'},
        {'student_id': 's1', 'status': 'absent'},
        {'student_id': 's2', 'status': 'present'},
      ];
      expect(StudentService.attendancePercent('s1', records), closeTo(66.67, 0.01));
      expect(StudentService.attendancePercent('s2', records), 100);
      expect(StudentService.attendancePercent('s3', records), isNull);
    });
  });

  group('TeacherService', () {
    test('workloadFor counts subjects, lectures and hours', () {
      final assignments = [
        {'teacher_id': 't1', 'subject_id': 's1'},
        {'teacher_id': 't1', 'subject_id': 's2'},
        {'teacher_id': 't2', 'subject_id': 's1'},
      ];
      final schedules = [
        {'teacher_id': 't1', 'start_time': '09:00', 'end_time': '10:00'},
        {'teacher_id': 't1', 'start_time': '10:00', 'end_time': '11:30'},
        {'teacher_id': 't2', 'start_time': '09:00', 'end_time': '10:00'},
      ];
      final workload = TeacherService.workloadFor('t1', assignments, schedules);
      expect(workload['subjects'], 2);
      expect(workload['weekly_lectures'], 2);
      expect(workload['weekly_hours'], 2.5);
    });

    test('nextEmployeeId continues the sequence', () {
      expect(
        TeacherService.nextEmployeeId(['SIES-T-101', 'SIES-T-103']),
        'SIES-T-104',
      );
      expect(TeacherService.nextEmployeeId([]), 'SIES-T-101');
    });
  });

  group('AdmissionService', () {
    test('nextApplicationNumber continues per year', () {
      expect(
        AdmissionService.nextApplicationNumber(
          2026,
          ['SIES/2026/0001', 'SIES/2026/0006'],
        ),
        'SIES/2026/0007',
      );
      expect(AdmissionService.nextApplicationNumber(2027, []), 'SIES/2027/0001');
    });

    test('workflow transitions only allow the defined steps', () {
      expect(
        AdmissionService.allowedTransitions['applied'],
        contains('document_verification'),
      );
      expect(AdmissionService.allowedTransitions['applied'], isNot(contains('enrolled')));
      expect(AdmissionService.allowedTransitions['enrolled'], isEmpty);
      expect(
        AdmissionService.statusLabels['fee_payment'],
        'Approved',
      );
    });
  });

  group('FeeService', () {
    test('balanceOf and statusOf derive from amounts and due date', () {
      expect(
        FeeService.balanceOf({'amount_due': 32000, 'amount_paid': 12000}),
        20000,
      );
      expect(
        FeeService.statusOf({'amount_due': 32000, 'amount_paid': 32000}),
        'paid',
      );
      expect(
        FeeService.statusOf({'amount_due': 32000, 'amount_paid': 12000}),
        'partial',
      );
      expect(
        FeeService.statusOf(
          {
            'amount_due': 32000,
            'amount_paid': 0,
            'due_date': '2020-01-01',
          },
          now: DateTime(2026, 12, 8),
        ),
        'overdue',
      );
      expect(
        FeeService.statusOf(
          {
            'amount_due': 32000,
            'amount_paid': 0,
            'due_date': '2030-01-01',
          },
          now: DateTime(2026, 12, 8),
        ),
        'pending',
      );
    });

    test('splitInstallments always sums to the total', () {
      final parts = FeeService.splitInstallments(32000, 3);
      expect(parts.length, 3);
      expect(parts.fold<double>(0, (a, b) => a + b), closeTo(32000, 0.01));
      expect(FeeService.splitInstallments(100, 1), [100]);
    });

    test('nextReceiptNumber continues the sequence per year', () {
      expect(
        FeeService.nextReceiptNumber(2026, ['RCPT-2026-0001', 'RCPT-2026-0009']),
        'RCPT-2026-0010',
      );
    });

    test('collectionSummary totals due, paid and outstanding', () {
      final summary = FeeService.collectionSummary([
        {'amount_due': 32000, 'amount_paid': 16000},
        {'amount_due': 21000, 'amount_paid': 21000},
      ]);
      expect(summary['total_due'], 53000);
      expect(summary['total_paid'], 37000);
      expect(summary['outstanding'], 16000);
    });
  });

  group('ReportService', () {
    test('buildCsv produces a header row plus data rows', () {
      final csv = ReportService.buildCsv(
        ['Name', 'Roll No.'],
        [
          ['Aarav', 'BSCIT-2026-001'],
        ],
      );
      expect(csv, contains('Name,Roll No.'));
      expect(csv, contains('Aarav,BSCIT-2026-001'));
    });

    test('buildPdf returns non-empty PDF bytes', () async {
      final bytes = await ReportService.buildPdf(
        title: 'Student Directory',
        subtitle: 'Test report',
        headers: ['Name', 'Roll No.'],
        rows: [
          ['Aarav', 'BSCIT-2026-001'],
        ],
      );
      expect(bytes.isNotEmpty, isTrue);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('buildIdCardPdf returns non-empty PDF bytes', () async {
      final bytes = await ReportService.buildIdCardPdf(
        fullName: 'Aarav Mehta',
        rollNumber: 'BSCIT-2026-001',
        courseName: 'BSc Information Technology',
        divisionName: 'Div A',
        semesterLabel: 'Semester III',
        guardianName: 'Rajesh Mehta',
        admissionStatus: 'enrolled',
      );
      expect(bytes.isNotEmpty, isTrue);
    });

    test('report type list covers all 16 reports', () {
      expect(ReportService.reportTypes.length, 16);
      expect(ReportService.reportTypes.containsKey('low_attendance'), isTrue);
      expect(ReportService.reportTypes.containsKey('mark_sheets'), isTrue);
    });
  });
}
