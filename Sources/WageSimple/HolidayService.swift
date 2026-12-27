import Foundation

/// 联网节假日：holiday-cn（按国务院公告每日更新）
/// https://cdn.jsdelivr.net/gh/NateScarlet/holiday-cn@master/{year}.json
/// 返回 days[]：name 节日名 / date 日期 / isOffDay 是否休息（false=调休补班）
/// 注意：isOffDay 包含调休连休，不等于法定假本身。
/// 法定假（3倍）按《全国年节及纪念日放假办法》13天单独计算：
/// 元旦1天、春节4天（除夕至初三）、清明1天、劳动节2天（5/1-5/2）、
/// 端午1天、中秋1天、国庆3天（10/1-10/3）。农历节日用系统农历历法换算。
struct HolidayData: Codable {
    struct Day: Codable {
        let name: String
        let date: String
        let isOffDay: Bool
    }
    let year: Int
    let days: [Day]
}

@MainActor
final class HolidayService: ObservableObject {
    @Published var offDays: Set<String> = []        // 放假日（含调休连休）
    @Published var adjustedWork: Set<String> = []   // 调休补班日
    @Published var legalDays: Set<String> = []      // 法定假本身（3倍）
    @Published var status: String = "节假日数据未加载"
    @Published var loadedYears: Set<Int> = []

    private let cacheKey = "holidayCacheJSON"

    static func key(_ y: Int, _ m: Int, _ d: Int) -> String { "\(y)-\(m)-\(d)" }

    func load(years: [Int]) async {
        // 先用本地缓存渲染，再联网刷新
        if offDays.isEmpty { loadCache() }
        var ok: [Int] = []
        for year in years {
            if let data = await fetch(year: year) {
                apply(data)
                ok.append(year)
                saveCache(year: year, data: data)
            }
        }
        // 法定假本地按历法计算，不依赖网络
        for year in years { legalDays.formUnion(Self.legalHolidays(year: year)) }
        if ok.isEmpty {
            status = offDays.isEmpty ? "联网失败，按周末规则判定" : "联网失败，使用本地缓存"
        } else {
            status = "节假日已联网更新（\(ok.map(String.init).joined(separator: "/"))年）"
        }
    }

    private func fetch(year: Int) async -> HolidayData? {
        let urls = [
            "https://cdn.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json",
            "https://fastly.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json",
            "https://raw.githubusercontent.com/NateScarlet/holiday-cn/master/\(year).json",
        ]
        for u in urls {
            guard let url = URL(string: u) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let decoded = try? JSONDecoder().decode(HolidayData.self, from: data),
               !decoded.days.isEmpty {
                return decoded
            }
        }
        return nil
    }

    private func apply(_ data: HolidayData) {
        for day in data.days {
            // holiday-cn 日期为 yyyy-MM-dd，转成 yyyy-M-d 与日历 key 一致
            let parts = day.date.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            let k = Self.key(parts[0], parts[1], parts[2])
            if day.isOffDay { offDays.insert(k) } else { adjustedWork.insert(k) }
        }
        loadedYears.insert(data.year)
    }

    private func saveCache(year: Int, data: HolidayData) {
        var cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: Data] ?? [:]
        if let encoded = try? JSONEncoder().encode(data) {
            cache[String(year)] = encoded
            UserDefaults.standard.set(cache, forKey: cacheKey)
        }
    }

    private func loadCache() {
        guard let cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: Data] else { return }
        for (_, data) in cache {
            if let decoded = try? JSONDecoder().decode(HolidayData.self, from: data) { apply(decoded) }
        }
    }

    /// 法定节假日 13 天（3倍），农历节日用 Chinese calendar 换算
    static func legalHolidays(year: Int) -> Set<String> {
        var result: Set<String> = [
            key(year, 1, 1),                    // 元旦
            key(year, 5, 1), key(year, 5, 2),   // 劳动节
            key(year, 10, 1), key(year, 10, 2), key(year, 10, 3), // 国庆
        ]
        let gregorian = Calendar(identifier: .gregorian)
        let chinese = Calendar(identifier: .chinese)
        // 遍历全年，找农历正月初一~初三、五月初五、八月十五
        var date = gregorian.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = gregorian.date(from: DateComponents(year: year, month: 12, day: 31))!
        var springFestival: Date? = nil
        while date <= end {
            let c = chinese.dateComponents([.month, .day, .isLeapMonth], from: date)
            if c.isLeapMonth != true {
                if c.month == 1 && c.day == 1 { springFestival = date }
                if c.month == 5 && c.day == 5 { result.insert(keyOf(date)) }   // 端午
                if c.month == 8 && c.day == 15 { result.insert(keyOf(date)) }  // 中秋
            }
            date = gregorian.date(byAdding: .day, value: 1, to: date)!
        }
        if let sf = springFestival {
            // 春节4天：除夕、初一、初二、初三
            for offset in [-1, 0, 1, 2] {
                if let d = gregorian.date(byAdding: .day, value: offset, to: sf) {
                    result.insert(keyOf(d))
                }
            }
        }
        // 清明：4月4日或5日，太阳黄经15°，近似公式（2000-2099年适用，误差极小）
        // Y*0.2422 + C - L，21世纪 C=4.81
        let qingmingDay = Int(Double(year % 100) * 0.2422 + 4.81) - (year % 100) / 4
        result.insert(key(year, 4, qingmingDay))
        return result
    }

    private static func keyOf(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return key(c.year!, c.month!, c.day!)
    }
}
