import 'dart:io';

import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../native/hes_native.dart';

/// Reads documents (PDFs via Syncfusion, images via offline ML Kit OCR, and plain text/Markdown/CSV/JSON files)
/// completely offline so every HES brain (even text-only or local 1.2B–3B models) can read pages, receipts and chats.
class DocumentReader {
  static const maxChars = 16000;

  static bool isImage(String path) => RegExp(r'\.(png|jpe?g|webp|gif|bmp)$', caseSensitive: false).hasMatch(path);
  static bool isPdf(String path) => path.toLowerCase().endsWith('.pdf');
  static bool isText(String path) => RegExp(r'\.(txt|md|markdown|json|csv|tsv|log|yaml|yml|xml|html|dart|py|js|ts|sh)$', caseSensitive: false).hasMatch(path);

  /// Extracts readable text from [path]. Never throws; returns empty string when nothing can be read.
  static Future<({String kind, String text, String error})> read(String path) async {
    final f = File(path);
    if (!f.existsSync()) return (kind: 'missing', text: '', error: 'File not found: $path');
    if (isPdf(path)) return _readPdf(f);
    if (isText(path)) return _readText(f);
    if (isImage(path)) return _readImage(path);
    // Unknown extension: try OCR first, then UTF-8 text.
    final ocr = await _readImage(path);
    if (ocr.text.isNotEmpty) return ocr;
    return _readText(f);
  }

  static Future<({String kind, String text, String error})> _readPdf(File f) async {
    try {
      final bytes = await f.readAsBytes();
      final doc = PdfDocument(inputBytes: bytes);
      final pages = doc.pages.count;
      final extractor = PdfTextExtractor(doc);
      final text = extractor.extractText().trim();
      doc.dispose();
      final clipped = text.length > maxChars ? '${text.substring(0, maxChars)}\n…[truncated from ${text.length} chars, $pages pages]' : text;
      return (kind: 'pdf ($pages page${pages == 1 ? '' : 's'})', text: clipped, error: '');
    } catch (e) {
      return (kind: 'pdf', text: '', error: 'Could not read PDF: $e');
    }
  }

  static Future<({String kind, String text, String error})> _readText(File f) async {
    try {
      final raw = await f.readAsString();
      final text = raw.trim();
      final clipped = text.length > maxChars ? '${text.substring(0, maxChars)}\n…[truncated]' : text;
      return (kind: 'text', text: clipped, error: '');
    } catch (e) {
      return (kind: 'text', text: '', error: 'Could not read text file: $e');
    }
  }

  static Future<({String kind, String text, String error})> _readImage(String path) async {
    try {
      final res = await HesNative.ocrImage(path);
      final text = '${res['text'] ?? ''}'.trim();
      final err = res['ok'] == true ? '' : '${res['error'] ?? ''}';
      final clipped = text.length > maxChars ? '${text.substring(0, maxChars)}\n…[truncated]' : text;
      return (kind: 'image_ocr', text: clipped, error: err);
    } catch (e) {
      return (kind: 'image_ocr', text: '', error: '$e');
    }
  }

  /// Captures the live phone screen and extracts its text offline via ML Kit OCR.
  static Future<({String text, List<Map<String, dynamic>> blocks, String error})> readScreen() async {
    final res = await HesNative.ocrScreen();
    final blocks = ((res['blocks'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return (
      text: '${res['text'] ?? ''}'.trim(),
      blocks: blocks,
      error: res['ok'] == true ? '' : '${res['error'] ?? 'Screen OCR failed'}',
    );
  }
}
