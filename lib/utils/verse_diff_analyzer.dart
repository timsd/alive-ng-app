import '../models/bible_game_models.dart';

/// Word-level accuracy & diff analyzer for the ALIVE Bible Game.
///
/// Compares the user's recitation or Fill-in-the-Gap submission against the
/// target Bible verse and classifies every word as:
/// - [WordDiffKind.accurate] — matched cleanly
/// - [WordDiffKind.missed] — present in target verse, omitted by user
/// - [WordDiffKind.extra] — spoken/typed by user, not in target verse
class VerseDiffAnalyzer {
  VerseDiffAnalyzer._();

  /// Digits <-> spoken numbers only (Speech-to-Text often emits digits like "3"
  /// when the user speaks "three"). Each Bible version (KJV, NKJV, NIV) is
  /// checked strictly word-for-word against its own wording.
  static const Map<String, String> _spokenNumberEquivalences = {
    '1': 'one',
    '2': 'two',
    '3': 'three',
    '4': 'four',
    '5': 'five',
    '6': 'six',
    '7': 'seven',
    '8': 'eight',
    '9': 'nine',
    '10': 'ten',
    '11': 'eleven',
    '12': 'twelve',
    '13': 'thirteen',
    '14': 'fourteen',
    '15': 'fifteen',
    '16': 'sixteen',
    '17': 'seventeen',
    '18': 'eighteen',
    '19': 'nineteen',
    '20': 'twenty',
    '30': 'thirty',
    '40': 'forty',
    '50': 'fifty',
    '70': 'seventy',
    '100': 'hundred',
    '1000': 'thousand',
  };

  static String _normalizeWord(String raw, {required bool fuzzyVoice}) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r"['’]"), '')
        .replaceAll(RegExp(r'[^\w]'), '')
        .trim();
    if (!fuzzyVoice) return cleaned;
    return _spokenNumberEquivalences[cleaned] ?? cleaned;
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    final dp = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
    for (int i = 0; i <= a.length; i++) {
      dp[i][0] = i;
    }
    for (int j = 0; j <= b.length; j++) {
      dp[0][j] = j;
    }
    for (int i = 1; i <= a.length; i++) {
      for (int j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final del = dp[i - 1][j] + 1;
        final ins = dp[i][j - 1] + 1;
        final sub = dp[i - 1][j - 1] + cost;
        dp[i][j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
      }
    }
    return dp[a.length][b.length];
  }

  static bool _wordsMatch(String targetNorm, String userNorm,
      {required bool fuzzyVoice}) {
    if (targetNorm.isEmpty || userNorm.isEmpty) return false;
    if (targetNorm == userNorm) return true;
    if (!fuzzyVoice) return false;

    if (targetNorm.length >= 5 && userNorm.length >= 5) {
      if (targetNorm.startsWith(userNorm) || userNorm.startsWith(targetNorm)) {
        return true;
      }
    }
    if (targetNorm.length <= 4) return false;
    return _levenshtein(targetNorm, userNorm) <= 1;
  }

  /// Compute LCS-aligned word-by-word diff between [userText] and [targetText].
  static VerseAnalysisResult analyze({
    required String userText,
    required String targetText,
    bool fuzzyVoice = true,
  }) {
    final targetDisplay = targetText
        .split(RegExp(r'\s+'))
        .where((w) => w.trim().isNotEmpty)
        .toList();

    final userDisplay = userText
        .replaceAll('__blank__', '')
        .split(RegExp(r'\s+'))
        .where((w) => w.trim().isNotEmpty)
        .toList();

    if (targetDisplay.isEmpty) {
      return const VerseAnalysisResult(
        accuracyPercent: 0,
        tokens: [],
        accurateCount: 0,
        missedCount: 0,
        extraCount: 0,
      );
    }

    if (userDisplay.isEmpty) {
      return VerseAnalysisResult(
        accuracyPercent: 0,
        tokens: targetDisplay
            .map((w) => WordDiffToken(word: w, kind: WordDiffKind.missed))
            .toList(),
        accurateCount: 0,
        missedCount: targetDisplay.length,
        extraCount: 0,
      );
    }

    final targetNorm = targetDisplay
        .map((w) => _normalizeWord(w, fuzzyVoice: fuzzyVoice))
        .toList();
    final userNorm = userDisplay
        .map((w) => _normalizeWord(w, fuzzyVoice: fuzzyVoice))
        .toList();

    final m = targetNorm.length;
    final n = userNorm.length;
    final dp = List.generate(m + 1, (_) => List.filled(n + 1, 0));

    for (int i = 1; i <= m; i++) {
      for (int j = 1; j <= n; j++) {
        if (_wordsMatch(targetNorm[i - 1], userNorm[j - 1],
            fuzzyVoice: fuzzyVoice)) {
          dp[i][j] = dp[i - 1][j - 1] + 1;
        } else {
          dp[i][j] = dp[i - 1][j] >= dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
        }
      }
    }

    // Backtrack to build ordered diff tokens
    final reversed = <WordDiffToken>[];
    int i = m;
    int j = n;
    int accurate = 0;
    int missed = 0;
    int extra = 0;

    while (i > 0 || j > 0) {
      if (i > 0 &&
          j > 0 &&
          _wordsMatch(targetNorm[i - 1], userNorm[j - 1],
              fuzzyVoice: fuzzyVoice)) {
        reversed.add(
          WordDiffToken(word: targetDisplay[i - 1], kind: WordDiffKind.accurate),
        );
        accurate++;
        i--;
        j--;
      } else if (i > 0 && (j == 0 || dp[i - 1][j] >= dp[i][j - 1])) {
        reversed.add(
          WordDiffToken(word: targetDisplay[i - 1], kind: WordDiffKind.missed),
        );
        missed++;
        i--;
      } else {
        reversed.add(
          WordDiffToken(word: userDisplay[j - 1], kind: WordDiffKind.extra),
        );
        extra++;
        j--;
      }
    }

    final tokens = reversed.reversed.toList();

    // Penalize excessive extra words gently while keeping accuracy intuitive
    final denominator = m + (extra > 0 ? (extra * 0.5).floor() : 0);
    final rawPct = denominator > 0 ? ((accurate / denominator) * 100).round() : 0;

    return VerseAnalysisResult(
      accuracyPercent: rawPct.clamp(0, 100),
      tokens: tokens,
      accurateCount: accurate,
      missedCount: missed,
      extraCount: extra,
    );
  }
}
