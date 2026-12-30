import SwiftUI

// MARK: - 每日记录

struct DayRecord: Codable {
    var overtime: Double = 0
    var leave: Double = 0
    /// "" 自动 / "work" 工作日 / "rest" 休息日 / "legal" 法定假
    var typeOverride: String = ""
    /// true = 夜班（补贴 ¥50/天）
    var night: Bool = false

    enum CodingKeys: String, CodingKey {
        case overtime, leave, typeOverride, night
    }
}

extension DayRecord {
    /// 旧版本存的数据没有 night 字段，缺失时按白班处理，不能让老数据解码失败
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overtime = try c.decodeIfPresent(Double.self, forKey: .overtime) ?? 0
        leave = try c.decodeIfPresent(Double.self, forKey: .leave) ?? 0
        typeOverride = try c.decodeIfPresent(String.self, forKey: .typeOverride) ?? ""
        night = try c.decodeIfPresent(Bool.self, forKey: .night) ?? false
    }
}

enum DayKind: String {
    case work, rest, legal

    var label: String {
        switch self {
        case .work: return "工作日"
        case .rest: return "休息日"
        case .legal: return "法定假"
        }
    }
    var multiplier: Double {
        switch self {
        case .work: return 1.5
        case .rest: return 2.0
        case .legal: return 3.0
        }
    }
}

/// 2026 年官方放假安排（国办发明电〔2025〕7 号）
enum Holiday2026 {
    static let legal: Set<String> = [
        "2026-1-1",
        "2026-2-16", "2026-2-17", "2026-2-18", "2026-2-19",
        "2026-4-5",
        "2026-5-1", "2026-5-2",
        "2026-6-19",
        "2026-9-25",
        "2026-10-1", "2026-10-2", "2026-10-3",
    ]
    static let adjustedWork: Set<String> = [
        "2026-1-4", "2026-2-14", "2026-2-28",
        "2026-5-9", "2026-9-20", "2026-10-10",
    ]
    static let offDays: Set<String> = {
        var s = Set<String>()
        let ranges: [(Int, Int, Int)] = [
            (1, 1, 3), (2, 15, 23), (4, 4, 6), (5, 1, 5),
            (6, 19, 21), (9, 25, 27), (10, 1, 7),
        ]
        for (m, a, b) in ranges {
            for d in a...b { s.insert("2026-\(m)-\(d)") }
        }
        return s
    }()
}

struct DayID: Identifiable {
    let id: Int
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

// MARK: - 主界面（视觉语言参照「工资单」WageGlass：壁纸 + 浮动玻璃顶栏 + 大金额 + 翻页卡片）

struct ContentView: View {
    @AppStorage("baseSalary") private var baseSalary: Double = 0
    @AppStorage("otBase") private var otBase: Double = 0
    @AppStorage("dayHours") private var dayHours: Double = 8
    @AppStorage("payDays") private var payDays: Double = 21.75
    @AppStorage("otherIncome") private var otherIncome: Double = 0
    @AppStorage("specialPay") private var specialPay: Double = 0
    @AppStorage("reviewPay") private var reviewPay: Double = 0
    @AppStorage("perfBonusPay") private var perfBonusPay: Double = 0
    @AppStorage("positionPay") private var positionPay: Double = 0
    @AppStorage("mealDeduct") private var mealDeduct: Double = 0
    @AppStorage("utilityDeduct") private var utilityDeduct: Double = 0
    @AppStorage("fullAttendBonus") private var fullAttendBonus: Double = 0
    @AppStorage("socialPersonal") private var socialPersonal: Double = 0
    @AppStorage("otherDeduct") private var otherDeduct: Double = 0
    @AppStorage("taxManual") private var taxManual: Double = 0
    @AppStorage("nightRate") private var nightRate: Double = 50
    @AppStorage("recordsJSON") private var recordsJSON: String = "{}"

    // 云端同步（Appwrite）：登录邮箱、本机数据最后修改/最后同步时间（毫秒）
    @AppStorage("appearanceMode") private var appearanceMode: String = "system"
    @AppStorage("aw_email") private var awEmail: String = ""
    @AppStorage("syncModifiedMs") private var syncModifiedMs: Double = 0
    @AppStorage("syncSyncedMs") private var syncSyncedMs: Double = 0
    @State private var syncInputEmail: String = ""
    @State private var syncPassword: String = ""
    @State private var syncStatus: String = ""
    @State private var syncBusy: Bool = false
    @State private var suppressSyncMark: Bool = false
    @State private var appliedSignature: String = ""
    @State private var uploadTask: Task<Void, Never>?

    @State private var viewYear: Int
    @State private var viewMonth: Int
    @State private var page: Int = 0
    @State private var editing: DayID?
    @State private var showMonthPicker: Bool = false
    @State private var pickerYear: Int = 2026
    @State private var batchMode: Bool = false
    @State private var selectedDays: Set<Int> = []
    @State private var batchHours: Double = 2
    @State private var dragSelecting: Bool?
    @State private var lastDragDay: Int?
    /// 记录的内存缓存：渲染时直接读字典，不再每次重解 JSON（流畅度关键）
    @State private var recordsMap: [String: DayRecord] = [:]
    @StateObject private var holidays = HolidayService()
    /// 当前聚焦的金额输入框（label 即唯一标识）；数字键盘没有收起键，靠它控制「完成」按钮显隐
    @FocusState private var focusedField: String?

    @Environment(\.colorScheme) private var scheme

    init() {
        let now = Date()
        let cal = Calendar.current
        _viewYear = State(initialValue: cal.component(.year, from: now))
        _viewMonth = State(initialValue: cal.component(.month, from: now))
        let json = UserDefaults.standard.string(forKey: "recordsJSON") ?? "{}"
        _recordsMap = State(initialValue: Self.decodeRecords(json))
    }

    private var onWallpaper: Color { scheme == .dark ? .white : .black }
    private var onWallpaperSecondary: Color {
        scheme == .dark ? .white.opacity(0.75) : .black.opacity(0.55)
    }

    // MARK: 记录存取

    private var records: [String: DayRecord] { recordsMap }

    private static func decodeRecords(_ json: String) -> [String: DayRecord] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: DayRecord].self, from: data)
        else { return [:] }
        return decoded
    }

    private func saveRecords(_ new: [String: DayRecord]) {
        recordsMap = new
        if let data = try? JSONEncoder().encode(new),
           let text = String(data: data, encoding: .utf8) {
            recordsJSON = text
        }
        if !suppressSyncMark { markLocalChanged() }
    }

    // MARK: 云端同步（Appwrite）

    private var isLoggedIn: Bool { AppwriteSync.isLoggedIn && !awEmail.isEmpty }

    /// 手填数值的指纹：任一项变化都会触发 onChange 打修改时间戳
    private var manualSignature: String {
        [baseSalary, otBase, dayHours, payDays, otherIncome, specialPay, reviewPay,
         perfBonusPay, positionPay, mealDeduct, utilityDeduct, fullAttendBonus,
         socialPersonal, otherDeduct, taxManual].map { String($0) }.joined(separator: ",")
    }

    private func markLocalChanged() {
        syncModifiedMs = Date().timeIntervalSince1970 * 1000
        scheduleUpload()
    }

    private func scheduleUpload() {
        guard isLoggedIn else { return }
        uploadTask?.cancel()
        uploadTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            await syncNow()
        }
    }

    private func buildPayload() -> String {
        let manual: [String: Double] = [
            "baseSalary": baseSalary, "otBase": otBase, "dayHours": dayHours, "payDays": payDays,
            "otherIncome": otherIncome, "specialPay": specialPay, "reviewPay": reviewPay,
            "perfBonusPay": perfBonusPay, "positionPay": positionPay, "mealDeduct": mealDeduct,
            "utilityDeduct": utilityDeduct, "fullAttendBonus": fullAttendBonus,
            "socialPersonal": socialPersonal, "otherDeduct": otherDeduct, "taxManual": taxManual
        ]
        let obj: [String: Any] = ["recordsJSON": recordsJSON, "manual": manual]
        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let text = String(data: data, encoding: .utf8) { return text }
        return "{}"
    }

    private func applyPayload(_ text: String, remoteMs: Int64) {
        guard let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        suppressSyncMark = true
        if let rj = obj["recordsJSON"] as? String {
            saveRecords(Self.decodeRecords(rj))
        }
        if let m = obj["manual"] as? [String: Any] {
            func num(_ k: String) -> Double? { (m[k] as? NSNumber)?.doubleValue }
            if let v = num("baseSalary") { baseSalary = v }
            if let v = num("otBase") { otBase = v }
            if let v = num("dayHours") { dayHours = v }
            if let v = num("payDays") { payDays = v }
            if let v = num("otherIncome") { otherIncome = v }
            if let v = num("specialPay") { specialPay = v }
            if let v = num("reviewPay") { reviewPay = v }
            if let v = num("perfBonusPay") { perfBonusPay = v }
            if let v = num("positionPay") { positionPay = v }
            if let v = num("mealDeduct") { mealDeduct = v }
            if let v = num("utilityDeduct") { utilityDeduct = v }
            if let v = num("fullAttendBonus") { fullAttendBonus = v }
            if let v = num("socialPersonal") { socialPersonal = v }
            if let v = num("otherDeduct") { otherDeduct = v }
            if let v = num("taxManual") { taxManual = v }
        }
        suppressSyncMark = false
        appliedSignature = manualSignature
        syncModifiedMs = Double(remoteMs)
        syncSyncedMs = Double(remoteMs)
    }

    private func timeText(_ ms: Int64) -> String {
        guard ms > 0 else { return "" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    /// 本机是否已有数据（老版本记的数据没有修改时间戳，靠这个判断首次上传）
    private var hasLocalData: Bool {
        if recordsJSON != "{}" { return true }
        return baseSalary != 2070 || otBase != 2070 || dayHours != 8 || payDays != 21.75
            || otherIncome != 0 || specialPay != 0 || reviewPay != 0 || perfBonusPay != 0
            || positionPay != 0 || mealDeduct != 0 || utilityDeduct != 0 || fullAttendBonus != 150
            || socialPersonal != 0 || otherDeduct != 0 || taxManual != 0
    }

    /// 同步一次：云端更新就拉下来，本机更新就推上去（按修改时间戳，最后写入赢）
    private func syncNow() async {
        guard AppwriteSync.isLoggedIn else { return }
        if syncBusy { return }
        syncBusy = true
        defer { syncBusy = false }
        do {
            let row = try await AppwriteSync.fetchMyRow()
            let remoteMs = row?.updatedAtMs ?? 0
            if let row, remoteMs > Int64(syncModifiedMs), remoteMs != Int64(syncSyncedMs) {
                applyPayload(row.payload, remoteMs: remoteMs)
                syncStatus = "已从云端更新 \(timeText(remoteMs))"
            } else if Int64(syncModifiedMs) > remoteMs || (row == nil && hasLocalData) {
                if Int64(syncModifiedMs) <= remoteMs {
                    syncModifiedMs = Date().timeIntervalSince1970 * 1000
                }
                let payload = buildPayload()
                if let row {
                    try await AppwriteSync.updateRow(row.rowId, payload: payload, updatedAtMs: Int64(syncModifiedMs))
                } else {
                    try await AppwriteSync.createRow(payload: payload, updatedAtMs: Int64(syncModifiedMs))
                }
                syncSyncedMs = syncModifiedMs
                syncStatus = "已同步 \(timeText(Int64(syncModifiedMs)))"
            } else {
                if remoteMs > Int64(syncSyncedMs) { syncSyncedMs = Double(remoteMs) }
                syncStatus = "已是最新 \(timeText(Int64(syncSyncedMs)))"
            }
        } catch {
            syncStatus = "同步失败：\((error as? AppwriteSync.SyncFailure)?.message ?? error.localizedDescription)"
        }
    }

    private func doLogin(register: Bool) {
        let email = syncInputEmail.trimmingCharacters(in: .whitespaces).lowercased()
        let pwd = syncPassword
        guard email.contains("@"), pwd.count >= 8 else {
            syncStatus = "邮箱格式不对，或密码不足 8 位"
            return
        }
        syncBusy = true
        Task {
            defer { syncBusy = false }
            do {
                if register {
                    try await AppwriteSync.signUp(email: email, password: pwd)
                } else {
                    try await AppwriteSync.signIn(email: email, password: pwd)
                }
                awEmail = email
                syncPassword = ""
                syncStatus = register ? "注册成功，正在同步" : "登录成功，正在同步"
                syncBusy = false
                await syncNow()
            } catch {
                syncStatus = (register ? "注册失败：" : "登录失败：")
                    + ((error as? AppwriteSync.SyncFailure)?.message ?? error.localizedDescription)
            }
        }
    }

    private func doLogout() {
        Task { await AppwriteSync.signOut() }
        awEmail = ""
        syncStatus = ""
    }

    /// 批量加班：把同一个加班小时数写进所有已选日期（0 = 清除这些天的加班）
    private func applyBatch() {
        var all = records
        for d in selectedDays {
            let k = key(viewYear, viewMonth, d)
            var rec = all[k] ?? DayRecord()
            rec.overtime = batchHours
            if rec.overtime == 0 && rec.leave == 0 && rec.typeOverride.isEmpty && !rec.night {
                all.removeValue(forKey: k)
            } else {
                all[k] = rec
            }
        }
        saveRecords(all)
        selectedDays.removeAll()
        batchMode = false
    }

    /// 批量设班次：把已选日期统一设为夜班 / 白班（不动加班与请假，保留选区可继续操作）
    private func applyShift(night: Bool) {
        var all = records
        for d in selectedDays {
            let k = key(viewYear, viewMonth, d)
            var rec = all[k] ?? DayRecord()
            rec.night = night
            if rec.overtime == 0 && rec.leave == 0 && rec.typeOverride.isEmpty && !rec.night {
                all.removeValue(forKey: k)
            } else {
                all[k] = rec
            }
        }
        saveRecords(all)
    }

    private func recordBinding(_ day: Int) -> Binding<DayRecord> {
        Binding(
            get: { records[key(viewYear, viewMonth, day)] ?? DayRecord() },
            set: { newValue in
                var all = records
                let k = key(viewYear, viewMonth, day)
                if newValue.overtime == 0 && newValue.leave == 0 && newValue.typeOverride.isEmpty && !newValue.night {
                    all.removeValue(forKey: k)
                } else {
                    all[k] = newValue
                }
                saveRecords(all)
            }
        )
    }

    // MARK: 日期判定

    private func key(_ y: Int, _ m: Int, _ d: Int) -> String { "\(y)-\(m)-\(d)" }

    private func autoKind(year: Int, month: Int, day: Int, weekday: Int) -> DayKind {
        let k = key(year, month, day)
        if HolidayService.legalHolidays(year: year).contains(k) { return .legal }
        if holidays.adjustedWork.contains(k) { return .work }
        if holidays.offDays.contains(k) { return .rest }
        if year == 2026 {
            if Holiday2026.adjustedWork.contains(k) { return .work }
            if Holiday2026.offDays.contains(k) { return .rest }
        }
        return (weekday == 1 || weekday == 7) ? .rest : .work
    }

    private func kind(day: Int) -> DayKind {
        if let rec = records[key(viewYear, viewMonth, day)],
           let override = DayKind(rawValue: rec.typeOverride) {
            return override
        }
        return autoKind(year: viewYear, month: viewMonth, day: day, weekday: weekdayOf(day))
    }

    private var daysInMonth: Int {
        let cal = Calendar.current
        guard let date = cal.date(from: DateComponents(year: viewYear, month: viewMonth, day: 1)),
              let range = cal.range(of: .day, in: .month, for: date)
        else { return 30 }
        return range.count
    }

    private func weekdayOf(_ day: Int) -> Int {
        let cal = Calendar.current
        guard let date = cal.date(from: DateComponents(year: viewYear, month: viewMonth, day: day))
        else { return 2 }
        return cal.component(.weekday, from: date)
    }

    private var firstOffset: Int { (weekdayOf(1) + 5) % 7 }

    /// 显式周行：每周 7 格，月初/月末用 nil 占位。
    /// 旧版用 LazyVGrid + Color.clear 空格占位，月初空白多时（如 11 月空 6 格）
    /// 格子会被挤错位、日期与星期对不上，改成逐行 HStack 后位置写死。
    private var weeks: [[Int?]] {
        var cells: [Int?] = Array(repeating: nil, count: firstOffset)
        cells += (1...daysInMonth).map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map {
            Array(cells[$0..<min($0 + 7, cells.count)])
        }
    }

    private func isToday(_ day: Int) -> Bool {
        let cal = Calendar.current
        let now = Date()
        return viewYear == cal.component(.year, from: now)
            && viewMonth == cal.component(.month, from: now)
            && day == cal.component(.day, from: now)
    }

    // MARK: 计算

    private func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    private var workdayCount: Int {
        (1...daysInMonth).filter { kind(day: $0) == .work }.count
    }
    private var leaveTotal: Double {
        (1...daysInMonth).reduce(0) { $0 + (records[key(viewYear, viewMonth, $1)]?.leave ?? 0) }
    }
    private func otHours(_ kindWanted: DayKind) -> Double {
        (1...daysInMonth).reduce(0) { sum, d in
            kind(day: d) == kindWanted ? sum + (records[key(viewYear, viewMonth, d)]?.overtime ?? 0) : sum
        }
    }

    private var dueHours: Double { Double(workdayCount) * dayHours }
    private var actualHours: Double { max(0, dueHours - leaveTotal) }
    private var fixedPay: Double {
        dueHours > 0 ? r2(baseSalary * actualHours / dueHours) : baseSalary
    }
    private var hourly: Double { payDays > 0 && dayHours > 0 ? otBase / payDays / dayHours : 0 }
    private var otWorkPay: Double { r2(hourly * 1.5 * otHours(.work)) }
    private var otRestPay: Double { r2(hourly * 2.0 * otHours(.rest)) }
    private var otLegalPay: Double { r2(hourly * 3.0 * otHours(.legal)) }
    private var otTotal: Double { r2(otWorkPay + otRestPay + otLegalPay) }
    private var nightCount: Int {
        (1...daysInMonth).filter { records[key(viewYear, viewMonth, $0)]?.night == true }.count
    }
    /// 夜班补贴：¥50 / 天
    private var nightPay: Double { Double(nightCount) * nightRate }
    /// 全勤奖：整月无请假自动发（标准金额可在手填页改，默认 ¥150）
    private var attendPay: Double { leaveTotal == 0 ? fullAttendBonus : 0 }

    /// 绩效合计 = 实际评比 + 其他绩效奖金
    private var performanceTotal: Double { reviewPay + perfBonusPay }

    /// 顶部金额条下方的构成小字：只列非零项
    private var heroCaption: String {
        var parts = ["基本 ¥\(fmt(fixedPay))", "加班 ¥\(fmt(otTotal))"]
        if nightPay > 0 { parts.append("夜班 ¥\(fmt(nightPay))") }
        if performanceTotal > 0 { parts.append("绩效 ¥\(fmt(performanceTotal))") }
        if attendPay > 0 { parts.append("全勤 ¥\(fmt(attendPay))") }
        if positionPay > 0 { parts.append("岗位 ¥\(fmt(positionPay))") }
        return "\(viewMonth) 月实发 · " + parts.joined(separator: " + ")
    }
    /// 个税自动算：国家规定 3% 档，（税前收入 − 社保公积金 − 5000 起征点）× 3%，不为负
    private var autoTax: Double {
        let gross = fixedPay + otTotal + nightPay + specialPay + reviewPay + perfBonusPay
            + positionPay + attendPay + otherIncome
            - mealDeduct - utilityDeduct - otherDeduct
        return r2(max(0, gross - socialPersonal - 5000) * 0.03)
    }
    private var net: Double {
        r2(fixedPay + otTotal + nightPay + specialPay + reviewPay + perfBonusPay
           + positionPay + attendPay + otherIncome
           - socialPersonal - mealDeduct - utilityDeduct - otherDeduct - autoTax)
    }

    private static let moneyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private func fmt(_ x: Double) -> String {
        Self.moneyFormatter.string(from: NSNumber(value: r2(x))) ?? "0.00"
    }

    private func trimNum(_ x: Double) -> String {
        x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x)
    }

    // MARK: 骨架

    var body: some View {
        GeometryReader { proxy in
            let safeTop = proxy.safeAreaInsets.top
            let safeBottom = proxy.safeAreaInsets.bottom

            ZStack(alignment: .top) {
                wallpaper

                VStack(spacing: 0) {
                    headerBar
                        .padding(.horizontal, 12)
                        .padding(.top, safeTop + 6)
                        .padding(.bottom, 8)

                    hero
                        .padding(.bottom, 4)

                    TabView(selection: $page) {
                        pageScroll { calendarPage }.tag(0)
                        pageScroll { composePage }.tag(1)
                        pageScroll { manualPage }.tag(2)
                        pageScroll { myPage }.tag(3)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }

                bottomBar
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 12)
                    .padding(.bottom, max(safeBottom, 10) + 2)

                if focusedField != nil {
                    Button {
                        focusedField = nil
                    } label: {
                        Text("完成")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 20)
                            .frame(height: 40)
                            .background {
                                Capsule().fill(Color.accentColor)
                                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 16)
                    .padding(.bottom, max(safeBottom, 10) + 64)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $editing) { item in
            editorSheet(day: item.id)
        }
        .sheet(isPresented: $showMonthPicker) {
            monthPickerSheet
        }
        .onChange(of: manualSignature) { _, newSig in
            if !suppressSyncMark && newSig != appliedSignature { markLocalChanged() }
        }
        .onAppear {
            if AppwriteSync.isLoggedIn { Task { await syncNow() } }
            Task { await holidays.load(years: [viewYear - 1, viewYear, viewYear + 1]) }
        }
        .onChange(of: viewYear) { _, y in
            Task { await holidays.load(years: [y - 1, y, y + 1]) }
        }
        .preferredColorScheme(appearanceMode == "light" ? .light : appearanceMode == "dark" ? .dark : nil)
    }

    private var wallpaper: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [Color(hex: 0x06131F), Color(hex: 0x0B2F3A), Color(hex: 0x12615A), Color(hex: 0x0A2333)]
                : [Color(hex: 0xDCEAF5), Color(hex: 0xC3E2DE), Color(hex: 0xE6F2FA)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    private func pageScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 12) { content() }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 96)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: 顶栏与金额

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                pickerYear = viewYear
                showMonthPicker = true
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("算工资")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(onWallpaper)
                    HStack(spacing: 3) {
                        Text("\(viewYear) 年 \(viewMonth) 月 · 日历记账")
                            .font(.footnote)
                            .foregroundStyle(onWallpaperSecondary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(onWallpaperSecondary)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Button {
                let now = Date()
                let cal = Calendar.current
                viewYear = cal.component(.year, from: now)
                viewMonth = cal.component(.month, from: now)
            } label: {
                Image(systemName: "calendar")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(onWallpaper)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("回到本月")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var hero: some View {
        VStack(spacing: 0) {
            Text("¥\(fmt(net))")
                .font(.system(size: 56, weight: .thin, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(.snappy, value: net)
            Text(heroCaption)
                .font(.footnote)
                .foregroundStyle(onWallpaperSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .foregroundStyle(onWallpaper)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: 底部浮动条

    private var bottomBar: some View {
        HStack(spacing: 0) {
            glassCircleButton(systemName: "chevron.left", label: "上个月") { shiftMonth(-1) }
            Spacer(minLength: 12)
            pageDots
                .padding(.horizontal, 14)
                .frame(height: 52)
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
            Spacer(minLength: 12)
            glassCircleButton(systemName: "chevron.right", label: "下个月") { shiftMonth(1) }
        }
    }

    private func glassCircleButton(
        systemName: String, label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(onWallpaper)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    private var pageDots: some View {
        HStack(spacing: 7) {
            ForEach(0..<4, id: \.self) { i in
                Button {
                    withAnimation(.snappy(duration: 0.3)) { page = i }
                } label: {
                    Capsule()
                        .fill(page == i ? onWallpaper : onWallpaper.opacity(0.45))
                        .frame(width: page == i ? 20 : 7, height: 7)
                        .frame(width: 18, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(["日历", "构成", "手填", "我的"][i])
            }
        }
        .animation(.snappy(duration: 0.26), value: page)
    }

    // MARK: 第一页 日历

    private var calendarPage: some View {
        glassCard {
            VStack(spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("日历")
                            .font(.headline)
                        Text(batchMode ? "点选或长按后滑动连选多天，统一填加班小时；直接滑动可滚动页面" : "点日期记加班 / 请假 · 红 = 法定假 3 倍 · 蓝 = 休息日 2 倍")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        batchMode.toggle()
                        if !batchMode { selectedDays.removeAll() }
                    } label: {
                        Text(batchMode ? "完成" : "批量加班")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(batchMode ? Color.white : Color.accentColor)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background {
                                Capsule().fill(batchMode ? Color.accentColor : Color.primary.opacity(0.07))
                            }
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 6) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { w in
                        Text(w)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                VStack(spacing: 6) {
                    ForEach(weeks.indices, id: \.self) { wi in
                        HStack(spacing: 6) {
                            ForEach(0..<7, id: \.self) { ci in
                                if let day = weeks[wi][ci] {
                                    dayCell(day)
                                } else {
                                    Color.clear
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 46)
                                }
                            }
                        }
                    }
                }
                .coordinateSpace(name: "calGrid")
                .overlay {
                    if batchMode {
                        GeometryReader { geo in
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .named("calGrid")) { location in
                                    if let day = dayAt(location: location, width: geo.size.width) {
                                        if selectedDays.contains(day) {
                                            selectedDays.remove(day)
                                        } else {
                                            selectedDays.insert(day)
                                        }
                                    }
                                }
                                .gesture(batchSelectGesture(width: geo.size.width))
                        }
                    }
                }
                if batchMode {
                    batchPanel
                }
                Divider()
                statRow("应出勤", "\(trimNum(dueHours)) 小时（\(workdayCount) 个工作日）")
                statRow("请假", "\(trimNum(leaveTotal)) 小时")
                statRow("实际出勤", "\(trimNum(actualHours)) 小时", emphasis: true)
                statRow("夜班", "\(nightCount) 天 × ¥\(fmt(nightRate)) = ¥\(fmt(nightPay))")
            }
        }
    }

    /// 按行列数学命中：格宽 = (总宽 - 6 个间距) / 7，行距 = 格高 46 + 间距 6；空白格与界外返回 nil
    private func dayAt(location: CGPoint, width: CGFloat) -> Int? {
        let cellW = (width - 36) / 7
        guard cellW > 0, location.x >= 0, location.y >= 0 else { return nil }
        let col = Int(location.x / (cellW + 6))
        let row = Int(location.y / 52)
        guard (0..<7).contains(col) else { return nil }
        let day = row * 7 + col - firstOffset + 1
        return (1...daysInMonth).contains(day) ? day : nil
    }

    /// 批量连选手势：长按起手后，首格未选 → 整趟选中；首格已选 → 整趟取消。
    /// 连选手势必须长按起手：普通滑动（滚页面）不会触发连选，
    /// 长按约 0.3 秒后再滑动才连选——否则盖在日历上的手势层会把页面滚动抢走，下滑不动。
    private func batchSelectGesture(width: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3, maximumDistance: 14)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("calGrid")))
            .onChanged { value in
                guard case .second(true, let drag?) = value,
                      let day = dayAt(location: drag.location, width: width)
                else { return }
                // 还在同一格里就跳过：滑动时大多数事件都落在同一格，逐个触发重绘是卡顿主因
                if day == lastDragDay { return }
                lastDragDay = day
                if dragSelecting == nil {
                    dragSelecting = !selectedDays.contains(day)
                }
                if dragSelecting == true {
                    selectedDays.insert(day)
                } else {
                    selectedDays.remove(day)
                }
            }
            .onEnded { _ in
                dragSelecting = nil
                lastDragDay = nil
            }
    }

    private var batchPanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                batchChip("工作日") {
                    selectedDays = Set((1...daysInMonth).filter { kind(day: $0) == .work })
                }
                batchChip("休息日") {
                    selectedDays = Set((1...daysInMonth).filter { kind(day: $0) == .rest })
                }
                batchChip("法定假") {
                    selectedDays = Set((1...daysInMonth).filter { kind(day: $0) == .legal })
                }
                batchChip("全月") { selectedDays = Set(1...daysInMonth) }
                batchChip("清空") { selectedDays.removeAll() }
            }
            Stepper(value: $batchHours, in: 0...24, step: 0.5) {
                HStack {
                    Text("每一天加班")
                    Spacer()
                    Text("\(trimNum(batchHours)) 小时")
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                applyBatch()
            } label: {
                Text(selectedDays.isEmpty
                     ? "先点选日期"
                     : "应用到已选 \(selectedDays.count) 天（填 0 = 清除加班）")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedDays.isEmpty)
            HStack(spacing: 8) {
                Button {
                    applyShift(night: true)
                } label: {
                    Label("设为夜班", systemImage: "moon.fill")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.bordered)
                .disabled(selectedDays.isEmpty)
                Button {
                    applyShift(night: false)
                } label: {
                    Label("设为白班", systemImage: "sun.max.fill")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(.bordered)
                .disabled(selectedDays.isEmpty)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.primary.opacity(0.05))
        }
    }

    private func batchChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .frame(height: 36)
                .background {
                    Capsule().fill(.primary.opacity(0.07))
                }
        }
        .buttonStyle(.plain)
    }

    private func dayCell(_ day: Int) -> some View {
        let k = kind(day: day)
        let rec = records[key(viewYear, viewMonth, day)]
        let wd = weekdayOf(day)
        let today = isToday(day)
        return Button {
            if batchMode {
                if selectedDays.contains(day) {
                    selectedDays.remove(day)
                } else {
                    selectedDays.insert(day)
                }
            } else {
                editing = DayID(id: day)
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cellColor(k))
                if today {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: 1.5)
                }
                if batchMode && selectedDays.contains(day) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: 2.5)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(2)
                }
                if rec?.night == true {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.indigo)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(3)
                }
                VStack(spacing: 1) {
                    Text("\(day)")
                        .font(.system(size: 15, weight: today ? .bold : .medium))
                    if let rec, rec.overtime > 0 {
                        Text("+\(trimNum(rec.overtime))h")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                    } else if let rec, rec.leave > 0 {
                        Text("请假")
                            .font(.system(size: 9))
                            .foregroundStyle(.purple)
                    } else if k == .work && (wd == 1 || wd == 7) {
                        Text("调休班")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(" ")
                            .font(.system(size: 9))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func cellColor(_ k: DayKind) -> Color {
        switch k {
        case .legal: return .red.opacity(0.22)
        case .rest: return .blue.opacity(0.14)
        case .work: return .primary.opacity(0.05)
        }
    }

    // MARK: 第二页 构成

    private var composePage: some View {
        VStack(spacing: 12) {
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("基本工资", subtitle: "按日历出勤自动折算 · 法定假带薪",
                                  trailing: "¥\(fmt(fixedPay))")
                    amountRow("基本工资标准", value: $baseSalary)
                    amountRow("加班费基数", value: $otBase)
                    numberRow("每天小时", value: $dayHours, digits: 1, width: 92)
                    numberRow("月计薪天数", value: $payDays, digits: 2, width: 92)
                    Divider().padding(.vertical, 4)
                    statRow("出勤 \(trimNum(actualHours)) / \(trimNum(dueHours)) 小时",
                            "¥\(fmt(fixedPay))", emphasis: true)
                }
            }
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("加班费", subtitle: "按日期类型自动归类 · 时薪 ¥\(fmt(hourly))",
                                  trailing: "¥\(fmt(otTotal))")
                    statRow("平时加班 1.5 倍 · \(trimNum(otHours(.work))) 小时", "¥\(fmt(otWorkPay))")
                    statRow("双休加班 2 倍 · \(trimNum(otHours(.rest))) 小时", "¥\(fmt(otRestPay))")
                    statRow("国假加班 3 倍 · \(trimNum(otHours(.legal))) 小时", "¥\(fmt(otLegalPay))")
                    Divider().padding(.vertical, 4)
                    statRow("加班费合计", "¥\(fmt(otTotal))", emphasis: true)
                }
            }
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("夜班补贴", subtitle: "日历里标了月亮的天数 × 每晚补贴",
                                  trailing: "¥\(fmt(nightPay))")
                    statRow("夜班天数", "\(nightCount) 天", emphasis: true)
                    amountRow("每晚夜班补贴", value: $nightRate)
                }
            }
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("津贴 · 绩效 · 全勤 · 岗位", subtitle: "在手填页按工资条逐项填 · 全勤整月无请假自动发",
                                  trailing: "¥\(fmt(specialPay + performanceTotal + positionPay + attendPay))")
                    statRow("特殊津贴", "¥\(fmt(specialPay))")
                    statRow("实际评比", "¥\(fmt(reviewPay))")
                    statRow("其他绩效奖金", "¥\(fmt(perfBonusPay))")
                    statRow("岗位补贴", "¥\(fmt(positionPay))")
                    statRow("全勤奖", attendPay > 0
                            ? "¥\(fmt(attendPay))（全勤）"
                            : "¥0.00（本月请假 \(trimNum(leaveTotal)) 小时）")
                }
            }
        }
    }

    // MARK: 第三页 手填

    private var manualPage: some View {
        VStack(spacing: 12) {
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("自己填", subtitle: "按工资条逐项填：津贴、评比、奖金、各项扣款")
                    amountRow("特殊津贴", value: $specialPay)
                    amountRow("实际评比", value: $reviewPay)
                    amountRow("其他绩效奖金", value: $perfBonusPay)
                    amountRow("岗位补贴", value: $positionPay)
                    amountRow("其他应发", value: $otherIncome)
                    amountRow("全勤奖标准", value: $fullAttendBonus)
                    amountRow("社保公积金（个人）", value: $socialPersonal)
                    amountRow("餐费", value: $mealDeduct)
                    amountRow("水电费", value: $utilityDeduct)
                    amountRow("其他扣款", value: $otherDeduct)
                    statRow("个税（自动 3%）", "¥\(fmt(autoTax))")
                }
            }
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("明细", subtitle: "\(viewYear) 年 \(viewMonth) 月构成",
                                  trailing: "¥\(fmt(net))")
                    statRow("基本工资（自动）", "¥\(fmt(fixedPay))")
                    statRow("加班费（自动）", "¥\(fmt(otTotal))")
                    statRow("夜班补贴（自动）", "¥\(fmt(nightPay))")
                    statRow("特殊津贴", "¥\(fmt(specialPay))")
                    statRow("实际评比", "¥\(fmt(reviewPay))")
                    statRow("其他绩效奖金", "¥\(fmt(perfBonusPay))")
                    statRow("岗位补贴", "¥\(fmt(positionPay))")
                    statRow("全勤奖（自动）", "¥\(fmt(attendPay))")
                    statRow("其他应发", "¥\(fmt(otherIncome))")
                    statRow("社保公积金（个人）", "−¥\(fmt(socialPersonal))")
                    statRow("餐费", "−¥\(fmt(mealDeduct))")
                    statRow("水电费", "−¥\(fmt(utilityDeduct))")
                    statRow("其他扣款", "−¥\(fmt(otherDeduct))")
                    statRow("个税（自动 3%）", "−¥\(fmt(autoTax))")
                    Divider().padding(.vertical, 4)
                    statRow("实发", "¥\(fmt(net))", emphasis: true)
                }
            }
            Text("日历联网按国务院放假安排自动判定（\(holidays.status)）：法定假13天3倍、休息日2倍、平时1.5倍，点日期可改类型；联网失败用本地缓存。基本工资、加班费、夜班补贴、全勤奖（整月无请假）自动算，津贴、评比、奖金、餐费、水电等其余按工资条逐项自己填。")
                .font(.footnote)
                .foregroundStyle(onWallpaperSecondary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 第四页 我的

    private var myPage: some View {
        VStack(spacing: 12) {
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("外观", subtitle: "深色模式 / 白天模式 / 跟随系统，切换立即生效")
                    Picker("外观模式", selection: $appearanceMode) {
                        Text("跟随系统").tag("system")
                        Text("白天").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 2)
                }
            }
            glassCard {
                VStack(spacing: 4) {
                    sectionHeader("账号与同步", subtitle: "登录后自动同步到云端；换设备登录同一账号即可恢复数据")
                    if isLoggedIn {
                        statRow("已登录", awEmail)
                        if !syncStatus.isEmpty {
                            Text(syncStatus)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 12) {
                            Button("立即同步") { Task { await syncNow() } }
                                .buttonStyle(.borderedProminent)
                                .disabled(syncBusy)
                            Button("退出登录", role: .destructive) { doLogout() }
                                .buttonStyle(.bordered)
                            Spacer()
                        }
                        .padding(.top, 6)
                    } else {
                        TextField("邮箱", text: $syncInputEmail)
                            .focused($focusedField, equals: "syncEmail")
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.primary.opacity(0.055))
                            }
                        SecureField("密码（至少 8 位）", text: $syncPassword)
                            .focused($focusedField, equals: "syncPassword")
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.primary.opacity(0.055))
                            }
                        if !syncStatus.isEmpty {
                            Text(syncStatus)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 12) {
                            Button("登录") { doLogin(register: false) }
                                .buttonStyle(.borderedProminent)
                                .disabled(syncBusy)
                            Button("注册") { doLogin(register: true) }
                                .buttonStyle(.bordered)
                                .disabled(syncBusy)
                            Spacer()
                        }
                        .padding(.top, 6)
                    }
                }
            }
        }
    }

    // MARK: 每日编辑

    private func editorSheet(day: Int) -> some View {
        let binding = recordBinding(day)
        let auto = autoKind(year: viewYear, month: viewMonth, day: day, weekday: weekdayOf(day))
        let effective = kind(day: day)
        return NavigationStack {
            Form {
                Section("日期类型") {
                    Picker("类型", selection: binding.typeOverride) {
                        Text("自动").tag("")
                        Text("工作日").tag("work")
                        Text("休息日").tag("rest")
                        Text("法定假").tag("legal")
                    }
                    .pickerStyle(.segmented)
                    Text("自动判定：\(auto.label)；当前按：\(effective.label)（加班 \(effective.multiplier, specifier: "%.1f") 倍）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("班次") {
                    Picker("班次", selection: binding.night) {
                        Text("白班").tag(false)
                        Text("夜班").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text("夜班补贴 ¥\(fmt(nightRate)) / 天，自动计入实发；日历上会显示一个月亮标记。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("加班") {
                    Stepper(value: binding.overtime, in: 0...24, step: 0.5) {
                        HStack {
                            Text("加班小时")
                            Spacer()
                            Text("\(trimNum(binding.wrappedValue.overtime)) 小时")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if binding.wrappedValue.overtime > 0 {
                        HStack {
                            Text("这天加班费")
                            Spacer()
                            Text(r2(hourly * effective.multiplier * binding.wrappedValue.overtime),
                                 format: .currency(code: "CNY"))
                                .fontWeight(.semibold)
                        }
                    }
                }
                Section("请假") {
                    Stepper(value: binding.leave, in: 0...24, step: 0.5) {
                        HStack {
                            Text("请假小时")
                            Spacer()
                            Text("\(trimNum(binding.wrappedValue.leave)) 小时")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if binding.wrappedValue.overtime > 0 || binding.wrappedValue.leave > 0
                    || !binding.wrappedValue.typeOverride.isEmpty || binding.wrappedValue.night {
                    Section {
                        Button("清除这天的记录", role: .destructive) {
                            binding.wrappedValue = DayRecord()
                        }
                    }
                }
            }
            .navigationTitle("\(viewYear) 年 \(viewMonth) 月 \(day) 日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { editing = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: 设计组件（参照 WageGlass DesignSystem）

    private func glassCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(18)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.clear)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
            }
    }

    private func sectionHeader(_ title: String, subtitle: String, trailing: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .font(.headline)
                        .monospacedDigit()
                }
            }
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 6)
    }

    private func statRow(_ label: String, _ value: String, emphasis: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline.weight(emphasis ? .semibold : .regular))
                .monospacedDigit()
        }
        .padding(.vertical, 7)
    }

    private func amountRow(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                TextField("0", value: value, format: .number.precision(.fractionLength(0...2)))
                    .focused($focusedField, equals: label)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .monospacedDigit()
                Text("元")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: 138, height: 44)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.primary.opacity(0.055))
            }
        }
        .padding(.vertical, 5)
    }

    private func numberRow(_ label: String, value: Binding<Double>, digits: Int, width: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
            Spacer(minLength: 8)
            TextField("0", value: value, format: .number.precision(.fractionLength(0...digits)))
                .focused($focusedField, equals: label)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .rounded).weight(.medium))
                .monospacedDigit()
                .padding(.horizontal, 12)
                .frame(width: width, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.primary.opacity(0.055))
                }
        }
        .padding(.vertical, 5)
    }

    /// 跳到任意年月（切月时清掉批量选区与格子位置缓存）
    private func jumpTo(year: Int, month: Int) {
        viewYear = year
        viewMonth = month
        batchMode = false
        selectedDays.removeAll()
    }

    private var monthPickerSheet: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack(spacing: 24) {
                    Button { pickerYear -= 1 } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    Text("\(pickerYear) 年")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .frame(minWidth: 96)
                    Button { pickerYear += 1 } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                    spacing: 10
                ) {
                    ForEach(1...12, id: \.self) { m in
                        let selected = pickerYear == viewYear && m == viewMonth
                        Button {
                            jumpTo(year: pickerYear, month: m)
                            showMonthPicker = false
                        } label: {
                            Text("\(m) 月")
                                .font(.body.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button("回到本月") {
                    let now = Date()
                    let cal = Calendar.current
                    jumpTo(year: cal.component(.year, from: now),
                           month: cal.component(.month, from: now))
                    showMonthPicker = false
                }
                .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("选择月份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showMonthPicker = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func shiftMonth(_ delta: Int) {
        var m = viewMonth + delta
        var y = viewYear
        while m < 1 { m += 12; y -= 1 }
        while m > 12 { m -= 12; y += 1 }
        viewMonth = m
        viewYear = y
        batchMode = false
        selectedDays.removeAll()
    }
}
