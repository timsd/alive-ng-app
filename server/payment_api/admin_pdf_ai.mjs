/**
 * Admin PDF Extraction & Interactive Template Formatting via Google Gemini AI.
 *
 * Accepts locally extracted PDF/TXT text OR raw PDF bytes (base64) for scanned
 * PDFs, verifies Admin / Media Leader permissions via Appwrite, and uses
 * AI extraction backend (`gemini-3.5-flash-lite` + `gemini-flash-lite-latest` backup)
 * to produce clean structured Markdown, Scripture references, and interactive
 * study sections matching `PdfExtractorService` templates.
 */

import { authorizeMediaAdmin } from './podcast_transcription.mjs';

const MAX_RAW_TEXT_CHARS = 36000;
const MAX_PDF_BASE64_CHARS = 10 * 1024 * 1024; // ~7.5 MB raw PDF

const ALLOWED_TYPES = new Set([
  'tract',
  'interactive_lesson',
  'study_guide',
  'kids_story',
  'kids_mission',
]);

function selectGeminiModels() {
  const apiKey = String(process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY || '').trim();
  if (!apiKey) return [];
  const primary =
    String(process.env.GEMINI_MODEL || process.env.GEMINI_TRANSCRIPTION_MODEL || '').trim() ||
    'gemini-3.5-flash-lite';
  const baseUrl = String(
    process.env.GEMINI_BASE_URL || 'https://generativelanguage.googleapis.com/v1beta',
  )
    .trim()
    .replace(/\/+$/, '');
  const models = primary === 'gemini-flash-lite-latest'
    ? [primary]
    : [primary, 'gemini-flash-lite-latest'];
  return models.map((model) => ({
    model,
    apiKey,
    url: `${baseUrl}/models/${encodeURIComponent(model)}:generateContent`,
  }));
}

function buildInstruction({ contentType, existingTitle, fileName, hasRawText }) {
  const safeType = ALLOWED_TYPES.has(contentType) ? contentType : 'tract';
  const commonRules = [
    'You are an editorial assistant for ALIVE Nigeria (ALIVE-NG).',
    hasRawText
      ? 'Repair broken PDF column joins, hyphenated line breaks, headers/footers, and OCR typos while preserving 100% of biblical fidelity and faithful author wording.'
      : 'Extract all readable text accurately from the attached PDF document, preserve column reading order, and clean up layout artifacts.',
    'Expand abbreviated Bible book references into clear standard names where helpful (e.g., "Rom 8:28" -> "Romans 8:28", "Ps 23:1" -> "Psalms 23:1").',
    existingTitle ? `Title hint: "${existingTitle}".` : '',
    fileName ? `Source filename: "${fileName}".` : '',
  ].filter(Boolean);

  if (safeType === 'tract' || safeType === 'interactive_lesson') {
    return [
      ...commonRules,
      'Format the content cleanly for an interactive ALIVE tract / Bible study template.',
      'Return strictly valid JSON with keys:',
      '{',
      '  "title": "Clean lesson or tract title (string)",',
      '  "description": "Concise 1-2 sentence summary (string)",',
      '  "heroVerse": "Anchor Scripture verse text if present, else empty string",',
      '  "heroVerseRef": "Anchor Scripture reference if present, else empty string",',
      '  "introSummary": "Opening overview paragraph if present, else empty string",',
      '  "formattedBody": "Full clean Markdown using # Title, ## Section Headings, > Scripture blockquotes, bullet lists, and numbered questions.",',
      '  "questions": [{"id": "q_1", "question": "Section/discussion question", "scriptureReferences": ["John 3:16"]}]',
      '}',
    ].join('\n');
  }

  return [
    ...commonRules,
    `Format cleanly as an ALIVE ${safeType.replace(/_/g, ' ')} resource in Markdown.`,
    'Return strictly valid JSON with keys:',
    '{',
    '  "title": "Clean document title (string)",',
    '  "description": "Concise 1-2 sentence summary or learning objective (string)",',
    '  "formattedBody": "Well-structured Markdown using ## Headings, clean paragraphs, bullet points, and Scripture references.",',
    '  "keyVerses": "Comma-separated key Scripture references found in the document"',
    '}',
  ].join('\n');
}

export async function handleAdminPdfEnhanceRequest({ req, res, log, error }) {
  const endpoint = (
    process.env.APPWRITE_ENDPOINT ||
    process.env.APPWRITE_FUNCTION_API_ENDPOINT ||
    'https://api.alivenigeria.org/v1'
  ).replace(/\/+$/, '');
  const projectId =
    process.env.APPWRITE_PROJECT_ID ||
    process.env.APPWRITE_FUNCTION_PROJECT_ID ||
    '6a3bef53002f5090dedf';
  const databaseId = process.env.APPWRITE_DATABASE_ID || '6a089307002e54291a32';
  const apiKey = process.env.APPWRITE_API_KEY || process.env.APPWRITE_FUNCTION_API_KEY || '';

  const isInternalAdmin = String(req?.headers?.['x-alive-internal-admin'] || '') === '1';
  const callerUserId = String(req?.headers?.['x-appwrite-user-id'] || '').trim();
  const auth = isInternalAdmin
    ? (apiKey ? { ok: true } : { ok: false, status: 500, error: 'Server Appwrite API key is not configured.' })
    : await authorizeMediaAdmin(callerUserId, endpoint, projectId, databaseId, apiKey);
  if (!auth.ok) {
    return res.json({ ok: false, error: auth.error }, auth.status);
  }

  const providers = selectGeminiModels();
  if (providers.length === 0) {
    return res.json({
      ok: false,
      fallbackRequired: true,
      error: 'GEMINI_API_KEY is not configured; using on-device PDF extractor.',
    }, 200);
  }

  let body = {};
  try {
    body = req.body ? (typeof req.body === 'string' ? JSON.parse(req.body) : req.body) : {};
  } catch {
    return res.json({ ok: false, error: 'Invalid JSON request body.' }, 400);
  }

  const contentType = String(body.contentType || 'tract').trim().toLowerCase();
  const fileName = String(body.fileName || '').trim().slice(0, 180);
  const existingTitle = String(body.existingTitle || '').trim().slice(0, 180);
  const rawText = String(body.rawText || '').trim().slice(0, MAX_RAW_TEXT_CHARS);
  const pdfBase64 = String(body.pdfBase64 || '').trim();

  if (!rawText && !pdfBase64) {
    return res.json({ ok: false, error: 'Either rawText or pdfBase64 is required.' }, 400);
  }
  if (pdfBase64.length > MAX_PDF_BASE64_CHARS) {
    return res.json({
      ok: false,
      fallbackRequired: true,
      error: 'PDF exceeds direct AI enhancement size limit; using on-device extractor.',
    }, 200);
  }

  const parts = [
    { text: buildInstruction({ contentType, existingTitle, fileName, hasRawText: rawText.length >= 60 }) },
  ];
  if (rawText.length >= 60) {
    parts.push({ text: `RAW DOCUMENT CONTENT:\n${rawText}` });
  } else if (pdfBase64) {
    parts.push({ inline_data: { mime_type: 'application/pdf', data: pdfBase64 } });
  } else {
    parts.push({ text: `RAW DOCUMENT CONTENT:\n${rawText}` });
  }

  let lastErr = null;
  for (const cfg of providers) {
    try {
      const geminiRes = await fetch(cfg.url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-goog-api-key': cfg.apiKey,
        },
        body: JSON.stringify({
          contents: [{ parts }],
          generationConfig: {
            temperature: 0.2,
            responseMimeType: 'application/json',
          },
        }),
        signal: AbortSignal.timeout(60000),
      });

      const respText = await geminiRes.text();
      if (!geminiRes.ok) {
        lastErr = new Error(`Gemini (${cfg.model}) HTTP ${geminiRes.status}: ${respText.slice(0, 240)}`);
        if (geminiRes.status === 503 || geminiRes.status === 404 || geminiRes.status === 429) {
          continue;
        }
        break;
      }

      const outer = JSON.parse(respText);
      const rawContent = Array.isArray(outer?.candidates?.[0]?.content?.parts)
        ? outer.candidates[0].content.parts.map((p) => p?.text || '').join('\n').trim()
        : '';
      if (!rawContent) {
        lastErr = new Error(`Gemini (${cfg.model}) returned empty content`);
        continue;
      }

      const parsed = JSON.parse(rawContent);
      const formattedBody = String(parsed?.formattedBody || '').trim();
      if (!formattedBody) {
        lastErr = new Error(`Gemini (${cfg.model}) omitted formattedBody`);
        continue;
      }

      if (log) log(`Enhanced ${contentType} PDF via Gemini ${cfg.model} (${formattedBody.length} chars)`);
      return res.json({
        ok: true,
        usedAi: true,
        model: cfg.model,
        title: String(parsed?.title || existingTitle || '').trim(),
        description: String(parsed?.description || '').trim(),
        heroVerse: String(parsed?.heroVerse || '').trim(),
        heroVerseRef: String(parsed?.heroVerseRef || '').trim(),
        introSummary: String(parsed?.introSummary || '').trim(),
        formattedBody,
        keyVerses: String(parsed?.keyVerses || '').trim(),
        questions: Array.isArray(parsed?.questions) ? parsed.questions : [],
      }, 200);
    } catch (err) {
      lastErr = err;
    }
  }

  if (error) error(`Admin PDF AI enhancement fallback (${contentType}): ${lastErr?.message || 'unknown'}`);
  return res.json({
    ok: false,
    fallbackRequired: true,
    error: 'AI formatting unavailable right now; using on-device PDF formatting.',
  }, 200);
}
