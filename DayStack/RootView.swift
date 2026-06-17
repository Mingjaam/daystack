import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

enum DayStackTab: String, CaseIterable {
    case today
    case calendar

    var title: String {
        switch self {
        case .today: "오늘"
        case .calendar: "캘린더"
        }
    }

    var icon: String {
        switch self {
        case .today: "square.stack.3d.up.fill"
        case .calendar: "calendar"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: DayStackStore
    @State private var selectedTab: DayStackTab = .today
    @State private var isAddingSticker = false
    @State private var isSettingsPresented = false
    @State private var showSourcePicker = false
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var showPhotosPicker = false
    @State private var isCameraPresented = false
    @State private var showCameraPermissionAlert = false
    @State private var addFlowPhoto: UIImage?
    #if DEBUG
    @State private var didRunDebugAutoSave = false
    #endif

    init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-daystackStartCalendar") || arguments.contains("-daystackStartDayDetail") {
            _selectedTab = State(initialValue: .calendar)
        }
        if arguments.contains("-daystackStartAdd") || arguments.contains("-daystackStartStickerSelection") || arguments.contains("-daystackStartAISample") || arguments.contains("-daystackAutoDropAISample") {
            _isAddingSticker = State(initialValue: true)
        }
        if arguments.contains("-daystackStartSettings") {
            _isSettingsPresented = State(initialValue: true)
        }
        #endif
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                DayStackBackground()

                activeScreen(topSafeInset: proxy.safeAreaInsets.top, bottomSafeInset: proxy.safeAreaInsets.bottom)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)

                if showSourcePicker {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                showSourcePicker = false
                            }
                        }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) {
                bottomControls(bottomSafeInset: proxy.safeAreaInsets.bottom)
            }
        }
        .ignoresSafeArea()
        .fullScreenCover(isPresented: $isAddingSticker, onDismiss: { addFlowPhoto = nil }) {
            Group {
                if let photo = addFlowPhoto {
                    AddStickerFlowView(photo: photo)
                        .environmentObject(store)
                } else {
                    AddStickerFlowView()
                        .environmentObject(store)
                }
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsSheetView()
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CustomCameraView(
                onCapture: { image in
                    isCameraPresented = false
                    addFlowPhoto = image.dayStackNormalized()
                    isAddingSticker = true
                },
                onCancel: { isCameraPresented = false }
            )
        }
        .alert("카메라 권한이 필요합니다", isPresented: $showCameraPermissionAlert) {
            Button("설정 열기") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("사진 속 물건을 스티커로 만들려면 카메라 접근을 허용해 주세요.")
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $photoPickerItem, matching: .images)
        .onChange(of: photoPickerItem) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let rawImage = UIImage(data: data)
                else { return }
                await MainActor.run {
                    photoPickerItem = nil
                    addFlowPhoto = rawImage.dayStackNormalized()
                    isAddingSticker = true
                }
            }
        }
        #if DEBUG
        .task {
            await runDebugAutoSaveIfRequested()
        }
        #endif
    }

    @ViewBuilder
    private func activeScreen(topSafeInset: CGFloat, bottomSafeInset: CGFloat) -> some View {
        switch selectedTab {
        case .today:
            TodayView(
                topSafeInset: topSafeInset,
                bottomSafeInset: bottomSafeInset,
                onCalendarTap: {
                    HapticManager.selectionChanged()
                    selectedTab = .calendar
                },
                onSettingsTap: {
                    HapticManager.softTap()
                    isSettingsPresented = true
                },
                onAddTap: {
                    HapticManager.drop()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSourcePicker = true
                    }
                }
            )
        case .calendar:
            CalendarView(topSafeInset: topSafeInset, bottomSafeInset: bottomSafeInset)
        }
    }

    private func bottomControls(bottomSafeInset: CGFloat) -> some View {
        let bottomPad = DayStackLayout.bottomChromePadding(safeAreaBottom: bottomSafeInset)

        return VStack(spacing: 12) {
            if showSourcePicker {
                HStack {
                    Spacer()
                    VStack(spacing: 10) {
                        Button {
                            HapticManager.lift()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                showSourcePicker = false
                            }
                            showPhotosPicker = true
                        } label: {
                            SourcePickerPill(title: "앨범에서 선택", icon: "photo.on.rectangle.angled")
                        }

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                showSourcePicker = false
                            }
                            Task { await presentCameraIfAvailable() }
                        } label: {
                            SourcePickerPill(title: "카메라로 찍기", icon: "camera.fill")
                        }
                    }
                    .padding(.trailing, 24)
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .bottom).combined(with: .opacity)
                ))
            }

            HStack(alignment: .bottom) {
                DayStackTabBar(selectedTab: $selectedTab)
                Spacer()
                Button {
                    HapticManager.drop()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSourcePicker.toggle()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(.white)
                        .rotationEffect(.degrees(showSourcePicker ? 45 : 0))
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: showSourcePicker)
                        .frame(width: 60, height: 60)
                        .background(Color(red: 1.0, green: 0.67, blue: 0.74), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 1))
                        .shadow(color: Color(red: 0.62, green: 0.22, blue: 0.34).opacity(0.18), radius: 16, x: 0, y: 8)
                }
                .accessibilityLabel("스티커 추가")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, bottomPad)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: showSourcePicker)
    }

    @MainActor
    private func presentCameraIfAvailable() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            HapticManager.warning()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            HapticManager.lift()
            isCameraPresented = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestVideoAccess()
            if granted {
                HapticManager.lift()
                isCameraPresented = true
            } else {
                HapticManager.warning()
                showCameraPermissionAlert = true
            }
        default:
            HapticManager.warning()
            showCameraPermissionAlert = true
        }
    }

    #if DEBUG
    @MainActor
    private func runDebugAutoSaveIfRequested() async {
        guard !didRunDebugAutoSave,
              ProcessInfo.processInfo.arguments.contains("-daystackAutoSaveToday")
        else { return }

        didRunDebugAutoSave = true
        let dayKey = Date().dayStackKey
        let image = await store.renderedDayImageAsync(dayKey: dayKey, size: DayStackRenderSizing.exportSize)

        do {
            try await PhotoLibrarySaver.save(image)
            writeDebugAutoSaveResult("success dayKey=\(dayKey)")
        } catch {
            writeDebugAutoSaveResult("failure dayKey=\(dayKey) error=\(error.localizedDescription)")
        }
    }

    private func writeDebugAutoSaveResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = documents.appendingPathComponent("daystack-debug-autosave-result.txt")
        try? result.write(to: url, atomically: true, encoding: .utf8)
    }
    #endif
}

struct SourcePickerPill: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
            Text(title)
                .font(.system(size: 15, weight: .heavy))
        }
        .foregroundStyle(DayStackTheme.ink)
        .frame(width: 174, height: 48)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Color.white.opacity(0.6), in: Capsule())
        .overlay(Capsule().stroke(DayStackTheme.glassStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 6)
    }
}

struct DayStackTabBar: View {
    @Binding var selectedTab: DayStackTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DayStackTab.allCases, id: \.self) { tab in
                Button {
                    if selectedTab != tab {
                        HapticManager.selectionChanged()
                    }
                    selectedTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 15, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 46)
                    .background {
                        if selectedTab == tab {
                            Capsule()
                                .fill(Color(red: 1.0, green: 0.67, blue: 0.74).opacity(0.62))
                        }
                    }
                }
                .accessibilityLabel(tab.title)

                if tab != DayStackTab.allCases.last {
                    Rectangle()
                        .fill(.white.opacity(0.30))
                        .frame(width: 1, height: 26)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .background(DayStackTheme.navMaterial, in: Capsule())
        .overlay(Capsule().stroke(DayStackTheme.glassStroke, lineWidth: 1))
        .shadow(color: Color(red: 0.62, green: 0.22, blue: 0.34).opacity(0.12), radius: 18, x: 0, y: 9)
    }
}

struct SettingsSheetView: View {
    @State private var contentHeight: CGFloat = 440

    var body: some View {
        ZStack(alignment: .bottom) {
            Image("AppPaperBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 14) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(Color(red: 0.52, green: 0.78, blue: 0.69), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("DayStack")
                                .font(.system(size: 24, weight: .heavy))
                                .foregroundStyle(DayStackTheme.ink)
                            Text("Core ML 온디바이스 스티커 다이어리")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(DayStackTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        SettingsRow(icon: "sparkles", title: "AI 분석", value: "기기 안에서 실행")
                        Divider().background(DayStackTheme.glassStroke)
                        SettingsRow(icon: "hand.draw.fill", title: "인터랙션", value: "드래그 + 기울기 중력")
                        Divider().background(DayStackTheme.glassStroke)
                        SettingsRow(icon: "iphone.gen3.radiowaves.left.and.right", title: "햅틱", value: "선택/드롭 피드백 사용")
                        Divider().background(DayStackTheme.glassStroke)
                        SettingsRow(icon: "lock.shield.fill", title: "사진 처리", value: "서버 전송 없음")
                        Divider().background(DayStackTheme.glassStroke)
                        SettingsRow(icon: "number", title: "버전", value: appVersionText)
                    }
                    .padding(18)
                    .background(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.white.opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(.white.opacity(0.7), lineWidth: 1)
                    )
                }
                .padding(.horizontal, 22)
                .padding(.top, 28)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { newValue in
                                contentHeight = newValue
                            }
                    }
                )
        }
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
    }

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color(red: 0.43, green: 0.72, blue: 0.64))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.58), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(DayStackTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(value)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(DayStackTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct DayStackBackground: View {
    var body: some View {
        ZStack {
            Image("AppPaperBackground")
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
        }
    }
}
