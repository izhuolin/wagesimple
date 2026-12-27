import Foundation
import Combine

/// 联网法定节假日：holiday-cn（国务院放假安排自动抓取）
/// isOffDay=true 放假（含连休），false 调休上班。法定假13天本地历法算3倍。
@MainActor
final class HolidayService: ObservableObject {
    @Published var offDays: Set<String> = []
    @Published var adjustedWork: Set<String> = []
    @Published var status: String = "节假日联网更新中…"
    private var loadedYears: Set<Int> = []

    private struct Payload: Decodable {
        struct Day: Decodable { let date: String; let isOffDay: Bool }
        let days: [Day]
    }

    func load(years: [Int]) async {
        var ok: [Int] = []
        for year in years where !loadedYears.contains(year) {
            if let days = await fetch(year: year) {
                apply(days)
                loadedYears.insert(year)
                ok.append(year)
                cache(year: year, days: days)
            } else if let days = cached(year: year) {
                apply(days)
                loadedYears.insert(year)
            }
        }
        if !ok.isEmpty {
            status = "节假日已联网更新（\(ok.map(String.init).joined(separator: "/"))年）"
        } else if !loadedYears.isEmpty {
            status = "节假日使用本地缓存"
        } else {
            status = "节假日联网失败，按周末规则判定"
        }
    }

    private func apply(_ days: [Payload.Day]) {
        for d in days {
            let k = Self.normalize(d.date)
            if d.isOffDay { offDays.insert(k) } else { adjustedWork.insert(k) }
        }
    }

    private func fetch(year: Int) async -> [Payload.Day]? {
        let urls = [
            "https://cdn.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json",
            "https://fastly.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json",
            "https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/\(year).json"
        ]
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let payload = try? JSONDecoder().decode(Payload.self, from: data),
               !payload.days.isEmpty {
                return payload.days
            }
        }
        return nil
    }

    private func cache(year: Int, days: [Payload.Day]) {
        let raw = days.map { "\($0.date)|\($0.isOffDay ? 1 : 0)" }.joined(separator: ",")
        UserDefaults.standard.set(raw, forKey: "holidayCache-\(year)")
    }

    private func cached(year: Int) -> [Payload.Day]? {
        guard let raw = UserDefaults.standard.string(forKey: "holidayCache-\(year)"), !raw.isEmpty else { return nil }
        return raw.split(separator: ",").compactMap {
            let p = $0.split(separator: "|")
            guard p.count == 2 else { return nil }
            return Payload.Day(date: String(p[0]), isOffDay: p[1] == "1")
        }
    }

    static func normalize(_ date: String) -> String {
        let p = date.split(separator: "-").map { Int($0) ?? 0 }
        guard p.count == 3 else { return date }
        return "\(p[0])-\(p[1])-\(p[2])"
    }

    /// 法定假13天：元旦1、春节除夕至初三4、清明1、劳动节2、端午1、中秋1、国庆3
    private static var legalCache: [Int: Set<String>] = [:]

    static func legalHolidays(year: Int) -> Set<String> {
        if let cached = legalCache[year] { return cached }
        let result = computeLegalHolidays(year: year)
        legalCache[year] = result
        return result
    }

    private static func computeLegalHolidays(year: Int) -> Set<String> {
        var s: Set<String> = ["\(year)-1-1", "\(year)-5-1", "\(year)-5-2",
                              "\(year)-10-1", "\(year)-10-2", "\(year)-10-3"]
        let qingming = Int(Double(year % 100) * 0.2422 + 4.81) - (year % 100) / 4
        s.insert("\(year)-4-\(qingming)")
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = lunar.timeZone
        // 扫描当年每一天，按农历月日匹配：正月初一(除夕=前一天)、五月初五、八月十五
        if var date = greg.date(from: DateComponents(year: year, month: 1, day: 1)) {
            for _ in 0..<366 {
                if greg.component(.year, from: date) != year { break }
                let lm = lunar.component(.month, from: date)
                let ld = lunar.component(.day, from: date)
                let leap = lunar.component(.isLeapMonth, from: date) == 1
                if !leap && lm == 1 && ld == 1 {
                    for offset in -1...2 {
                        if let d = greg.date(byAdding: .day, value: offset, to: date) {
                            s.insert(key(d, greg))
                        }
                    }
                }
                if !leap && ((lm == 5 && ld == 5) || (lm == 8 && ld == 15)) {
                    s.insert(key(date, greg))
                }
                guard let next = greg.date(byAdding: .day, value: 1, to: date) else { break }
                date = next
            }
        }
        return s
    }

    private static func key(_ date: Date, _ cal: Calendar) -> String {
        "\(cal.component(.year, from: date))-\(cal.component(.month, from: date))-\(cal.component(.day, from: date))"
    }
}
