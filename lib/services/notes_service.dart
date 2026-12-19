import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';

/// Notes sharing: upload PDF / DOC / DOCX / PPT / images, organised by
/// subject and semester, with download counts and faculty-only publish.
class NotesService {
  NotesService._();
  static final NotesService instance = NotesService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;

  /// File extensions the picker accepts.
  static const List<String> allowedExtensions = [
    'pdf',
    'doc',
    'docx',
    'ppt',
    'pptx',
    'png',
    'jpg',
    'jpeg',
  ];

  /// True when [fileName]'s extension is one of [allowedExtensions].
  static bool isSupportedFile(String fileName) {
    final lower = fileName.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot < 0) return false;
    return allowedExtensions.contains(lower.substring(dot + 1));
  }

  /// Human-readable size, e.g. `1.2 MB`.
  static String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<List<Map<String, dynamic>>> materials({
    String? subjectId,
    String? uploadedBy,
  }) async {
    final rows = await _db.fetchAll(
      'study_materials',
      orderBy: 'created_at',
      ascending: false,
    );
    return rows.where((r) {
      if (subjectId != null && r['subject_id'] != subjectId) return false;
      if (uploadedBy != null && r['uploaded_by'] != uploadedBy) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Picks a file with the system picker (file_picker 10.3.10) and
  /// stores it as a study material. Only teachers, HODs, the Principal
  /// and administrators may publish.
  ///
  /// The file bytes are copied into the app's documents folder so the
  /// note can be downloaded again on this device; [file_url] holds that
  /// local path. On web there is no local file store, so the row is
  /// saved with the file name only and downloads report that.
  Future<Map<String, dynamic>> uploadNote({
    required User uploadedBy,
    required String title,
    String? description,
    String? subjectId,
  }) async {
    if (uploadedBy.role != AppRole.teacher &&
        uploadedBy.role != AppRole.hod &&
        uploadedBy.role != AppRole.principal &&
        uploadedBy.role != AppRole.administrator) {
      throw StateError('Only faculty and administrators can publish notes.');
    }
    if (title.trim().isEmpty) {
      throw StateError('A title is required for the note.');
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) {
      throw StateError('No file was selected.');
    }
    final file = result.files.single;
    if (!isSupportedFile(file.name)) {
      throw StateError(
        'Unsupported file type. Use PDF, DOC, DOCX, PPT or an image.',
      );
    }
    var storedPath = '';
    if (!kIsWeb && file.path != null) {
      storedPath = await _storeLocalCopy(file.path!, file.name);
    } else if (kIsWeb && file.bytes != null) {
      storedPath = await _storeLocalBytes(file.bytes!, file.name);
    }
    final saved = await _db.insert('study_materials', {
      'title': title.trim(),
      'description': description?.trim(),
      'subject_id': subjectId,
      'uploaded_by': uploadedBy.id,
      'file_url': storedPath.isEmpty ? 'local://${file.name}' : storedPath,
      'file_name': file.name,
      'file_size_bytes': file.size,
      'download_count': 0,
    });
    await _audit.logChange(
      user: uploadedBy,
      recordType: 'study_materials',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: {
        'title': title.trim(),
        'subject_id': subjectId,
        'file_name': file.name,
        'file_size_bytes': file.size,
      },
    );
    return saved;
  }

  Future<String> _storeLocalCopy(String sourcePath, String fileName) async {
    final dir = await getApplicationDocumentsDirectory();
    final notesDir = Directory('${dir.path}/notes');
    await notesDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final target = File('${notesDir.path}/${stamp}_$fileName');
    await File(sourcePath).copy(target.path);
    return target.path;
  }

  Future<String> _storeLocalBytes(Uint8List bytes, String fileName) async {
    final dir = await getApplicationDocumentsDirectory();
    final notesDir = Directory('${dir.path}/notes');
    await notesDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final target = File('${notesDir.path}/${stamp}_$fileName');
    await target.writeAsBytes(bytes);
    return target.path;
  }

  /// Downloads a note: increments its download count, then asks the
  /// user where to save a copy (system save dialog). Returns false when
  /// the stored file is not available on this device.
  Future<bool> downloadNote({
    required User downloadedBy,
    required String materialId,
  }) async {
    final row = await _db.fetchById('study_materials', materialId);
    if (row == null) throw StateError('Note not found.');
    final fileUrl = row['file_url'] as String? ?? '';
    if (fileUrl.isEmpty || fileUrl.startsWith('local://')) {
      return false;
    }
    final source = File(fileUrl);
    if (!await source.exists()) return false;
    final bytes = await source.readAsBytes();
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save note',
      fileName: row['file_name'] as String? ?? 'note',
    );
    if (savePath == null) return false;
    await File(savePath).writeAsBytes(bytes);
    final count = (row['download_count'] as num?)?.toInt() ?? 0;
    await _db.update('study_materials', materialId, {
      'download_count': count + 1,
    });
    await _audit.logChange(
      user: downloadedBy,
      recordType: 'study_materials',
      recordId: materialId,
      action: 'download',
      newValue: {'download_count': count + 1},
    );
    return true;
  }

  /// Deletes a note and its stored file copy. Only the uploader, an
  /// administrator or the Principal may delete.
  Future<void> deleteNote({
    required User deletedBy,
    required String materialId,
  }) async {
    final row = await _db.fetchById('study_materials', materialId);
    if (row == null) throw StateError('Note not found.');
    final isOwner = row['uploaded_by'] == deletedBy.id;
    if (!isOwner &&
        deletedBy.role != AppRole.administrator &&
        deletedBy.role != AppRole.principal) {
      throw StateError(
        'Only the uploader or an administrator can delete '
        'this note.',
      );
    }
    await _db.delete('study_materials', materialId);
    final fileUrl = row['file_url'] as String? ?? '';
    if (fileUrl.isNotEmpty && !fileUrl.startsWith('local://')) {
      try {
        await File(fileUrl).delete();
      } on Exception {
        // The row is gone; a stale file copy is harmless.
      }
    }
    await _audit.logChange(
      user: deletedBy,
      recordType: 'study_materials',
      recordId: materialId,
      action: 'delete',
      oldValue: row,
    );
  }
}
