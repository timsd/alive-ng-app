import WidgetKit
import SwiftUI

private let kWidgetAppGroup = "group.com.alive.alivengiosapp"

struct DailyVerseEntry: TimelineEntry {
    let date: Date
    let verse: String
    let reference: String
    let translation: String
    let streak: Int
    let points: Int
}

struct DailyVerseProvider: TimelineProvider {
    private static let fallbackVerses: [(String, String, String)] = [
        ("The LORD is my shepherd; I shall not want.", "Psalms 23:1", "KJV"),
        ("Trust in the LORD with all thine heart; and lean not unto thine own understanding.", "Proverbs 3:5", "KJV"),
        ("Thy word is a lamp unto my feet, and a light unto my path.", "Psalms 119:105", "KJV"),
        ("I can do all things through Christ which strengtheneth me.", "Philippians 4:13", "KJV"),
        ("Be strong and of a good courage; be not afraid, neither be thou dismayed: for the LORD thy God is with thee whithersoever thou goest.", "Joshua 1:9", "KJV"),
        ("For God so loved the world, that he gave his only begotten Son, that whosoever believeth in him should not perish, but have everlasting life.", "John 3:16", "KJV"),
        ("And we know that all things work together for good to them that love God, to them who are the called according to his purpose.", "Romans 8:28", "KJV"),
        ("But they that wait upon the LORD shall renew their strength; they shall mount up with wings as eagles.", "Isaiah 40:31", "KJV"),
        ("Be careful for nothing; but in every thing by prayer and supplication with thanksgiving let your requests be made known unto God.", "Philippians 4:6", "KJV"),
        ("The LORD bless thee, and keep thee: The LORD make his face shine upon thee, and be gracious unto thee.", "Numbers 6:24-25", "KJV"),
        ("Commit thy way unto the LORD; trust also in him; and he shall bring it to pass.", "Psalms 37:5", "KJV"),
        ("For I know the thoughts that I think toward you, saith the LORD, thoughts of peace, and not of evil, to give you an expected end.", "Jeremiah 29:11", "KJV"),
        ("The name of the LORD is a strong tower: the righteous runneth into it, and is safe.", "Proverbs 18:10", "KJV"),
        ("Rejoice in the Lord alway: and again I say, Rejoice.", "Philippians 4:4", "KJV"),
    ]

    func placeholder(in context: Context) -> DailyVerseEntry {
        DailyVerseEntry(
            date: Date(),
            verse: "The LORD is my shepherd; I shall not want.",
            reference: "Psalms 23:1",
            translation: "KJV",
            streak: 0,
            points: 0
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyVerseEntry) -> Void) {
        completion(loadEntry(for: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyVerseEntry>) -> Void) {
        let now = Date()
        let entry = loadEntry(for: now)
        let nextRefresh = Calendar.current.date(byAdding: .hour, value: 4, to: now) ?? now.addingTimeInterval(14400)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry(for date: Date) -> DailyVerseEntry {
        let defaults = UserDefaults(suiteName: kWidgetAppGroup)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let todayKey = formatter.string(from: date)

        let savedDate = defaults?.string(forKey: "date_key") ?? ""
        let savedVerse = (defaults?.string(forKey: "verse") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let savedRef = (defaults?.string(forKey: "reference") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let savedTrans = (defaults?.string(forKey: "translation") ?? "KJV").trimmingCharacters(in: .whitespacesAndNewlines)
        let streak = defaults?.integer(forKey: "streak") ?? 0
        let points = defaults?.integer(forKey: "points") ?? 0

        if !savedVerse.isEmpty && !savedRef.isEmpty && (savedDate.isEmpty || savedDate == todayKey) {
            return DailyVerseEntry(
                date: date,
                verse: savedVerse,
                reference: savedRef,
                translation: savedTrans.isEmpty ? "KJV" : savedTrans,
                streak: streak,
                points: points
            )
        }

        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
        let fallback = Self.fallbackVerses[dayOfYear % Self.fallbackVerses.count]
        return DailyVerseEntry(
            date: date,
            verse: fallback.0,
            reference: fallback.1,
            translation: fallback.2,
            streak: streak,
            points: points
        )
    }
}

struct DailyVerseTicketView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DailyVerseEntry

    private let gold = Color(red: 0.98, green: 0.80, blue: 0.08)
    private let bgStart = Color(red: 0.05, green: 0.12, blue: 0.10)
    private let bgEnd = Color(red: 0.07, green: 0.09, blue: 0.15)

    var body: some View {
        ZStack {
            LinearGradient(colors: [bgStart, bgEnd], startPoint: .topLeading, endPoint: .bottomTrailing)

            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(entry.reference) • \(entry.translation)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(gold)
                        .lineLimit(1)
                    Text("\"\(entry.verse)\"")
                        .font(.system(size: 12))
                        .foregroundColor(.white)
                        .lineLimit(5)
                    Spacer(minLength: 0)
                    Text("ALIVE-NG")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.2)
                        .foregroundColor(Color.white.opacity(0.6))
                }
                .padding(14)
            } else {
                HStack(spacing: 0) {
                    // Left main Scripture body
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(entry.reference) • \(entry.translation)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(gold)
                                .lineLimit(1)
                            Spacer()
                            if entry.streak > 0 || entry.points > 0 {
                                Text("🔥 \(entry.streak)  ⚡ \(entry.points)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(Color.white.opacity(0.7))
                            }
                        }

                        Text("\"\(entry.verse)\"")
                            .font(.system(size: family == .systemLarge ? 15 : 13))
                            .foregroundColor(Color(white: 0.97))
                            .lineSpacing(3)
                            .lineLimit(family == .systemLarge ? 10 : 4)

                        Spacer(minLength: 0)

                        Text("ALIVE Nigeria • Today's Verse")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.55))
                    }
                    .padding(.leading, 14)
                    .padding(.vertical, 12)
                    .padding(.trailing, 8)

                    // Perforation dashed divider
                    Rectangle()
                        .fill(Color.clear)
                        .frame(width: 1)
                        .overlay(
                            VStack(spacing: 5) {
                                ForEach(0..<10, id: \.self) { _ in
                                    Capsule()
                                        .fill(gold.opacity(0.45))
                                        .frame(width: 2, height: 6)
                                }
                            }
                        )
                        .padding(.vertical, 10)

                    // Right live clock + date stub
                    VStack(spacing: 6) {
                        Text("ALIVE-NG")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.2)
                            .foregroundColor(Color.white.opacity(0.65))

                        Text(entry.date, style: .time)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.white)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)

                        Divider()
                            .background(gold.opacity(0.35))

                        Text(entry.date.formatted(.dateTime.day().month(.abbreviated)).uppercased())
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(gold)

                        Text(entry.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.75))
                    }
                    .frame(width: 84)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(gold.opacity(0.25), lineWidth: 1)
        )
    }
}

@main
struct DailyVerseWidget: Widget {
    let kind: String = "DailyVerseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DailyVerseProvider()) { entry in
            if #available(iOS 17.0, *) {
                DailyVerseTicketView(entry: entry)
                    .containerBackground(for: .widget) { Color.clear }
            } else {
                DailyVerseTicketView(entry: entry)
            }
        }
        .configurationDisplayName("ALIVE Daily Verse")
        .description("Today's Scripture verse with live clock and date.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
