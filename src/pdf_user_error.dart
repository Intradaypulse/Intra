import 'dart:io';

import 'pdf_password_dialog.dart';
import 'pdf_service.dart' show PdfOperationCancelled;

/// Convert common typed failures to actionable, non-sensitive UI copy.
/// Never display the raw exception, file path, supplied password, or engine
/// message. Callers provide an operation-specific recovery suggestion.
String friendlyPdfError(Object error, String fallback) {
  if (error is PdfOperationCancelled) return 'Operation cancelled.';
  switch (pdfPasswordFailure(error)) {
    case PdfPasswordFailure.required:
      return 'This PDF is password-protected. Enter its password and try again.';
    case PdfPasswordFailure.wrong:
      return 'The PDF password is incorrect. Check it and try again.';
    case null:
      break;
  }
  if (error is FileSystemException) {
    switch (error.osError?.errorCode) {
      case 28:
        return 'Not enough storage. Free some space and try again.';
      case 13:
      case 1:
        return 'File access was denied. Choose the PDF again or check storage access.';
      case 2:
        return 'This file is no longer available. Choose it again.';
    }
  }
  return fallback;
}
