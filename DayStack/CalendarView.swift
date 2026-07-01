import SwiftUI
import UIKit

struct CalendarView: View {
    @EnvironmentObject private var store: DayStackStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var month = Date()
    @State private var selectedDayKey: String?
    let topSafeInset: CGFloat
    let bottomSafeInset: CGFloat
    let isSearchActive: Bool
    let searchQuery: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    private let weekdays = ["일", "월", "화", "수", "목", "금", "토"]

    init(topSafeInset: CGFloat = 0, bottomSafeInset: CGFloat = 0, isSearchActive: Bool = false, searchQuery: String = "") {
        self.topSafeInset = topSafeInset
        self.bottomSafeInset = bottomSafeInset
        self.isSearchActive = isSearchActive
        self.searchQuery = searchQuery
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-daystackStartDayDetail") {
            _selectedDayKey = State(initialValue: Date().dayStackKey)
        }
        #endif
    }

    var body: some View {
        Group {
            if isSearchActive {
                searchResultsView
            } else {
                calendarGridView
            }
        }
        .sheet(item: selectedDayBinding) { day in
            DayDetailView(dayKey: day.id)
                .environmentObject(store)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var calendarGridView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Color.clear.frame(height: DayStackLayout.topChromePadding(safeAreaTop: topSafeInset))

                CalendarHeader(month: $month)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 18)

                VStack(spacing: 0) {
                    weekdayHeader
                    calendarCellsGrid
                }
                .padding(16)
                .background(Color.white.opacity(0.54), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.78), lineWidth: 1))
                .shadow(color: .black.opacity(0.06), radius: 24, x: 0, y: 12)
                .padding(.horizontal, 20)

                Spacer(minLength: 0)
            }
            .padding(.bottom, DayStackLayout.contentBottomPadding(safeAreaBottom: bottomSafeInset) + 16)
        }
    }

    private var weekdayHeader: some View {
        HStack {
            ForEach(weekdays, id: \.self) { weekday in
                Text(weekday)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(weekday == "일" ? Color(red: 1.0, green: 0.37, blue: 0.34) : DayStackTheme.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
    }

    private var calendarCellsGrid: some View {
        LazyVGrid(columns: columns, spacing: 0) {
            ForEach(calendarCells(), id: \.id) { cell in
                Button {
                    if let date = cell.date {
                        HapticManager.selectionChanged()
                        selectedDayKey = date.dayStackKey
                    }
                } label: {
                    CalendarDayCell(cell: cell, records: records(for: cell.date))
                        .frame(height: dayCellHeight)
                }
                .buttonStyle(.plain)
                .disabled(cell.date == nil)
            }
        }
    }

    private var searchResultsView: some View {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = store.searchStickers(matching: searchQuery)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Color.clear.frame(height: DayStackLayout.topChromePadding(safeAreaTop: topSafeInset))

                VStack(alignment: .leading, spacing: 4) {
                    Text(trimmedQuery.isEmpty ? "검색" : "\"\(trimmedQuery)\"")
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(DayStackTheme.ink)
                        .lineLimit(1)
                    Text(trimmedQuery.isEmpty ? "스티커 이름을 입력해 주세요" : "\(results.count)개의 스티커")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(DayStackTheme.muted)
                }
                .padding(.horizontal, 22)

                if trimmedQuery.isEmpty {
                    CalendarEmptyListMessage(systemName: "magnifyingglass", text: "아래 검색창에서 이름을 입력하세요")
                        .padding(.horizontal, 20)
                } else if results.isEmpty {
                    CalendarEmptyListMessage(systemName: "square.stack.3d.up.slash", text: "일치하는 스티커가 없어요")
                        .padding(.horizontal, 20)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(results) { record in
                            StickerListRow(record: record)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, DayStackLayout.contentBottomPadding(safeAreaBottom: bottomSafeInset) + 96)
        }
        .scrollIndicators(.hidden)
    }

    private var selectedDayBinding: Binding<SelectedDay?> {
        Binding(
            get: { selectedDayKey.map(SelectedDay.init(id:)) },
            set: { selectedDayKey = $0?.id }
        )
    }

    private var dayCellHeight: CGFloat {
        if UIScreen.main.bounds.height <= 700 {
            return 54
        }
        return dynamicTypeSize.isAccessibilitySize ? 72 : 82
    }

    private func records(for date: Date?) -> [StickerRecord] {
        guard let date else { return [] }
        return store.stickers(for: date.dayStackKey)
    }

    private func calendarCells() -> [CalendarCell] {
        let calendar = Calendar.current
        guard
            let interval = calendar.dateInterval(of: .month, for: month),
            let range = calendar.range(of: .day, in: .month, for: month)
        else { return [] }

        let firstWeekday = calendar.component(.weekday, from: interval.start) - 1
        var cells: [CalendarCell] = (0..<firstWeekday).map { CalendarCell(index: $0, date: nil, isToday: false) }
        for day in range {
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: interval.start) else { continue }
            cells.append(CalendarCell(index: cells.count, date: date, isToday: calendar.isDateInToday(date)))
        }
        while cells.count % 7 != 0 {
            cells.append(CalendarCell(index: cells.count, date: nil, isToday: false))
        }
        return cells
    }
}

struct SelectedDay: Identifiable {
    let id: String
}

struct CalendarCell: Identifiable {
    let index: Int
    let date: Date?
    let isToday: Bool

    var id: String {
        if let date { return date.dayStackKey }
        return "empty-\(index)"
    }
}

struct CalendarHeader: View {
    @Binding var month: Date

    var body: some View {
        HStack {
            Button {
                HapticManager.selectionChanged()
                shiftMonth(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DayStackTheme.ink.opacity(0.72))
                    .frame(width: 36, height: 40)
            }
            .accessibilityLabel("이전 달")

            Spacer()

            Text(DayStackFormatters.monthTitle.string(from: month))
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)

            Spacer()

            Button {
                HapticManager.selectionChanged()
                shiftMonth(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DayStackTheme.ink.opacity(0.72))
                    .frame(width: 36, height: 40)
            }
            .accessibilityLabel("다음 달")
        }
        .foregroundStyle(DayStackTheme.ink)
    }

    private func shiftMonth(_ value: Int) {
        month = Calendar.current.date(byAdding: .month, value: value, to: month) ?? month
    }
}

struct CalendarDayCell: View {
    let cell: CalendarCell
    let records: [StickerRecord]
    @EnvironmentObject private var store: DayStackStore

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let stickerSide = min(42, max(28, min(width * 0.78, height * 0.58)))
            let badgeFontSize = min(9, max(7, height * 0.12))

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.white.opacity(cell.date == nil ? 0.12 : 0.36))
                    .border(Color(red: 0.44, green: 0.34, blue: 0.38).opacity(0.08), width: 0.5)

                if let date = cell.date {
                    Text("\(Calendar.current.component(.day, from: date))")
                        .font(.system(size: 12, weight: cell.isToday ? .heavy : .semibold))
                        .foregroundStyle(cell.isToday ? DayStackTheme.blushDeep : DayStackTheme.ink.opacity(0.80))
                        .padding(6)

                    if let record = records.first, let image = store.image(for: record) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: stickerSide, height: stickerSide)
                            .position(x: width * 0.54, y: height * 0.60)
                    }

                    if records.count > 1 {
                        Text("+\(records.count - 1)")
                            .font(.system(size: badgeFontSize, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.36, green: 0.73, blue: 0.64), in: Capsule())
                            .position(x: min(width - 12, width * 0.76), y: min(height - 10, height * 0.74))
                    }
                }
            }
        }
    }
}

struct DayDetailView: View {
    @EnvironmentObject private var store: DayStackStore

    let dayKey: String

    private var records: [StickerRecord] {
        store.stickers(for: dayKey)
    }

    var body: some View {
        GeometryReader { proxy in
            let topPadding = DayStackLayout.modalTopChromePadding(height: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
            let bottomPadding = max(28, proxy.safeAreaInsets.bottom + 20)

            ZStack {
                Image("AppPaperBackground")
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        detailHeader
                            .padding(.horizontal, 22)
                            .padding(.top, topPadding)

                        if records.isEmpty {
                            CalendarEmptyListMessage(systemName: "square.stack.3d.up", text: "이 날짜에는 스티커가 없어요")
                                .padding(.horizontal, 20)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(records) { record in
                                    StickerListRow(record: record)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, bottomPadding)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var detailHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(dayTitle)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(DayStackTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .allowsTightening(true)
                Text("\(records.count)개의 스티커")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(DayStackTheme.muted)
                    .lineLimit(1)
            }
            Spacer()
        }
        .frame(height: 46)
    }

    private var dayTitle: String {
        guard let date = DayStackFormatters.dayKey.date(from: dayKey) else { return dayKey }
        return DayStackFormatters.displayDate.string(from: date)
    }
}

struct CalendarEmptyListMessage: View {
    let systemName: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .bold))
            Text(text)
                .font(.system(size: 14, weight: .heavy))
        }
        .foregroundStyle(DayStackTheme.muted.opacity(0.72))
        .padding(.horizontal, 16)
        .frame(height: 58)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.72), lineWidth: 1))
    }
}

struct StickerListRow: View {
    @EnvironmentObject private var store: DayStackStore
    @State private var isSaving = false
    @State private var saveResultMessage = ""
    @State private var showSaveResult = false
    @State private var showPhotoSettingsAction = false
    @State private var showDeleteConfirmation = false
    @FocusState private var isNameFieldFocused: Bool

    let record: StickerRecord

    private var liveRecord: StickerRecord {
        store.stickers.first { $0.id == record.id } ?? record
    }

    var body: some View {
        HStack(spacing: 12) {
            stickerImage

            VStack(alignment: .leading, spacing: 8) {
                TextField("이름을 정해주세요", text: labelBinding)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(DayStackTheme.ink)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.done)
                    .focused($isNameFieldFocused)

                Text(liveRecord.dayKey)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DayStackTheme.muted.opacity(0.78))
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                rowButton(systemName: isSaving ? "hourglass" : "square.and.arrow.down") {
                    Task { await saveSticker() }
                }
                .disabled(isSaving)
                .accessibilityLabel(isSaving ? "스티커 저장 중" : "스티커 저장")

                rowButton(systemName: "trash") {
                    HapticManager.warning()
                    showDeleteConfirmation = true
                }
                .accessibilityLabel("스티커 삭제")
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.56), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.78), lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 14, x: 0, y: 7)
        .dayStackLiftedAboveKeyboard(when: isNameFieldFocused, clearance: 16)
        .confirmationDialog("이 스티커를 삭제할까요?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("삭제", role: .destructive) {
                store.delete(liveRecord)
                HapticManager.success()
            }
            Button("취소", role: .cancel) {}
        }
        .alert("스티커 저장", isPresented: $showSaveResult) {
            if showPhotoSettingsAction {
                Button("설정 열기") { openAppSettings() }
            }
            Button("확인", role: .cancel) {}
        } message: {
            Text(saveResultMessage)
        }
    }

    private var labelBinding: Binding<String> {
        Binding(
            get: { liveRecord.label },
            set: { store.updateStickerLabel(id: record.id, label: $0) }
        )
    }

    private var stickerImage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.62))

            if let image = store.image(for: liveRecord) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(7)
            } else {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(DayStackTheme.muted.opacity(0.6))
            }
        }
        .frame(width: 74, height: 74)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.82), lineWidth: 1))
    }

    private func rowButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(DayStackTheme.ink)
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.white.opacity(0.18), in: Circle())
                .overlay(Circle().stroke(DayStackTheme.glassStroke, lineWidth: 1))
        }
    }

    @MainActor
    private func saveSticker() async {
        guard !isSaving else { return }
        guard let image = store.image(for: liveRecord) else {
            saveResultMessage = "저장할 스티커를 찾지 못했습니다."
            showPhotoSettingsAction = false
            showSaveResult = true
            return
        }

        isSaving = true
        defer { isSaving = false }

        do {
            try await PhotoLibrarySaver.savePNG(image, fileName: "DayStack-Sticker-\(liveRecord.id.uuidString).png")
            HapticManager.success()
            saveResultMessage = "스티커 PNG가 사진 앱에 저장됐습니다."
            showPhotoSettingsAction = false
        } catch {
            HapticManager.warning()
            saveResultMessage = error.localizedDescription
            if case PhotoLibrarySaveError.denied = error {
                showPhotoSettingsAction = true
            } else {
                showPhotoSettingsAction = false
            }
        }
        showSaveResult = true
    }
}

private func openAppSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}
