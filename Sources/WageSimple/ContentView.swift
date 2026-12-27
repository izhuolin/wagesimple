import SwiftUI

enum DayKind: String, Codable, CaseIterable {
    case work, rest, legal
    var label: String {
        switch self {
        case .work: return "工作日 1.5倍"
        case .rest: return "休息日 2倍"
        case .legal: return "法定假 3倍"
        }
    }
    var multiplier: Double {
        switch self {
        case .work: return 1.5
        case .rest: return 2
        case .legal: return 3
        }
    }
}

struct DayRecord: Codable {
    var overtime: Double = 0
    var leave: Double = 0
    var typeOverride: DayKind? = nil
    var night: Bool = false
}

struct ContentView: View {
    @StateObject private var holidays = HolidayService()

    @AppStorage("baseSalary") private var baseSalary: Double = 2070
    @AppStorage("otBase") private var otBase: Double = 2070
    @AppStorage("specialPay") private var specialPay: Double = 1000
    @AppStorage("reviewPay") private var reviewPay: Double = 0
    @AppStorage("perfBonusPay") private var perfBonusPay: Double = 400
    @AppStorage("positionPay") private var positionPay: Double = 200
    @AppStorage("fullAttendBonus") private var fullAttendBonus: Double = 150
    @AppStorage("mealDeduct") private var mealDeduct: Double = 75
    @AppStorage("utilityDeduct") private var utilityDeduct: Double = 0
    @AppStorage("socialPersonal") private var socialPersonal: Double = 666.20
    @AppStorage("otherDeduct") private var otherDeduct: Double = 0
    @AppStorage("taxManual") private var taxManual: Double = 0
    @AppStorage("recordsJSON") private var recordsJSON: String = "{}"

    @State private var viewYear: Int = Calendar.current.component(.year, from: Date())
    @State private var viewMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var editingDay: Int? = nil
    @State private var batchMode: Bool = false
    @State private var selectedDays: Set<Int> = []
    @State private var batchHours: Double = 3
    @State private var batchShift: Int = 0 // 0不改 1白班 2晚班

    private var records: [String: DayRecord] {
        (try? JSONDecoder().decode([String: DayRecord].self, from: Data(recordsJSON.utf8))) ?? [:]
    }
    private func save(_ map: [String: DayRecord]) {
        if let data = try? JSONEncoder().encode(map) { recordsJSON = String(decoding: data, as: UTF8.self) }
    }
    private func key(_ day: Int) -> String { HolidayService.key(viewYear, viewMonth, day) }

    private var daysInMonth: Int {
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: viewYear, month: viewMonth, day: 1))!
        return cal.range(of: .day, in: .month, for: date)!.count
    }
    private func weekdayOf(_ day: Int) -> Int { // 1=周日
        let cal = Calendar.current
        let date = cal.date(from: DateComponents(year: viewYear, month: viewMonth, day: day))!
        return cal.component(.weekday, from: date)
    }

    /// 日期类型：手动覆盖 > 法定假(3倍) > 联网放假日(2倍) > 调休补班(工作日) > 周末
    func kind(day: Int) -> DayKind {
        if let override = records[key(day)]?.typeOverride { return override }
        let k = key(day)
        if holidays.legalDays.contains(k) { return .legal }
        if holidays.offDays.contains(k) { return .rest }
        if holidays.adjustedWork.contains(k) { return .work }
        let wd = weekdayOf(day)
        return (wd == 1 || wd == 7) ? .rest : .work
    }

    private var hourly: Double { otBase / 174 }
    private func otHours(_ kind: DayKind) -> Double {
        (1...daysInMonth).reduce(0) { sum, d in
            self.kind(day: d) == kind ? sum + (records[key(d)]?.overtime ?? 0) : sum
        }
    }
    private var otTotal: Double {
        hourly * (otHours(.work) * 1.5 + otHours(.rest) * 2 + otHours(.legal) * 3)
    }
    private var nightCount: Int {
        (1...daysInMonth).filter { records[key($0)]?.night == true }.count
    }
    private var leaveTotal: Double {
        (1...daysInMonth).reduce(0) { $0 + (records[key($1)]?.leave ?? 0) }
    }
    private var workdayCount: Int {
        (1...daysInMonth).filter { kind(day: $0) == .work }.count
    }
    private var fixedPay: Double {
        // 基本工资按出勤折算，法定假带薪不扣；请假按工作日比例扣
        guard workdayCount > 0 else { return baseSalary }
        let ratio = max(0, (Double(workdayCount) - leaveTotal) / Double(workdayCount))
        return baseSalary * min(1, ratio)
    }
    private var net: Double {
        fixedPay + otTotal + Double(nightCount) * 50
            + specialPay + reviewPay + perfBonusPay + positionPay
            + (leaveTotal == 0 ? fullAttendBonus : 0)
            - mealDeduct - utilityDeduct - socialPersonal - otherDeduct - taxManual
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.93, green: 0.96, blue: 1), Color(.systemGroupedBackground)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    hero
                    calendarCard
                    manualForm
                    Text(holidays.status)
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("红=法定假3倍 · 蓝=休息日2倍 · 平时1.5倍，点日期记加班/请假/夜班")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .task { await holidays.load(years: [viewYear - 1, viewYear, viewYear + 1]) }
        .onChange(of: viewYear) { _, y in
            Task { await holidays.load(years: [y - 1, y, y + 1]) }
        }
        .sheet(item: Binding(
            get: { editingDay.map { DayID(id: $0) } },
            set: { editingDay = $0?.id }
        )) { item in
            editor(day: item.id)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: "\(viewYear)年\(viewMonth)月 · 日历记账")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button { shiftMonth(-1) } label: {
                    Image(systemName: "chevron.left").foregroundStyle(.white)
                }
                Button { shiftMonth(1) } label: {
                    Image(systemName: "chevron.right").foregroundStyle(.white)
                }
            }
            Text("预计实发")
                .font(.footnote).foregroundStyle(.white.opacity(0.85))
            Text("¥\(net, specifier: "%.2f")")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            HStack(spacing: 18) {
                heroStat("基本", fixedPay)
                heroStat("加班", otTotal)
                heroStat("夜班", Double(nightCount) * 50)
            }
            Text("平时 \(otHours(.work), specifier: "%g")h×1.5 · 双休 \(otHours(.rest), specifier: "%g")h×2 · 国假 \(otHours(.legal), specifier: "%g")h×3 · 时薪 ¥\(hourly, specifier: "%.2f")")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.42, blue: 0.95),
                                    Color(red: 0.45, green: 0.30, blue: 0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .shadow(color: .blue.opacity(0.35), radius: 14, y: 6)
    }

    private func heroStat(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.8))
            Text("¥\(value, specifier: "%.0f")")
                .font(.headline).foregroundStyle(.white)
        }
    }

    private var batchBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text(batchMode ? "已选 \(selectedDays.count) 天" : "点日期记加班")
                    .font(.subheadline.bold())
                Spacer()
                Button(batchMode ? "退出批量" : "批量编辑") {
                    batchMode.toggle()
                    if !batchMode { selectedDays.removeAll() }
                }
                .font(.subheadline)
            }
            if batchMode {
                HStack(spacing: 10) {
                    Stepper(value: $batchHours, in: 0...16, step: 0.5) {
                        Text("加班 \(batchHours, specifier: "%g") 小时")
                            .font(.subheadline)
                    }
                    Button("应用") { applyBatch() }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedDays.isEmpty)
                }
                Picker("班次", selection: $batchShift) {
                    Text("班次不改").tag(0)
                    Text("白班").tag(1)
                    Text("晚班").tag(2)
                }
                .pickerStyle(.segmented)
                Text("点选多天，统一填加班小时和班次；加班填 0 = 清除加班，晚班自动 +¥50/天")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func applyBatch() {
        var map = records
        for day in selectedDays {
            var rec = map[key(day)] ?? DayRecord()
            rec.overtime = batchHours
            if batchShift == 1 { rec.night = false }
            if batchShift == 2 { rec.night = true }
            map[key(day)] = rec
        }
        save(map)
        selectedDays.removeAll()
        batchMode = false
    }

    private var calendarCard: some View {
        VStack(spacing: 10) {
            batchBar
            calendarGrid
            if leaveTotal > 0 {
                Text("本月请假 \(leaveTotal, specifier: "%g") 天，全勤奖 ¥0")
                    .font(.footnote).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22))
    }

    private var header: some View {
        HStack {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(verbatim: "\(viewYear)年\(viewMonth)月").font(.title3.bold())
            Spacer()
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
        }
    }

    private func shiftMonth(_ delta: Int) {
        var m = viewMonth + delta, y = viewYear
        if m < 1 { m = 12; y -= 1 }
        if m > 12 { m = 1; y += 1 }
        viewMonth = m; viewYear = y
    }

    private var calendarGrid: some View {
        let firstWeekday = weekdayOf(1) // 1=周日
        let blanks = firstWeekday - 1
        let cells: [Int?] = Array(repeating: nil, count: blanks) + (1...daysInMonth).map { Optional($0) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
            ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) {
                Text($0).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    dayCell(day)
                } else {
                    Color.clear.frame(height: 48)
                }
            }
        }
    }

    private func dayCell(_ day: Int) -> some View {
        let k = kind(day: day)
        let rec = records[key(day)]
        return Button {
            if batchMode {
                if selectedDays.contains(day) { selectedDays.remove(day) }
                else { selectedDays.insert(day) }
            } else {
                editingDay = day
            }
        } label: {
            VStack(spacing: 2) {
                Text("\(day)")
                    .font(.body)
                    .foregroundStyle(k == .legal ? .red : (k == .rest ? .blue : .primary))
                HStack(spacing: 2) {
                    if rec?.night == true { Image(systemName: "moon.fill").font(.system(size: 8)) }
                    if let ot = rec?.overtime, ot > 0 {
                        Text("\(ot, specifier: "%g")h").font(.system(size: 9))
                    }
                    if let lv = rec?.leave, lv > 0 {
                        Text("假").font(.system(size: 9)).foregroundStyle(.orange)
                    }
                }
            }
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(selectedDays.contains(day) ? Color.accentColor : Color.clear, lineWidth: 2))
            .background(RoundedRectangle(cornerRadius: 12).fill(
                k == .legal ? Color.red.opacity(0.12) :
                k == .rest ? Color.blue.opacity(0.10) : Color.secondary.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("预计实发 ¥\(net, specifier: "%.2f")").font(.title2.bold())
            Text("基本工资（自动）¥\(fixedPay, specifier: "%.2f") · \(workdayCount)个工作日")
            Text("加班费（自动）¥\(otTotal, specifier: "%.2f") · 时薪 ¥\(hourly, specifier: "%.2f")")
            Text("平时 \(otHours(.work), specifier: "%g")h×1.5 · 双休 \(otHours(.rest), specifier: "%g")h×2 · 国假 \(otHours(.legal), specifier: "%g")h×3")
                .font(.footnote).foregroundStyle(.secondary)
            Text("夜班补贴（自动）\(nightCount)天 × ¥50 = ¥\(Double(nightCount) * 50, specifier: "%.2f")")
            if leaveTotal > 0 {
                Text("本月请假 \(leaveTotal, specifier: "%g") 天，全勤奖 ¥0").foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var manualForm: some View {
        Form {
            Section("基本") {
                moneyRow("基本工资标准", $baseSalary)
                moneyRow("加班费基数", $otBase)
            }
            Section("津贴 · 绩效 · 全勤 · 岗位") {
                moneyRow("津贴", $specialPay)
                moneyRow("评比", $reviewPay)
                moneyRow("其他绩效奖金", $perfBonusPay)
                moneyRow("岗位", $positionPay)
                moneyRow("全勤奖", $fullAttendBonus)
            }
            Section("扣款") {
                moneyRow("餐费", $mealDeduct)
                moneyRow("水电", $utilityDeduct)
                moneyRow("社保公积金（个人）", $socialPersonal)
                moneyRow("其他扣款", $otherDeduct)
                moneyRow("个税（手填）", $taxManual)
            }
        }
        .scrollDisabled(true)
        .frame(height: 560)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func moneyRow(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
        }
    }

    private func editor(day: Int) -> some View {
        let k = key(day)
        let binding = Binding<DayRecord>(
            get: { records[k] ?? DayRecord() },
            set: { newValue in
                var map = records
                map[k] = newValue
                save(map)
            }
        )
        return NavigationStack {
            Form {
                Section("\(viewYear)-\(viewMonth)-\(day) · \(kind(day: day).label)") {
                    HStack {
                        Text("加班小时")
                        Spacer()
                        TextField("0", value: binding.overtime, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    }
                    HStack {
                        Text("请假天数")
                        Spacer()
                        TextField("0", value: binding.leave, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    }
                    Toggle("夜班（¥50）", isOn: binding.night)
                    Picker("日期类型", selection: binding.typeOverride) {
                        Text("自动").tag(DayKind?.none)
                        ForEach(DayKind.allCases, id: \.self) { kind in
                            Text(kind.label).tag(DayKind?.some(kind))
                        }
                    }
                }
                Section {
                    Button("清除这天的记录", role: .destructive) {
                        var map = records
                        map.removeValue(forKey: k)
                        save(map)
                        editingDay = nil
                    }
                }
            }
            .navigationTitle("记一天")
            .toolbar {
                Button("完成") { editingDay = nil }
            }
        }
        .presentationDetents([.medium])
    }
}

struct DayID: Identifiable { let id: Int }
