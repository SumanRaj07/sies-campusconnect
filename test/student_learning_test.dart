import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/assignment_service.dart';
import 'package:sies_campusconnect/services/event_service.dart';
import 'package:sies_campusconnect/services/exam_service.dart';
import 'package:sies_campusconnect/services/feedback_service.dart';
import 'package:sies_campusconnect/services/leave_service.dart';

final _teacher = User(
  id: 'user-teacher-demo',
  email: 'teacher@demo.sies.edu',
  fullName: 'Prof. Sunil Nair',
  role: AppRole.teacher,
  departmentId: 'dept-bscit',
  createdAt: DateTime.utc(2026, 1, 1),
);

final _studentUser = User(
  id: 'user-student-demo',
  email: 'student@demo.sies.edu',
  fullName: 'Aarav Mehta',
  role: AppRole.student,
  departmentId: 'dept-bscit',
  createdAt: DateTime.utc(2026, 1, 1),
);

final _hod = User(
  id: 'user-hod-demo',
  email: 'hod@demo.sies.edu',
  fullName: 'Prof. Kavita Iyer',
  role: AppRole.hod,
  departmentId: 'dept-bcom',
  createdAt: DateTime.utc(2026, 1, 1),
);

final _principal = User(
  id: 'user-principal-demo',
  email: 'principal@demo.sies.edu',
  fullName: 'Dr. Ananya Deshmukh',
  role: AppRole.principal,
  createdAt: DateTime.utc(2026, 1, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ExamService grades', () {
    test('grade bands follow the 10-point scale', () {
      expect(ExamService.gradeFor(85, 40), 'O');
      expect(ExamService.gradeFor(75, 40), 'A+');
      expect(ExamService.gradeFor(65, 40), 'A');
      expect(ExamService.gradeFor(57, 40), 'B+');
      expect(ExamService.gradeFor(52, 40), 'B');
      expect(ExamService.gradeFor(47, 40), 'C');
      expect(ExamService.gradeFor(42, 40), 'D');
      expect(ExamService.gradeFor(39, 40), 'F');
    });

    test('below the passing percentage the grade is F', () {
      expect(ExamService.gradeFor(45, 50), 'F');
      expect(ExamService.gradeFor(50, 50), 'B');
    });

    test('grade points map correctly', () {
      expect(ExamService.gradePointFor('O'), 10);
      expect(ExamService.gradePointFor('A+'), 9);
      expect(ExamService.gradePointFor('F'), 0);
      expect(ExamService.gradePointFor('Pending'), 0);
    });

    test('SGPA weights grades by credits', () {
      final sgpa = ExamService.sgpa([
        {'grade': 'O', 'credits': 2},
        {'grade': 'A', 'credits': 3},
        {'grade': 'B', 'credits': 2},
      ]);
      // (10*2 + 8*3 + 6*2) / 7 = 56/7 = 8.0
      expect(sgpa, closeTo(8.0, 0.001));
      expect(ExamService.sgpa([]), isNull);
      expect(ExamService.sgpa([{'grade': 'O', 'credits': 0}]), isNull);
    });

    test('CGPA weights semesters by credits', () {
      final cgpa = ExamService.cgpa([
        {'sgpa': 8.0, 'credits': 20},
        {'sgpa': 9.0, 'credits': 10},
      ]);
      expect(cgpa, closeTo(8.333, 0.001));
      expect(ExamService.cgpa([]), isNull);
    });

    test('autoEvaluate scores only objective questions', () {
      final questions = [
        {
          'id': 'q1',
          'question_type': 'mcq',
          'correct_answer': 'def',
          'marks': 2,
        },
        {
          'id': 'q2',
          'question_type': 'true_false',
          'correct_answer': 'False',
          'marks': 2,
        },
        {
          'id': 'q3',
          'question_type': 'short_answer',
          'correct_answer': null,
          'marks': 6,
        },
      ];
      expect(
        ExamService.autoEvaluate(questions, {
          'q1': 'def',
          'q2': 'False',
          'q3': 'anything',
        }),
        4,
      );
      expect(
        ExamService.autoEvaluate(questions, {
          'q1': 'func',
          'q2': 'False',
        }),
        2,
      );
      // Case-insensitive matching.
      expect(
        ExamService.autoEvaluate(questions, {
          'q1': 'DEF',
          'q2': 'false',
        }),
        4,
      );
    });
  });

  group('FeedbackService privacy', () {
    test('anonymous token is stable per student+form, differs per student', () {
      final a1 = FeedbackService.anonymousToken('stu-1', 'form-1');
      final a2 = FeedbackService.anonymousToken('stu-1', 'form-1');
      final b = FeedbackService.anonymousToken('stu-2', 'form-1');
      final c = FeedbackService.anonymousToken('stu-1', 'form-2');
      expect(a1, a2);
      expect(a1, isNot(b));
      expect(a1, isNot(c));
      expect(a1.contains('stu-1'), isFalse);
    });

    test('formReport averages ratings and never exposes identities', () {
      final questions = [
        {'id': 'q1', 'question_text': 'Clear?', 'question_type': 'rating'},
        {'id': 'q2', 'question_text': 'Comments?', 'question_type': 'text'},
      ];
      final responses = [
        {
          'question_id': 'q1',
          'rating_value': 5,
          'anonymous_token': 'tok-1',
        },
        {
          'question_id': 'q1',
          'rating_value': 3,
          'anonymous_token': 'tok-2',
        },
        {
          'question_id': 'q2',
          'text_value': 'More examples please.',
          'anonymous_token': 'tok-1',
        },
      ];
      final report = FeedbackService.formReport(
        questions: questions,
        responses: responses,
      );
      expect(report['respondent_count'], 2);
      expect(report['overall_average'], 4.0);
      final perQuestion =
          report['per_question'] as List<Map<String, dynamic>>;
      expect(perQuestion[0]['average'], 4.0);
      expect(perQuestion[0]['count'], 2);
      expect(
        (perQuestion[1]['comments'] as List).single,
        'More examples please.',
      );
    });

    test('isOpenNow respects the feedback period', () {
      final now = DateTime.utc(2026, 12, 8, 12);
      expect(
        FeedbackService.isOpenNow({
          'is_active': true,
          'opens_at': '2026-12-01T00:00:00.000Z',
          'closes_at': '2026-12-20T00:00:00.000Z',
        }, now),
        isTrue,
      );
      expect(
        FeedbackService.isOpenNow({'is_active': false}, now),
        isFalse,
      );
      expect(
        FeedbackService.isOpenNow({
          'is_active': true,
          'closes_at': '2026-12-01T00:00:00.000Z',
        }, now),
        isFalse,
      );
    });
  });

  group('LeaveService workflow', () {
    test('leaveDays is inclusive and principal approval is over 3 days', () {
      expect(
        LeaveService.leaveDays(
          DateTime.utc(2026, 12, 21),
          DateTime.utc(2026, 12, 23),
        ),
        3,
      );
      expect(LeaveService.requiresPrincipalApproval(3), isFalse);
      expect(LeaveService.requiresPrincipalApproval(4), isTrue);
    });

    test('short faculty leave is decided by the HOD alone', () async {
      final leave = await LeaveService.instance.applyLeave(
        applicant: _teacher,
        leaveType: 'casual',
        startDate: DateTime.utc(2027, 1, 4),
        endDate: DateTime.utc(2027, 1, 5),
        reason: 'Test short leave',
      );
      final decided = await LeaveService.instance.reviewLeave(
        reviewer: _hod,
        leave: leave,
        decision: 'approved',
        note: 'Approved.',
      );
      expect(decided['status'], 'approved');
      expect(decided['review_stage'], 'done');
    });

    test('long faculty leave goes to the Principal after HOD approval',
        () async {
      final leave = await LeaveService.instance.applyLeave(
        applicant: _teacher,
        leaveType: 'earned',
        startDate: DateTime.utc(2027, 2, 1),
        endDate: DateTime.utc(2027, 2, 5),
        reason: 'Test long leave',
      );
      final afterHod = await LeaveService.instance.reviewLeave(
        reviewer: _hod,
        leave: leave,
        decision: 'approved',
      );
      expect(afterHod['status'], 'pending');
      expect(afterHod['review_stage'], 'principal');
      final afterPrincipal = await LeaveService.instance.reviewLeave(
        reviewer: _principal,
        leave: afterHod,
        decision: 'approved',
      );
      expect(afterPrincipal['status'], 'approved');
      expect(afterPrincipal['review_stage'], 'done');
    });
  });

  group('AssignmentService flow', () {
    test('create, submit, grade and report', () async {
      final service = AssignmentService.instance;
      final assignment = await service.createAssignment(
        createdBy: _teacher,
        title: 'Test Assignment',
        description: 'For tests only.',
        subjectId: 'subj-ds',
        divisionId: 'div-bscit-a',
        dueAt: DateTime.now().add(const Duration(days: 5)),
        totalMarks: 20,
      );
      final submission = await service.submitAssignment(
        submittedBy: _studentUser,
        assignmentId: assignment['id'] as String,
        studentId: 'student-demo-001',
        fileName: 'test.pdf',
        textAnswer: 'My answer.',
      );
      expect(submission['student_id'], 'student-demo-001');
      final graded = await service.gradeSubmission(
        gradedBy: _teacher,
        submission: submission,
        assignment: assignment,
        marks: 17,
        feedback: 'Well done.',
      );
      expect(graded['marks_obtained'], 17);
      final counts = await service.countsFor(assignment['id'] as String);
      expect(counts['submitted'], 1);
      expect(counts['graded'], 1);
      expect(counts['pending'], 3); // 4 BSc IT students, 1 submitted
      expect(
        AssignmentService.isLate(
          {'submitted_at': '2026-12-01T10:00:00.000Z'},
          {'due_at': '2026-12-02T10:00:00.000Z'},
        ),
        isFalse,
      );
      expect(
        AssignmentService.isLate(
          {'submitted_at': '2026-12-03T10:00:00.000Z'},
          {'due_at': '2026-12-02T10:00:00.000Z'},
        ),
        isTrue,
      );
    });

    test('invalid assignment data is rejected', () async {
      final service = AssignmentService.instance;
      await expectLater(
        service.createAssignment(
          createdBy: _teacher,
          title: '  ',
          description: '',
          subjectId: 'subj-ds',
          divisionId: 'div-bscit-a',
          dueAt: DateTime.now().add(const Duration(days: 1)),
          totalMarks: 10,
        ),
        throwsArgumentError,
      );
      await expectLater(
        service.createAssignment(
          createdBy: _teacher,
          title: 'Past due',
          description: '',
          subjectId: 'subj-ds',
          divisionId: 'div-bscit-a',
          dueAt: DateTime.now().subtract(const Duration(days: 1)),
          totalMarks: 10,
        ),
        throwsArgumentError,
      );
    });
  });

  group('ExamService online flow', () {
    test('online exam: auto-evaluate, then descriptive evaluation', () async {
      final service = ExamService.instance;
      final exam = await service.createExamination(
        createdBy: _teacher,
        title: 'Test Online Quiz',
        examType: 'online',
        subjectId: 'subj-python',
        divisionId: 'div-bscit-a',
        academicYearId: 'ay-2026-27',
        totalMarks: 10,
        passingMarks: 4,
        durationMinutes: 20,
        scheduledAt: DateTime.now().add(const Duration(days: 1)),
      );
      await service.addQuestion(
        createdBy: _teacher,
        examinationId: exam['id'] as String,
        questionText: 'Which keyword defines a function?',
        questionType: 'mcq',
        options: ['func', 'def', 'define'],
        correctAnswer: 'def',
        marks: 2,
      );
      await service.addQuestion(
        createdBy: _teacher,
        examinationId: exam['id'] as String,
        questionText: 'Explain a list comprehension.',
        questionType: 'short_answer',
        marks: 6,
      );
      final questions = await service.questionsForExam(
        exam['id'] as String,
      );
      expect(questions.length, 2);
      final submission = await service.submitOnlineExam(
        submittedBy: _studentUser,
        exam: exam,
        studentId: 'student-demo-001',
        answers: {
          questions[0]['id'] as String: 'def',
          questions[1]['id'] as String: '[x for x in range(5)]',
        },
      );
      expect(submission['auto_marks'], 2);
      final evaluated = await service.evaluateDescriptive(
        evaluatedBy: _teacher,
        submission: submission,
        exam: exam,
        marksByQuestionId: {questions[1]['id'] as String: 5},
      );
      expect(evaluated['descriptive_marks'], 5);
      final results = await service.resultsForExam(exam['id'] as String);
      expect(results.single['marks_obtained'], 7);
      expect(results.single['grade'], 'A+'); // 7/10 = 70%
      // A second attempt is refused.
      await expectLater(
        service.submitOnlineExam(
          submittedBy: _studentUser,
          exam: exam,
          studentId: 'student-demo-001',
          answers: {},
        ),
        throwsStateError,
      );
    });

    test('marks entry validates the range and computes the grade',
        () async {
      final service = ExamService.instance;
      final exam = await service.createExamination(
        createdBy: _teacher,
        title: 'Test Internal',
        examType: 'internal',
        subjectId: 'subj-ds',
        divisionId: 'div-bscit-a',
        academicYearId: 'ay-2026-27',
        totalMarks: 30,
        passingMarks: 12,
        scheduledAt: DateTime.now().add(const Duration(days: 1)),
      );
      final result = await service.enterMarks(
        enteredBy: _teacher,
        exam: exam,
        studentId: 'student-demo-002',
        marks: 24,
      );
      expect(result['grade'], 'O');
      await expectLater(
        service.enterMarks(
          enteredBy: _teacher,
          exam: exam,
          studentId: 'student-demo-002',
          marks: 31,
        ),
        throwsArgumentError,
      );
    });

    test('mark sheet PDF builds non-empty bytes', () async {
      final bytes = await ExamService.instance.buildMarkSheetPdf(
        studentName: 'Aarav Mehta',
        rollNumber: 'BSCIT-2026-001',
        courseName: 'BSc Information Technology',
        examTitle: 'Internal Examination — Data Structures',
        academicYearLabel: '2026-27',
        rows: [
          {
            'subject': 'Data Structures',
            'total_marks': 30,
            'marks_obtained': 24,
            'grade': 'O',
          },
        ],
        sgpaValue: 9.5,
      );
      expect(bytes.isNotEmpty, isTrue);
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    });

    test('flagging is human review only — decision is recorded', () async {
      final service = ExamService.instance;
      final exams = await service.examinationsFor(_teacher);
      final online = exams.firstWhere(
        (e) => e['exam_type'] == 'online',
      );
      final submissions = await service.submissionsForExam(
        online['id'] as String,
      );
      expect(submissions, isNotEmpty);
      final flagged = await service.flagSubmission(
        flaggedBy: _teacher,
        submission: submissions.first,
        note: 'Answers were submitted very quickly — please review.',
      );
      expect(flagged['flagged_for_review'], isTrue);
      expect(flagged['review_status'], 'pending');
      final reviewed = await service.reviewSubmission(
        reviewedBy: _teacher,
        submission: flagged,
        decision: 'cleared',
        note: 'Reviewed the answers — no issue found.',
      );
      expect(reviewed['review_status'], 'cleared');
      expect(reviewed['flagged_for_review'], isFalse);
    });
  });

  group('EventService flow', () {
    test('create, publish as notice, register, attend, certificate',
        () async {
      final service = EventService.instance;
      final event = await service.createEvent(
        createdBy: _teacher,
        title: 'Test Workshop',
        description: 'For tests only.',
        eventType: 'workshop',
        venue: 'Seminar Hall',
        startsAt: DateTime.now().add(const Duration(days: 2)),
        publishNow: false,
      );
      expect(event['is_published'], isFalse);
      await service.publishEvent(event: event, publishedBy: _teacher);
      await service.register(event: event, user: _studentUser);
      expect(
        await service.certificateFor(
          eventId: event['id'] as String,
          userId: _studentUser.id,
        ),
        isNull, // no attendance yet
      );
      await service.markAttendance(
        markedBy: _teacher,
        eventId: event['id'] as String,
        userId: _studentUser.id,
        status: 'present',
      );
      final certificate = await service.certificateFor(
        eventId: event['id'] as String,
        userId: _studentUser.id,
      );
      expect(certificate, isNotNull);
      expect(certificate!['participant_name'], 'Aarav Mehta');
      final counts = await service.countsFor(event['id'] as String);
      expect(counts['registered'], 1);
      expect(counts['attended'], 1);
      await expectLater(
        service.register(event: event, user: _studentUser),
        throwsStateError,
      );
    });
  });

  group('FeedbackService flow', () {
    test('anonymous responses store no student identity', () async {
      final service = FeedbackService.instance;
      final form = await service.createForm(
        createdBy: _hod,
        title: 'Test Feedback',
        description: 'For tests only.',
        teacherId: 'teacher-demo-001',
        subjectId: 'subj-ds',
        academicYearId: 'ay-2026-27',
        isAnonymous: true,
        questions: [
          {'question_text': 'Clear?', 'question_type': 'rating'},
          {'question_text': 'Comments?', 'question_type': 'text'},
        ],
      );
      final questions = await service.questionsFor(form['id'] as String);
      expect(questions.length, 2);
      await service.submitResponse(
        submittedBy: _studentUser,
        form: form,
        studentId: 'student-demo-001',
        answers: {
          questions[0]['id'] as String: {'rating': 5},
          questions[1]['id'] as String: {'text': 'Great teaching.'},
        },
      );
      final responses = await service.responsesFor(form['id'] as String);
      expect(responses.length, 2);
      for (final r in responses) {
        expect(r['student_id'], isNull);
        expect(r['anonymous_token'], isNotNull);
      }
      expect(
        await service.hasSubmitted(
          formId: form['id'] as String,
          studentId: 'student-demo-001',
          isAnonymous: true,
        ),
        isTrue,
      );
    });
  });
}
