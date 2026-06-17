import SwiftUI
import UIKit

struct CalendarView: View {
    @EnvironmentObject private var store: DayStackStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var month = Date()
    @State private var selectedDayKey: String?
    let topSafeInset: CGFloat
    let bottomSafeInset: CGFloat

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    private let weekdays = ["일", "월", "화", "수", "목", "금", "토"]

    init(topSafeInset: CGFloat = 0, bottomSafeInset: CGFloat = 0) {
        self.topSafeInset = topSafeInset
        self.bottomSafeInset = bottomSafeInset
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-daystackStartDayDetail") {
            _selectedDayKey = State(initialValue: Date().dayStackKey)
        }
        #endif
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: DayStackLayout.topChromePadding(safeAreaTop: topSafeInset))

                CalendarHeader(month: $month)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 18)

                VStack(spacing: 0) {
                    HStack {
                        ForEach(weekdays, id: \.self) { weekday in
                            Text(weekday)
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(weekday == "일" ? Color(red: 1.0, green: 0.37, blue: 0.34) : DayStackTheme.muted)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 10)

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
                .padding(16)
                .background(Color.white.opacity(0.54), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.78), lineWidth: 1))
                .shadow(color: .black.opacity(0.06), radius: 24, x: 0, y: 12)
                .padding(.horizontal, 20)

                if !store.daySummaries().isEmpty {
                    RecentDaysStrip()
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                }

                Spacer(minLength: 0)
            }
            .padding(.bottom, DayStackLayout.contentBottomPadding(safeAreaBottom: bottomSafeInset) + 16)
        }
        .sheet(item: selectedDayBinding) { day in
            DayDetailView(dayKey: day.id)
                .environmentObject(store)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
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

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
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

            HStack(spacing: 4) {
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

                Image(systemName: "face.smiling")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(DayStackTheme.ink.opacity(0.80))
                    .frame(width: 36, height: 40)
                    .accessibilityHidden(true)
            }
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

struct RecentDaysStrip: View {
    @EnvironmentObject private var store: DayStackStore
    @State private var selectedDayKey: String?

    private var summaries: [DaySummary] {
        store.daySummaries()
    }

    private var isCompactHeight: Bool {
        UIScreen.main.bounds.height <= 700
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("쌓인 하루")
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)

            if summaries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 15, weight: .bold))
                    Text("아직 쌓인 하루가 없어요")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(DayStackTheme.muted.opacity(0.72))
                .padding(.horizontal, 16)
                .frame(height: 52)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.42), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.68), lineWidth: 1))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(summaries) { summary in
                            Button {
                                HapticManager.selectionChanged()
                                selectedDayKey = summary.dayKey
                            } label: {
                                if isCompactHeight {
                                    HStack(spacing: 8) {
                                        Text(summary.dayKey)
                                            .font(.system(size: 12, weight: .heavy))
                                            .foregroundStyle(DayStackTheme.ink)
                                        Spacer(minLength: 0)
                                        Text("\(summary.count)개")
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundStyle(DayStackTheme.muted)
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(width: 150, height: 52)
                                    .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.74), lineWidth: 1))
                                } else {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(summary.dayKey)
                                            .font(.system(size: 12, weight: .heavy))
                                            .foregroundStyle(DayStackTheme.ink)
                                        Text("\(summary.count)개 스티커")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(DayStackTheme.muted)
                                    }
                                    .padding(16)
                                    .frame(width: 148, alignment: .leading)
                                    .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.74), lineWidth: 1))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .sheet(item: selectedDayBinding) { day in
            DayDetailView(dayKey: day.id)
                .environmentObject(store)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var selectedDayBinding: Binding<SelectedDay?> {
        Binding(
            get: { selectedDayKey.map(SelectedDay.init(id:)) },
            set: { selectedDayKey = $0?.id }
        )
    }
}

struct DayDetailView: View {
    @EnvironmentObject private var store: DayStackStore
    @Environment(\.dismiss) private var dismiss
    @State private var previewImage: UIImage?
    @State private var previewTask: Task<Void, Never>?
    @State private var shareItem: ShareItem?
    @State private var isSavingToPhotos = false
    @State private var isPreparingShare = false
    @State private var saveResultMessage = ""
    @State private var showSaveResult = false
    @State private var showPhotoSettingsAction = false
    @State private var showDeleteConfirmation = false

    let dayKey: String

    private var records: [StickerRecord] {
        store.stickers(for: dayKey)
    }

    var body: some View {
        GeometryReader { proxy in
            let topPadding = DayStackLayout.modalTopChromePadding(height: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
            let bottomPadding = max(18, proxy.safeAreaInsets.bottom + 16)
            let headerHeight: CGFloat = 46
            let spacing: CGFloat = 16
            let previewMaxHeight = max(280, proxy.size.height - topPadding - headerHeight - spacing - bottomPadding)

            ZStack {
                Image("AppPaperBackground")
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: spacing) {
                        detailHeader
                            .padding(.horizontal, 22)
                            .padding(.top, topPadding)

                        previewPane(maxHeight: previewMaxHeight)
                            .padding(.horizontal, 22)

                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, bottomPadding)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onAppear(perform: preparePreview)
        .onDisappear {
            previewTask?.cancel()
        }
        .onChange(of: records.count) { _, _ in
            preparePreview()
        }
        .sheet(item: $shareItem) { item in
            ActivityView(activityItems: [item.url])
        }
        .confirmationDialog("이 날짜의 스티커를 모두 삭제할까요?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("삭제", role: .destructive) {
                store.deleteDay(dayKey)
                HapticManager.success()
                dismiss()
            }
            Button("취소", role: .cancel) {}
        }
        .alert("사진 저장", isPresented: $showSaveResult) {
            if showPhotoSettingsAction {
                Button("설정 열기") {
                    openAppSettings()
                }
            }
            Button("확인", role: .cancel) {}
        } message: {
            Text(saveResultMessage)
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
            Button {
                Task {
                    await prepareShare()
                }
            } label: {
                HeaderCircleIcon(systemName: isPreparingShare ? "hourglass" : "square.and.arrow.up")
            }
            .disabled(records.isEmpty || isPreparingShare)
            .opacity(records.isEmpty ? 0.45 : 1)
            .accessibilityLabel(isPreparingShare ? "공유 이미지 준비 중" : "하루 이미지 공유")
            Button {
                Task {
                    await saveToPhotos()
                }
            } label: {
                HeaderCircleIcon(systemName: isSavingToPhotos ? "hourglass" : "square.and.arrow.down")
            }
            .disabled(records.isEmpty || isSavingToPhotos)
            .opacity(records.isEmpty ? 0.45 : 1)
            .accessibilityLabel(isSavingToPhotos ? "사진 저장 중" : "사진 앱에 저장")
            Button {
                HapticManager.warning()
                showDeleteConfirmation = true
            } label: {
                HeaderCircleIcon(systemName: "trash")
            }
            .disabled(records.isEmpty)
            .opacity(records.isEmpty ? 0.45 : 1)
            .accessibilityLabel("이 날짜 스티커 삭제")
        }
        .frame(height: 46)
    }

    private func previewPane(maxHeight: CGFloat) -> some View {
        ZStack {
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.72), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 18, x: 0, y: 10)
            } else {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.white.opacity(0.42))
                    .overlay {
                        ProgressView()
                            .tint(DayStackTheme.blushDeep)
                    }
                    .aspectRatio(DayStackRenderSizing.aspectRatio, contentMode: .fit)
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(.white.opacity(0.72), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 18, x: 0, y: 10)
            }

            if records.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 38, weight: .semibold))
                    Text("아직 쌓인 스티커가 없어요")
                        .font(.system(size: 16, weight: .heavy))
                }
                .foregroundStyle(DayStackTheme.muted.opacity(0.72))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: maxHeight)
    }

    private var dayTitle: String {
        guard let date = DayStackFormatters.dayKey.date(from: dayKey) else { return dayKey }
        return DayStackFormatters.displayDate.string(from: date)
    }

    private func preparePreview() {
        previewTask?.cancel()
        previewImage = nil
        previewTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            let image = await store.renderedDayImageAsync(dayKey: dayKey, size: DayStackRenderSizing.previewSize)
            guard !Task.isCancelled else { return }
            previewImage = image
        }
    }

    @MainActor
    private func prepareShare() async {
        guard !records.isEmpty else { return }
        isPreparingShare = true
        HapticManager.softTap()
        defer { isPreparingShare = false }
        await Task.yield()

        guard let url = await store.shareImageURL(for: dayKey) else {
            HapticManager.warning()
            saveResultMessage = "공유 이미지를 만들지 못했습니다."
            showSaveResult = true
            return
        }
        shareItem = ShareItem(url: url)
    }

    @MainActor
    private func saveToPhotos() async {
        guard !records.isEmpty else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        await Task.yield()
        let image = await store.renderedDayImageAsync(dayKey: dayKey, size: DayStackRenderSizing.exportSize)

        do {
            try await PhotoLibrarySaver.save(image)
            HapticManager.success()
            saveResultMessage = "DayStack 이미지가 사진 앱에 저장됐습니다."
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

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = controller.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: controller.view.bounds.midX,
            y: controller.view.bounds.midY,
            width: 0,
            height: 0
        )
        controller.popoverPresentationController?.permittedArrowDirections = []
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct HeaderCircleIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(DayStackTheme.ink)
            .frame(width: 42, height: 42)
            .background(.ultraThinMaterial, in: Circle())
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay(Circle().stroke(DayStackTheme.glassStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 4)
    }
}
