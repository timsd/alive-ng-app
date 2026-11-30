import 'package:flutter/widgets.dart';
import 'generated/app_localizations.dart';

/// Concise access to generated [AppLocalizations] from any [BuildContext].
extension AppL10nContext on BuildContext {
  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? lookupAppLocalizations(const Locale('en'));
}

/// Returns `true` during the Seventh-day Sabbath window:
/// Friday 6:00 PM (18:00) until Saturday 6:00 PM (18:00).
/// All other days and time windows (including Sunday, the first day of the week)
/// use standard time-of-day greetings.
bool isSabbathDay(DateTime date) =>
    (date.weekday == DateTime.friday && date.hour >= 18) ||
    (date.weekday == DateTime.saturday && date.hour < 18);

/// Returns a warm localized "Happy Sabbath" greeting from Friday 6:00 PM until
/// Saturday 6:00 PM, and standard time-of-day greetings (Good Morning /
/// Afternoon / Evening) for all other days and time windows.
String localizedGreetingForDateTime(DateTime now, AppLocalizations l10n) {
  if (isSabbathDay(now)) {
    return l10n.happy_sabbath;
  }
  final hour = now.hour;
  if (hour >= 5 && hour < 12) {
    return l10n.good_morning;
  } else if (hour >= 12 && hour < 17) {
    return l10n.good_afternoon;
  } else {
    return l10n.good_evening;
  }
}

/// Maps app language codes (`en`, `yo`, `ig`, `ha`) to their default bundled
/// Bible version code used across Daily Verse & Bible Reader.
String defaultBibleVersionForLocale(String languageCode) {
  switch (languageCode.toLowerCase()) {
    case 'yo':
      return 'BM';
    case 'ig':
      return 'IGBOB';
    case 'ha':
      return 'HAU';
    case 'en':
    default:
      return 'KJV';
  }
}

/// Maps app language codes (`en`, `yo`, `ig`, `ha`) to the Bible Reader's
/// display language key.
String defaultBibleLanguageForLocale(String languageCode) {
  switch (languageCode.toLowerCase()) {
    case 'yo':
      return 'Yoruba';
    case 'ig':
      return 'Igbo';
    case 'ha':
      return 'Hausa';
    case 'en':
    default:
      return 'English';
  }
}

/// Formats a calendar date cleanly in English, Yoruba, Igbo, or Hausa without
/// relying on incomplete `intl` date-symbol tables for Nigerian languages.
String formatLocalizedDate(
  DateTime date,
  Locale locale, {
  bool includeWeekday = false,
  bool shortMonth = false,
  bool includeYear = false,
}) {
  final code = locale.languageCode.toLowerCase();
  final monthIndex = (date.month - 1).clamp(0, 11);
  final weekdayIndex = (date.weekday - 1).clamp(0, 6); // 1=Mon..7=Sun

  final monthName = shortMonth
      ? _shortMonths(code)[monthIndex]
      : _fullMonths(code)[monthIndex];
  final weekdayName = _weekdays(code)[weekdayIndex];

  final dayPart = includeYear
      ? '$monthName ${date.day}, ${date.year}'
      : '$monthName ${date.day}';

  if (includeWeekday) {
    return '$weekdayName, $dayPart';
  }
  return dayPart;
}

List<String> _weekdays(String code) {
  switch (code) {
    case 'yo':
      return const [
        'Ọjọ́ Ajé',
        'Ọjọ́ Ìṣẹ́gun',
        'Ọjọ́rú',
        'Ọjọ́bọ̀',
        'Ọjọ́ Ẹtì',
        'Ọjọ́ Àbámẹ́ta',
        'Ọjọ́ Àìkú',
      ];
    case 'ig':
      return const [
        'Mọnde',
        'Tuzde',
        'Wenezde',
        'Tọzde',
        'Fraịde',
        'Satọde',
        'Sọnde',
      ];
    case 'ha':
      return const [
        'Litinin',
        'Talata',
        'Laraba',
        'Alhamis',
        'Juma\'a',
        'Asabar',
        'Lahadi',
      ];
    case 'en':
    default:
      return const [
        'Monday',
        'Tuesday',
        'Wednesday',
        'Thursday',
        'Friday',
        'Saturday',
        'Sunday',
      ];
  }
}

List<String> _fullMonths(String code) {
  switch (code) {
    case 'yo':
      return const [
        'Oṣù Ṣẹ́rẹ́',
        'Oṣù Èrèlé',
        'Oṣù Ẹrẹ̀nà',
        'Oṣù Ìgbé',
        'Oṣù Ẹ̀bìbí',
        'Oṣù Òkúdu',
        'Oṣù Agẹmọ',
        'Oṣù Ògún',
        'Oṣù Ọ̀wẹ̀wẹ̀',
        'Oṣù Ọ̀wàrà',
        'Oṣù Bélú',
        'Oṣù Ọ̀pẹ̀',
      ];
    case 'ig':
      return const [
        'Jenụwarị',
        'Febụwarị',
        'Maachị',
        'Eprel',
        'Mee',
        'Juun',
        'Julaị',
        'Ọgọst',
        'Septemba',
        'Ọktoba',
        'Novemba',
        'Disemba',
      ];
    case 'ha':
      return const [
        'Janairu',
        'Fabrairu',
        'Maris',
        'Afrilu',
        'Mayu',
        'Yuni',
        'Yuli',
        'Agusta',
        'Satumba',
        'Oktoba',
        'Nuwamba',
        'Disamba',
      ];
    case 'en':
    default:
      return const [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ];
  }
}

List<String> _shortMonths(String code) {
  switch (code) {
    case 'yo':
      return const [
        'Ṣẹ́rẹ́',
        'Èrèlé',
        'Ẹrẹ̀nà',
        'Ìgbé',
        'Ẹ̀bìbí',
        'Òkúdu',
        'Agẹmọ',
        'Ògún',
        'Ọ̀wẹ̀wẹ̀',
        'Ọ̀wàrà',
        'Bélú',
        'Ọ̀pẹ̀',
      ];
    case 'ig':
      return const [
        'Jen',
        'Feb',
        'Maa',
        'Epr',
        'Mee',
        'Juu',
        'Jul',
        'Ọgọ',
        'Sep',
        'Ọkt',
        'Nov',
        'Dis',
      ];
    case 'ha':
      return const [
        'Jan',
        'Fab',
        'Mar',
        'Afr',
        'May',
        'Yun',
        'Yul',
        'Agu',
        'Sat',
        'Okt',
        'Nuw',
        'Dis',
      ];
    case 'en':
    default:
      return const [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
  }
}
