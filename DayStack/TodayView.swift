import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: DayStackStore
    @State private var showStickerSaveResult = false
    @State private var stickerSaveResultMessage = ""
    @State private var isSavingSticker = false

    let topSafeInset: CGFloat
    let bottomSafeInset: CGFloat
    let onCalendarTap: () -> Void
    let onSettingsTap: () -> Void
    let onAddTap: () -> Void

    private var todayKey: String { Date().dayStackKey }

    init(topSafeInset: CGFloat = 0, bottomSafeInset: CGFloat = 0, onCalendarTap: @escaping () -> Void, onSettingsTap: @escaping () -> Void, onAddTap: @escaping () -> Void) {
        self.topSafeInset = topSafeInset
        self.bottomSafeInset = bottomSafeInset
        self.onCalendarTap = onCalendarTap
        self.onSettingsTap = onSettingsTap
        self.onAddTap = onAddTap
    }

    // Matches the solid sage color at the very top of TodayCanvasPaper.png
    private static let canvasSky = Color(red: 209.0 / 255.0, green: 229.0 / 255.0, blue: 219.0 / 255.0)

    var body: some View {
        GeometryReader { proxy in
            let records = store.stickers(for: todayKey)
            let topPad = DayStackLayout.topChromePadding(safeAreaTop: topSafeInset)
            // Approximate header row height
            let canvasStart: CGFloat = topPad + 52
            // Push the torn-paper edge down to sit just below the header.
            // 0 = paper at very top (original). Larger = lower. Adjust `paperRaise` to taste.
            let paperRaise: CGFloat = 40
            let paperDrop: CGFloat = max(0, canvasStart - paperRaise)

            ZStack(alignment: .top) {
                // Sage fills the whole area (incl. behind the Dynamic Island).
                // The paper image's own top is the same sage, so the seam is invisible.
                Self.canvasSky

                // Canvas paper, dropped down so the torn edge clears the header
                Image("TodayCanvasPaper")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .offset(y: paperDrop)

                // Stickers occupy the area below the header
                StickerPhysicsView(
                    items: records.compactMap { record in
                        guard let image = store.image(for: record) else { return nil }
                        return StickerCanvasItem(record: record, image: image)
                    },
                    onPoseChange: { updates in
                        store.updateStickerPoses(updates)
                    },
                    onDeleteRequest: { id in
                        guard let record = store.stickers.first(where: { $0.id == id }) else { return }
                        HapticManager.warning()
                        store.delete(record)
                    },
                    onSaveRequest: { id in
                        Task { await saveStickerToPhotos(id: id) }
                    }
                )
                .frame(width: proxy.size.width, height: proxy.size.height - canvasStart)
                .offset(y: canvasStart)

                if records.isEmpty {
                    EmptyTodayHint(onTap: onAddTap)
                        .frame(maxWidth: .infinity, maxHeight: proxy.size.height - canvasStart)
                        .offset(y: canvasStart)
                }

                // Header overlaid on top of canvas
                VStack(spacing: 0) {
                    Color.clear.frame(height: topPad)
                    TodayHeader(onCalendarTap: onCalendarTap, onSettingsTap: onSettingsTap)
                        .padding(.horizontal, 22)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .padding(.bottom, DayStackLayout.contentBottomPadding(safeAreaBottom: bottomSafeInset))
        .alert("스티커 저장", isPresented: $showStickerSaveResult) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(stickerSaveResultMessage)
        }
    }

    @MainActor
    private func saveStickerToPhotos(id: UUID) async {
        guard !isSavingSticker else { return }
        guard let record = store.stickers.first(where: { $0.id == id }),
              let image = store.image(for: record)
        else {
            stickerSaveResultMessage = "저장할 스티커를 찾지 못했습니다."
            showStickerSaveResult = true
            return
        }

        isSavingSticker = true
        defer { isSavingSticker = false }

        do {
            try await PhotoLibrarySaver.savePNG(image, fileName: "DayStack-Sticker-\(id.uuidString).png")
            stickerSaveResultMessage = "테두리가 포함된 스티커 PNG가 사진 앱에 저장됐습니다."
        } catch {
            stickerSaveResultMessage = error.localizedDescription
        }
        showStickerSaveResult = true
    }
}

struct TodayHeader: View {
    let onCalendarTap: () -> Void
    let onSettingsTap: () -> Void

    var body: some View {
        HStack {
            HeaderIconButton(systemName: "calendar", accessibilityLabel: "캘린더 열기", action: onCalendarTap)
            Spacer()
            VStack(spacing: 4) {
                Text("오늘")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(DayStackTheme.ink)
                Text(DayStackFormatters.displayDate.string(from: Date()))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DayStackTheme.muted.opacity(0.72))
            }
            Spacer()
            HeaderIconButton(systemName: "gearshape", accessibilityLabel: "설정 열기", action: onSettingsTap)
        }
    }
}

struct HeaderIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DayStackTheme.ink)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DayStackTheme.glassStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 4)
        }
        .accessibilityLabel(accessibilityLabel)
    }
}

struct EmptyTodayHint: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                DashedVerticalLine()
                    .stroke(DayStackTheme.ink.opacity(0.14), style: StrokeStyle(lineWidth: 2, dash: [7, 7]))
                    .frame(width: 1, height: 190)
                ZStack {
                    Circle()
                        .stroke(DayStackTheme.ink.opacity(0.14), style: StrokeStyle(lineWidth: 2, dash: [7, 7]))
                        .frame(width: 72, height: 72)
                    Image(systemName: "plus")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(DayStackTheme.ink.opacity(0.16))
                }
            }
            .offset(y: -70)
        }
        .buttonStyle(.plain)
    }
}

struct DashedVerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}
