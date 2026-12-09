import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Report generation for SIES CampusConnect.
///
/// Pure builders: the Reports page fetches the records, this service
/// turns them into a CSV string or a PDF document. Nothing here touches
/// the database, so the builders are unit-testable. Files are saved by
/// the page (file_picker save dialog); this service only builds bytes.
class ReportService {
  ReportService._();
  static final ReportService instance = ReportService._();

  /// The 16 report types the Reports page offers.
  static const Map<String, String> reportTypes = {
    'student_directory': 'Student Directory',
    'faculty_directory': 'Faculty Directory',
    'attendance': 'Attendance Report',
    'subject_attendance': 'Subject-wise Attendance',
    'monthly_attendance': 'Monthly Attendance',
    'low_attendance': 'Low Attendance List (< 75%)',
    'examination_results': 'Examination Results',
    'mark_sheets': 'Mark Sheets',
    'department': 'Department Report',
    'syllabus_completion': 'Syllabus Completion',
    'admission': 'Admission Report',
    'fees': 'Fees Collection Report',
    'faculty_feedback': 'Faculty Feedback Summary',
    'event_attendance': 'Event Attendance',
    'assignment_submissions': 'Assignment Submissions',
    'faculty_logbook': 'Faculty Logbook',
  };

  static String fileNameFor(String type, String extension) {
    final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
    return 'sies-$type-$stamp.$extension';
  }

  /// Builds CSV text from headers + rows. Pure.
  static String buildCsv(List<String> headers, List<List<String>> rows) {
    return const ListToCsvConverter().convert([headers, ...rows]);
  }

  /// Builds a simple professional PDF: title header, subtitle line and
  /// a table. Pure (returns the document bytes).
  static Future<Uint8List> buildPdf({
    required String title,
    required String subtitle,
    required List<String> headers,
    required List<List<String>> rows,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'SIES College of Commerce and Economics',
              style: pw.TextStyle(
                fontSize: 16,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              title,
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(subtitle.replaceAll('\u2022', '|'), style: const pw.TextStyle(fontSize: 10)),
            pw.Divider(),
          ],
        ),
        footer: (context) => pw.Text(
          'Generated ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.now())} '
          '| Page ${context.pageNumber} of ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9),
        ),
        build: (context) => [
          if (rows.isEmpty)
            pw.Text(
              'No records match the selected filters.',
              style: const pw.TextStyle(fontSize: 11),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: headers,
              data: rows,
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                fontSize: 10,
              ),
              cellStyle: const pw.TextStyle(fontSize: 10),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFF4C84A),
              ),
              cellAlignment: pw.Alignment.centerLeft,
            ),
          pw.SizedBox(height: 12),
          pw.Text(
            '${rows.length} record(s).',
            style: const pw.TextStyle(fontSize: 10),
          ),
        ],
      ),
    );
    return doc.save();
  }

  /// Printable student ID card as a one-page PDF. Pure.
  static Future<Uint8List> buildIdCardPdf({
    required String fullName,
    required String rollNumber,
    required String courseName,
    required String divisionName,
    required String semesterLabel,
    required String guardianName,
    required String admissionStatus,
  }) async {
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (context) => pw.Center(
          child: pw.Container(
            width: 340,
            padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 2),
              borderRadius: pw.BorderRadius.circular(12),
            ),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'SIES College of Commerce and Economics',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'STUDENT IDENTITY CARD',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Divider(),
                _idRow('Name', fullName),
                _idRow('Roll No.', rollNumber),
                _idRow('Course', courseName),
                _idRow('Division', divisionName),
                _idRow('Semester', semesterLabel),
                _idRow('Guardian', guardianName),
                _idRow('Status', admissionStatus),
                pw.SizedBox(height: 12),
                pw.Text(
                  'This card is issued by SIES College of Commerce and '
                  'Economics, Mumbai.',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return doc.save();
  }

  static pw.Widget _idRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        children: [
          pw.SizedBox(
            width: 90,
            child: pw.Text(
              label,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11),
            ),
          ),
          pw.Expanded(child: pw.Text(value, style: const pw.TextStyle(fontSize: 11))),
        ],
      ),
    );
  }

  /// Printable fee receipt as a one-page PDF. Pure.
  static Future<Uint8List> buildReceiptPdf({
    required String receiptNumber,
    required String studentName,
    required String rollNumber,
    required double amount,
    required String paymentMode,
    required String? transactionRef,
    required DateTime paidAt,
    required String recordedBy,
    required double totalDue,
    required double totalPaid,
  }) async {
    final money = NumberFormat.currency(locale: 'en_IN', symbol: 'Rs ');
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'SIES College of Commerce and Economics',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'FEE RECEIPT — $receiptNumber',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'Manual payment record. No payment gateway is connected.',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Divider(),
            _idRow('Student', studentName),
            _idRow('Roll No.', rollNumber),
            _idRow('Amount paid', money.format(amount)),
            _idRow('Payment mode', paymentMode),
            if (transactionRef != null && transactionRef.isNotEmpty)
              _idRow('Reference', transactionRef),
            _idRow(
              'Paid on',
              DateFormat('d MMM yyyy, h:mm a').format(paidAt),
            ),
            _idRow('Recorded by', recordedBy),
            pw.Divider(),
            _idRow('Total fee due', money.format(totalDue)),
            _idRow('Total paid (incl. this receipt)', money.format(totalPaid)),
            _idRow(
              'Balance outstanding',
              money.format(totalDue - totalPaid),
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }
}
