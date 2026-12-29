import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/generated/app_localizations.dart';

/// Kinds of failures the UI knows how to explain to the user.
enum AppErrorKind {
  lowStorage,
  corruptFile,
  missingFile,
  ocrFailed,

  /// A PDF that needs a password to be opened.
  pdfLocked,

  /// The chosen file is not a backup made by this app.
  invalidBackup,

  /// The backup is protected and no password was given.
  backupLocked,

  /// The password does not open the backup.
  backupWrongPassword,
  generic,
}

/// An error with a user friendly, localized explanation.
class AppException implements Exception {
  const AppException(this.kind, [this.cause]);

  final AppErrorKind kind;
  final Object? cause;

  /// Maps any error to an [AppException] so screens can show a clear message.
  factory AppException.from(Object error) {
    if (error is AppException) return error;
    if (error is FileSystemException) {
      // errno 28 = ENOSPC (no space left on device) on Android and iOS.
      final code = error.osError?.errorCode;
      if (code == 28) return AppException(AppErrorKind.lowStorage, error);
      if (code == 2) return AppException(AppErrorKind.missingFile, error);
    }
    if (error is PlatformException) {
      if (error.message?.toLowerCase().contains('no space') ?? false) {
        return AppException(AppErrorKind.lowStorage, error);
      }
      if (error.code == 'pdf_locked') return AppException(AppErrorKind.pdfLocked, error);
      if (error.code == 'pdf_invalid') return AppException(AppErrorKind.corruptFile, error);
    }
    return AppException(AppErrorKind.generic, error);
  }

  String message(AppLocalizations l10n) => switch (kind) {
        AppErrorKind.lowStorage => l10n.errorLowStorage,
        AppErrorKind.corruptFile => l10n.errorCorruptFile,
        AppErrorKind.missingFile => l10n.documentMissing,
        AppErrorKind.ocrFailed => l10n.ocrFailed,
        AppErrorKind.pdfLocked => l10n.errorPdfLocked,
        AppErrorKind.invalidBackup => l10n.backupInvalid,
        AppErrorKind.backupLocked => l10n.backupLocked,
        AppErrorKind.backupWrongPassword => l10n.backupWrongPassword,
        AppErrorKind.generic => l10n.errorGeneric,
      };

  @override
  String toString() => 'AppException($kind, $cause)';
}
