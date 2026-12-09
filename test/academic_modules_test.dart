import 'package:flutter_test/flutter_test.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/attendance_service.dart';
import 'package:sies_campusconnect/services/logbook_service.dart';
import 'package:sies_campusconnect/services/notes_service.dart';
import 'package:sies_campusconnect/services/notice_service.dart';
import 'package:sies_campusconnect/services/syllabus_service.dart';
import 'package:sies_campusconnect/services/timetable_service.dart';

void main() {
  group('AttendanceService.percentage', () {
    test('present and late count as attended; excused is excluded', () {
      final records = [
        {'status': 'present'},
        {'status': 'present'},
        {'status': 'late'},
        {'status': 'absent'},
        {'status': 'excused'},
      ];
      // 3 attended out of 4 counted (excused excluded) = 75%.
      expect(AttendanceService.percentage(records), 75);
    });

    test('empty records give 0, all-excused gives 0', () {
      expect(AttendanceService.percentage([]), 0);
      expect(
        AttendanceService.percentage([
          {'status': 'excused'},
        ]),
        0,
      );
    });

    test('low-attendance threshold is below 75%', () {
      expect(AttendanceService.isLow(74.9), isTrue);
      expect(AttendanceService.isLow(75), isFalse);
      expect(AttendanceService.isLow(100), isFalse);
    });

    test('dateKey formats yyyy-MM-dd', () {
      expect(AttendanceService.dateKey(DateTime(2026, 12, 8)), '2026-12-08');
      expect(AttendanceService.dateKey(DateTime(2026, 1, 5)), '2026-01-05');
    });

    test('toCsv labels On Leave for excused and keeps headers', () {
      final csv = AttendanceService.toCsv([
        {
          'date': '2026-12-08',
          'student_name': 'Aarav Mehta',
          'roll_number': 'BSCIT-2026-001',
          'subject': 'USIT301 — Data Structures',
          'status': 'excused',
          'marked_by': 'Prof. Sunil Nair',
          'marked_at': '2026-12-08T10:00:00.000Z',
        },
      ]);
      expect(csv, contains('Date,Student,Roll Number,Subject,Status'));
      expect(csv, contains('On Leave'));
      expect(csv, contains('Aarav Mehta'));
    });
  });

  group('TimetableService conflicts', () {
    test('overlaps detects touching vs overlapping ranges', () {
      expect(TimetableService.overlaps('09:00', '10:00', '09:30', '10:30'), isTrue);
      expect(TimetableService.overlaps('09:00', '10:00', '10:00', '11:00'), isFalse);
      expect(TimetableService.overlaps('10:00', '11:00', '09:00', '10:00'), isFalse);
      expect(TimetableService.overlaps('09:00', '11:00', '10:00', '10:30'), isTrue);
    });

    test('same teacher, classroom and division each raise a conflict', () {
      final existing = [
        {
          'id': 'lec-1',
          'teacher_id': 't1',
          'classroom_id': 'room-101',
          'division_id': 'div-a',
          'day_of_week': 1,
          'start_time': '09:00',
          'end_time': '10:00',
        },
      ];
      final candidate = {
        'teacher_id': 't1',
        'classroom_id': 'room-101',
        'division_id': 'div-a',
        'day_of_week': 1,
        'start_time': '09:30',
        'end_time': '10:30',
      };
      final conflicts = TimetableService.findConflicts(existing, candidate);
      expect(conflicts.length, 3);
      expect(conflicts.any((c) => c.contains('Teacher')), isTrue);
      expect(conflicts.any((c) => c.contains('Classroom')), isTrue);
      expect(conflicts.any((c) => c.contains('Division')), isTrue);
    });

    test('different day, non-overlapping time, or cancelled rows do not conflict', () {
      final existing = [
        {
          'id': 'lec-1',
          'teacher_id': 't1',
          'classroom_id': 'room-101',
          'division_id': 'div-a',
          'day_of_week': 2,
          'start_time': '09:00',
          'end_time': '10:00',
        },
        {
          'id': 'lec-2',
          'teacher_id': 't1',
          'classroom_id': 'room-101',
          'division_id': 'div-a',
          'day_of_week': 1,
          'start_time': '11:00',
          'end_time': '12:00',
        },
        {
          'id': 'lec-3',
          'teacher_id': 't1',
          'classroom_id': 'room-101',
          'division_id': 'div-a',
          'day_of_week': 1,
          'start_time': '09:00',
          'end_time': '10:00',
          'status': 'cancelled',
        },
      ];
      final candidate = {
        'teacher_id': 't1',
        'classroom_id': 'room-101',
        'division_id': 'div-a',
        'day_of_week': 1,
        'start_time': '09:30',
        'end_time': '10:30',
      };
      expect(TimetableService.findConflicts(existing, candidate), isEmpty);
    });

    test('excludeId skips the lecture being edited', () {
      final existing = [
        {
          'id': 'lec-1',
          'teacher_id': 't1',
          'classroom_id': 'room-101',
          'division_id': 'div-a',
          'day_of_week': 1,
          'start_time': '09:00',
          'end_time': '10:00',
        },
      ];
      final candidate = {
        'teacher_id': 't1',
        'classroom_id': 'room-101',
        'division_id': 'div-a',
        'day_of_week': 1,
        'start_time': '09:00',
        'end_time': '10:00',
      };
      expect(
        TimetableService.findConflicts(existing, candidate, excludeId: 'lec-1'),
        isEmpty,
      );
      expect(
        TimetableService.findConflicts(existing, candidate),
        isNotEmpty,
      );
    });

    test('weekday names follow DateTime.weekday', () {
      expect(TimetableService.weekdayName(1), 'Monday');
      expect(TimetableService.weekdayName(6), 'Saturday');
      expect(TimetableService.weekdayName(7), 'Sunday');
    });
  });

  group('SyllabusService.completion', () {
    test('completed over total, empty gives 0', () {
      expect(
        SyllabusService.completion([
          {'status': 'completed'},
          {'status': 'completed'},
          {'status': 'pending'},
          {'status': 'in_progress'},
        ]),
        50,
      );
      expect(SyllabusService.completion([]), 0);
    });

    test('completionForTopics counts topics without progress as pending', () {
      expect(
        SyllabusService.completionForTopics(
          ['t1', 't2', 't3'],
          [
            {'topic_id': 't1', 'status': 'completed'},
            {'topic_id': 't2', 'status': 'completed'},
          ],
        ),
        closeTo(66.67, 0.01),
      );
      expect(SyllabusService.completionForTopics([], []), 0);
    });

    test('status labels', () {
      expect(SyllabusTopicStatus.label('pending'), 'Pending');
      expect(SyllabusTopicStatus.label('in_progress'), 'In Progress');
      expect(SyllabusTopicStatus.label('completed'), 'Completed');
    });
  });

  group('LogbookService', () {
    test('dateKey formats yyyy-MM-dd', () {
      expect(LogbookService.dateKey(DateTime(2026, 12, 8)), '2026-12-08');
    });

    test('status labels cover the verification flow', () {
      expect(LogbookStatus.label('pending'), 'Pending verification');
      expect(LogbookStatus.label('verified'), 'Verified by HOD');
      expect(LogbookStatus.label('reviewed'), 'Reviewed by Principal');
    });

    test('toCsv renders activity and status labels', () {
      final csv = LogbookService.toCsv([
        {
          'date': '2026-12-08',
          'teacher_name': 'Prof. Sunil Nair',
          'topic_covered': 'Stacks and queues',
          'activity_type': 'practical',
          'status': 'verified',
          'remarks': 'Lab session',
        },
      ]);
      expect(csv, contains('Practical Session'));
      expect(csv, contains('Verified by HOD'));
      expect(csv, contains('Stacks and queues'));
    });
  });

  group('NotesService', () {
    test('only PDF/DOC/DOCX/PPT/images are supported', () {
      expect(NotesService.isSupportedFile('notes.pdf'), isTrue);
      expect(NotesService.isSupportedFile('slides.PPTX'), isTrue);
      expect(NotesService.isSupportedFile('photo.JPG'), isTrue);
      expect(NotesService.isSupportedFile('sheet.xlsx'), isFalse);
      expect(NotesService.isSupportedFile('archive.zip'), isFalse);
      expect(NotesService.isSupportedFile('noextension'), isFalse);
    });

    test('formatSize renders B, KB and MB', () {
      expect(NotesService.formatSize(512), '512 B');
      expect(NotesService.formatSize(2048), '2.0 KB');
      expect(NotesService.formatSize(2 * 1024 * 1024), '2.0 MB');
    });
  });

  group('NoticeService', () {
    test('isExpired honours expires_at', () {
      final now = DateTime(2026, 12, 8, 12);
      expect(
        NoticeService.isExpired(
          {'expires_at': '2026-12-01T00:00:00.000Z'},
          now: now,
        ),
        isTrue,
      );
      expect(
        NoticeService.isExpired(
          {'expires_at': '2026-12-20T00:00:00.000Z'},
          now: now,
        ),
        isFalse,
      );
      expect(NoticeService.isExpired({'expires_at': null}, now: now), isFalse);
      expect(NoticeService.isExpired({}, now: now), isFalse);
    });

    test('category labels normalise the seed fees value', () {
      expect(NoticeCategory.label('fees'), 'Fee');
      expect(NoticeCategory.label('examination'), 'Examination');
      expect(NoticeCategory.all.length, 9);
    });

    test('isVisible matches all, role, department, course and division', () {
      final student = Student(
        id: 'student-demo-001',
        userId: 'user-student-demo',
        rollNumber: 'BSCIT-2026-001',
        divisionId: 'div-bscit-a',
        courseId: 'course-bscit',
        semesterNumber: 3,
        createdAt: DateTime.utc(2026, 12, 1),
      );
      final studentUser = User(
        id: 'user-student-demo',
        email: 'student@demo.sies.edu',
        fullName: 'Aarav Mehta',
        role: AppRole.student,
        departmentId: 'dept-bscit',
        createdAt: DateTime.utc(2026, 12, 1),
      );
      const notice = <String, dynamic>{};
      expect(NoticeService.isVisible(notice, [], studentUser, student: student), isTrue);
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'all'},
          ],
          studentUser,
          student: student,
        ),
        isTrue,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'role', 'target_id': 'student'},
          ],
          studentUser,
          student: student,
        ),
        isTrue,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'role', 'target_id': 'teacher'},
          ],
          studentUser,
          student: student,
        ),
        isFalse,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'course', 'target_id': 'course-bscit'},
          ],
          studentUser,
          student: student,
        ),
        isTrue,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'course', 'target_id': 'course-bcom'},
          ],
          studentUser,
          student: student,
        ),
        isFalse,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'division', 'target_id': 'div-bscit-a'},
          ],
          studentUser,
          student: student,
        ),
        isTrue,
      );
      expect(
        NoticeService.isVisible(
          notice,
          [
            {'target_type': 'department', 'target_id': 'dept-bscit'},
          ],
          studentUser,
          student: student,
        ),
        isTrue,
      );
    });
  });
}
