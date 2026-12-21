import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'always_on_api_client.dart';
import 'pdf_extractor_service.dart';

class PdfAiTextResult {
  final bool usedAi;
  final String model;
  final String title;
  final String description;
  final String formattedBody;
  final String keyVerses;
  final String heroVerse;
  final String heroVerseRef;
  final String introSummary;

  const PdfAiTextResult({
    this.usedAi = false,
    this.model = '',
    this.title = '',
    this.description = '',
    this.formattedBody = '',
    this.keyVerses = '',
    this.heroVerse = '',
    this.heroVerseRef = '',
    this.introSummary = '',
  });
}

/// Calls ALIVE Always-On Core API (`POST /api/admin/extract-format-pdf`) powered
/// by Google Gemini AI to refine extracted PDF/TXT content (or OCR scanned PDFs
/// via base64 when local Syncfusion extraction yields no selectable text).
/// Always degrades gracefully so local `PdfExtractorService` continues working.
class PdfAiService {
  PdfAiService._();
  static final PdfAiService instance = PdfAiService._();

  Future<PdfAiTextResult?> enhanceDocument({
    required String contentType,
    String rawText = '',
    Uint8List? pdfBytes,
    String? fileName,
    String? existingTitle,
    Duration timeout = const Duration(seconds: 65),
  }) async {
    final cleanText = rawText.trim();
    String? pdfBase64;
    if (cleanText.length < 60 &&
        pdfBytes != null &&
        pdfBytes.isNotEmpty &&
        pdfBytes.length <= 7 * 1024 * 1024 &&
        (fileName?.toLowerCase().endsWith('.pdf') ?? true)) {
      pdfBase64 = base64Encode(pdfBytes);
    }

    if (cleanText.isEmpty && (pdfBase64 == null || pdfBase64.isEmpty)) {
      return null;
    }

    try {
      final resp = await AlwaysOnApiClient.instance.post(
        path: '/api/admin/extract-format-pdf',
        fallbackFunctionId: '',
        useMediaWorker: true,
        body: <String, dynamic>{
          'contentType': contentType,
          if (fileName != null && fileName.trim().isNotEmpty)
            'fileName': fileName.trim(),
          if (existingTitle != null && existingTitle.trim().isNotEmpty)
            'existingTitle': existingTitle.trim(),
          if (cleanText.isNotEmpty)
            'rawText': cleanText.length > 35000
                ? cleanText.substring(0, 35000)
                : cleanText,
          if (pdfBase64 != null) 'pdfBase64': pdfBase64,
        },
        timeout: timeout,
      );

      final data = resp.data;
      if (resp.isOk && data['ok'] == true && data['usedAi'] == true) {
        final formattedBody = data['formattedBody']?.toString().trim() ?? '';
        if (formattedBody.isEmpty) return null;
        return PdfAiTextResult(
          usedAi: true,
          model: data['model']?.toString() ?? 'gemini-3.5-flash-lite',
          title: data['title']?.toString().trim() ?? '',
          description: data['description']?.toString().trim() ?? '',
          formattedBody: formattedBody,
          keyVerses: data['keyVerses']?.toString().trim() ?? '',
          heroVerse: data['heroVerse']?.toString().trim() ?? '',
          heroVerseRef: data['heroVerseRef']?.toString().trim() ?? '',
          introSummary: data['introSummary']?.toString().trim() ?? '',
        );
      }
    } catch (e) {
      debugPrint('[PdfAiService] AI enhancement fallback: $e');
    }
    return null;
  }

  /// Combines fast on-device [PdfExtractorService] parsing with server-side
  /// Gemini AI refinement for Tracts & Interactive Study Guides.
  Future<({ExtractedTractArticle? article, bool usedAi})> enhanceTractArticle({
    required Uint8List bytes,
    required String fileName,
    ExtractedTractArticle? localArticle,
    String? fallbackTitle,
  }) async {
    final aiResult = await enhanceDocument(
      contentType: 'tract',
      rawText: localArticle?.fullFormattedBody ?? '',
      pdfBytes: bytes,
      fileName: fileName,
      existingTitle: fallbackTitle ?? localArticle?.title,
    );

    if (aiResult == null || aiResult.formattedBody.isEmpty) {
      return (article: localArticle, usedAi: false);
    }

    final resolvedTitle = aiResult.title.isNotEmpty
        ? aiResult.title
        : (localArticle?.title ??
            fallbackTitle ??
            fileName.replaceAll(RegExp(r'\.[^.]+$'), ''));
    final structured = PdfExtractorService().structureAsWordPressContent(
      aiResult.formattedBody,
      fallbackTitle: resolvedTitle,
    );

    final merged = ExtractedTractArticle(
      title: structured.title.isNotEmpty ? structured.title : resolvedTitle,
      fullFormattedBody: structured.fullFormattedBody,
      sections: structured.sections,
      headings: structured.headings,
      totalWordCount: structured.totalWordCount,
      pageCount: localArticle?.pageCount ?? structured.pageCount,
      primaryPaletteId: localArticle?.primaryPaletteId ?? structured.primaryPaletteId,
      interactiveSections: structured.interactiveSections,
      introSummary: aiResult.introSummary.isNotEmpty
          ? aiResult.introSummary
          : (aiResult.description.isNotEmpty
              ? aiResult.description
              : (localArticle?.introSummary ?? structured.introSummary)),
      introHighlight: localArticle?.introHighlight ?? structured.introHighlight,
      heroVerse: aiResult.heroVerse.isNotEmpty
          ? aiResult.heroVerse
          : (localArticle?.heroVerse ?? structured.heroVerse),
      heroVerseRef: aiResult.heroVerseRef.isNotEmpty
          ? aiResult.heroVerseRef
          : (localArticle?.heroVerseRef ?? structured.heroVerseRef),
      estimatedReadTime:
          localArticle?.estimatedReadTime ?? structured.estimatedReadTime,
      enquiryPhone: localArticle?.enquiryPhone ?? structured.enquiryPhone,
      decisionQuestions: structured.decisionQuestions.isNotEmpty
          ? structured.decisionQuestions
          : (localArticle?.decisionQuestions ?? const []),
      commitmentText:
          structured.commitmentText ?? localArticle?.commitmentText,
      lessonJson: structured.lessonJson,
      reviewNotes: localArticle?.reviewNotes ?? structured.reviewNotes,
    );

    return (article: merged, usedAi: true);
  }
}
