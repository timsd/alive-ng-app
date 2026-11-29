import 'dart:math';

import '../constants/bible_data.dart';
import '../models/bible_game_models.dart';

/// Parsed components of a Bible reference (e.g., "Proverbs 3:5-6").
class ParsedReference {
  final String book;
  final int chapter;
  final int startVerse;
  final int? endVerse;

  const ParsedReference({
    required this.book,
    required this.chapter,
    required this.startVerse,
    this.endVerse,
  });

  bool get isRange => endVerse != null && endVerse! > startVerse;

  List<int> get expectedNumbers =>
      isRange ? [chapter, startVerse, endVerse!] : [chapter, startVerse];

  String get formatted => isRange
      ? '$book $chapter:$startVerse-$endVerse'
      : '$book $chapter:$startVerse';
}

/// Generated tile options for the "Arrange Reference" game mode.
class ReferencePuzzleTiles {
  final ParsedReference target;
  final List<String> bookTiles; // 3 books (1 correct + 2 distractors)
  final List<int> numberTiles; // 6 numbers (target numbers + nearby distractors)

  const ReferencePuzzleTiles({
    required this.target,
    required this.bookTiles,
    required this.numberTiles,
  });
}

class ReferencePuzzleHelper {
  ReferencePuzzleHelper._();

  static final RegExp _refRegex = RegExp(
    r'^([1-3]?\s*[A-Za-z][A-Za-z\s]*?)\s+(\d+)\s*:\s*(\d+)(?:\s*[-–]\s*(\d+))?$',
  );

  /// Canonicalize book names (e.g. "Psalm" -> "Psalms", case-insensitive match).
  static String canonicalBookName(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    final lower = cleaned.toLowerCase();
    if (lower == 'psalm' || lower == 'psalms' || lower == 'ps') {
      return 'Psalms';
    }
    for (final book in BibleData.allBooks) {
      if (book.toLowerCase() == lower) return book;
    }
    // Check common abbreviations (e.g., "Rom", "Gen", "Prov", "1 Cor")
    for (final book in BibleData.allBooks) {
      final bLower = book.toLowerCase();
      if (lower.length >= 3 && bLower.startsWith(lower)) {
        return book;
      }
    }
    return cleaned;
  }

  /// Parses strings like "John 3:16", "1 Corinthians 13:4-7", "Psalm 23:1".
  static ParsedReference? parseReference(String raw) {
    final match = _refRegex.firstMatch(raw.trim());
    if (match == null) return null;
    final book = canonicalBookName(match.group(1)!);
    final chapter = int.tryParse(match.group(2)!);
    final startVerse = int.tryParse(match.group(3)!);
    final endVerse = match.group(4) != null ? int.tryParse(match.group(4)!) : null;
    if (chapter == null || startVerse == null) return null;
    return ParsedReference(
      book: book,
      chapter: chapter,
      startVerse: startVerse,
      endVerse: (endVerse != null && endVerse > startVerse) ? endVerse : null,
    );
  }

  /// Generates 3 Book tiles and 6 sorted Number tiles for Arrange Reference.
  static ReferencePuzzleTiles generateTiles(
    String reference, {
    Random? random,
  }) {
    final rng = random ?? Random();
    final parsed = parseReference(reference) ??
        const ParsedReference(book: 'John', chapter: 3, startVerse: 16);

    // 1. Pick 2 distractor books
    final otherBooks = BibleData.allBooks
        .where((b) => b.toLowerCase() != parsed.book.toLowerCase())
        .toList()
      ..shuffle(rng);
    final bookTiles = <String>[
      parsed.book,
      ...otherBooks.take(2),
    ]..shuffle(rng);

    // 2. Pick 6 unique number tiles including chapter & verse(s) + nearby numbers
    final numberSet = <int>{...parsed.expectedNumbers};
    final seedCandidates = <int>[
      parsed.chapter - 2,
      parsed.chapter - 1,
      parsed.chapter + 1,
      parsed.chapter + 2,
      parsed.chapter + 3,
      parsed.startVerse - 2,
      parsed.startVerse - 1,
      parsed.startVerse + 1,
      parsed.startVerse + 2,
      parsed.startVerse + 4,
    ].where((n) => n >= 1 && n <= 150).toList()
      ..shuffle(rng);

    for (final n in seedCandidates) {
      if (numberSet.length >= 6) break;
      numberSet.add(n);
    }
    int fallback = 1;
    while (numberSet.length < 6) {
      numberSet.add(fallback++);
    }

    final numberTiles = numberSet.toList()..sort();
    return ReferencePuzzleTiles(
      target: parsed,
      bookTiles: bookTiles,
      numberTiles: numberTiles,
    );
  }

  /// Compares either Arrange-Tiles selection OR Typed Reference string against
  /// [targetReference], returning exact match flag and color-coded analysis.
  static ({bool isCorrect, VerseAnalysisResult analysis}) evaluate({
    required String targetReference,
    String? typedInput,
    String? selectedBook,
    List<int>? selectedNumbers,
  }) {
    final target = parseReference(targetReference);
    if (target == null) {
      return (
        isCorrect: false,
        analysis: VerseAnalysisResult(
          accuracyPercent: 0,
          tokens: [
            WordDiffToken(word: targetReference, kind: WordDiffKind.missed),
          ],
          accurateCount: 0,
          missedCount: 1,
          extraCount: 0,
        ),
      );
    }

    String? userBook = selectedBook;
    List<int> userNums = selectedNumbers ?? const [];

    if (typedInput != null) {
      final parsedUser = parseReference(typedInput);
      if (parsedUser != null) {
        userBook = parsedUser.book;
        userNums = parsedUser.expectedNumbers;
      } else {
        // Partial parse: try extracting leading book words and any numbers
        final trimmed = typedInput.trim();
        final nums = RegExp(r'\d+')
            .allMatches(trimmed)
            .map((m) => int.parse(m.group(0)!))
            .toList();
        final bookPart = trimmed.replaceAll(RegExp(r'[\d:\-–]+.*'), '').trim();
        userBook = bookPart.isNotEmpty ? canonicalBookName(bookPart) : null;
        userNums = nums;
      }
    }

    final tokens = <WordDiffToken>[];
    int accurate = 0;
    int missed = 0;
    int extra = 0;

    // 1. Compare Book
    final targetBookNorm = canonicalBookName(target.book).toLowerCase();
    final userBookNorm =
        userBook != null ? canonicalBookName(userBook).toLowerCase() : '';
    if (userBookNorm == targetBookNorm) {
      tokens.add(WordDiffToken(word: target.book, kind: WordDiffKind.accurate));
      accurate++;
    } else {
      tokens.add(WordDiffToken(word: target.book, kind: WordDiffKind.missed));
      missed++;
      if (userBook != null && userBook.trim().isNotEmpty) {
        tokens.add(WordDiffToken(word: userBook.trim(), kind: WordDiffKind.extra));
        extra++;
      }
    }

    // 2. Compare Chapter
    final userChapter = userNums.isNotEmpty ? userNums[0] : null;
    if (userChapter == target.chapter) {
      tokens.add(
        WordDiffToken(word: '${target.chapter}:', kind: WordDiffKind.accurate),
      );
      accurate++;
    } else {
      tokens.add(
        WordDiffToken(word: '${target.chapter}', kind: WordDiffKind.missed),
      );
      missed++;
      if (userChapter != null) {
        tokens.add(
          WordDiffToken(word: '$userChapter', kind: WordDiffKind.extra),
        );
        extra++;
      }
      tokens.add(const WordDiffToken(word: ':', kind: WordDiffKind.accurate));
    }

    // 3. Compare Start Verse (and optional End Verse)
    final userStartVerse = userNums.length >= 2 ? userNums[1] : null;
    if (userStartVerse == target.startVerse) {
      tokens.add(
        WordDiffToken(
          word: '${target.startVerse}',
          kind: WordDiffKind.accurate,
        ),
      );
      accurate++;
    } else {
      tokens.add(
        WordDiffToken(word: '${target.startVerse}', kind: WordDiffKind.missed),
      );
      missed++;
      if (userStartVerse != null) {
        tokens.add(
          WordDiffToken(word: '$userStartVerse', kind: WordDiffKind.extra),
        );
        extra++;
      }
    }

    if (target.isRange) {
      final userEndVerse = userNums.length >= 3 ? userNums[2] : null;
      if (userEndVerse == target.endVerse) {
        tokens.add(
          WordDiffToken(
            word: '-${target.endVerse}',
            kind: WordDiffKind.accurate,
          ),
        );
        accurate++;
      } else {
        tokens.add(
          WordDiffToken(word: '-${target.endVerse}', kind: WordDiffKind.missed),
        );
        missed++;
        if (userEndVerse != null) {
          tokens.add(
            WordDiffToken(word: '-$userEndVerse', kind: WordDiffKind.extra),
          );
          extra++;
        }
      }
    }

    final totalParts = target.isRange ? 4 : 3;
    final isCorrect = accurate == totalParts && missed == 0 && extra == 0;
    final denominator = totalParts + (extra > 0 ? extra : 0);
    final pct = isCorrect
        ? 100
        : ((accurate / (denominator > 0 ? denominator : 1)) * 100)
            .round()
            .clamp(0, 99);

    return (
      isCorrect: isCorrect,
      analysis: VerseAnalysisResult(
        accuracyPercent: pct,
        tokens: tokens,
        accurateCount: accurate,
        missedCount: missed,
        extraCount: extra,
      ),
    );
  }
}
