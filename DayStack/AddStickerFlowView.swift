import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

enum AddFlowState {
    case picking
    case analyzing
    case selecting
    case manualPicking
}

struct AddStickerFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DayStackStore

    @State private var selectedItem: PhotosPickerItem?
    @State private var sourceImage: UIImage?
    @State private var candidates: [StickerCandidate] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var state: AddFlowState = .picking
    @State private var errorMessage: String?
    @State private var isCameraPresented = false
    @State private var showCameraPermissionAlert = false
    @State private var analysisTask: Task<Void, Never>?
    @State private var analysisToken = UUID()
    @State private var manualCandidate: StickerCandidate?
    @State private var manualTapPoint: CGPoint?
    @State private var manualErrorMessage: String?
    @State private var manualTask: Task<Void, Never>?
    @State private var manualToken = UUID()
    @State private var isManualExtracting = false
    @State private var showNoDetectedAlert = false

    private let service = StickerExtractionService()
    private let manualSelectionService = ManualStickerSelectionService()
    private let preloadedImage: UIImage?
    private let autoAnalyzeSample: Bool
    private let autoDropSample: Bool
    private let sampleAssetName: String

    private enum Layout {
        static let horizontalPadding: CGFloat = 22
        static let maxSelectableCandidates = 8

        static func topChromePadding(for height: CGFloat, safeAreaTop: CGFloat) -> CGFloat {
            DayStackLayout.modalTopChromePadding(height: height, safeAreaTop: safeAreaTop)
        }
    }

    init(photo: UIImage? = nil) {
        self.preloadedImage = photo

        var shouldAutoAnalyzeSample = false
        var shouldAutoDropSample = false
        var resolvedSampleAssetName = "AISamplePhoto"

        if let photo {
            _state = State(initialValue: .analyzing)
            _sourceImage = State(initialValue: photo)
        }

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if photo == nil {
            if arguments.contains("-daystackStartStickerSelection") {
                let demo = DemoStickerFactory.makeDemoCandidates().map { candidate in
                    var copy = candidate
                    copy.label = ""
                    return copy
                }
                _state = State(initialValue: .selecting)
                _candidates = State(initialValue: demo)
                _selectedIDs = State(initialValue: Set(demo.map(\.id)))
            }
            shouldAutoDropSample = arguments.contains("-daystackAutoDropAISample")
            shouldAutoAnalyzeSample = arguments.contains("-daystackStartAISample") || shouldAutoDropSample
            if let optionIndex = arguments.firstIndex(of: "-daystackSampleAsset"),
               arguments.indices.contains(arguments.index(after: optionIndex)) {
                resolvedSampleAssetName = arguments[arguments.index(after: optionIndex)]
            }
        }
        #endif

        autoAnalyzeSample = shouldAutoAnalyzeSample
        autoDropSample = shouldAutoDropSample
        sampleAssetName = resolvedSampleAssetName
    }

    var body: some View {
        ZStack {
            DayStackBackground()
            flowContent
        }
        .ignoresSafeArea()
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            beginPhotoAnalysis(from: item)
            selectedItem = nil
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CustomCameraView(
                onCapture: { image in
                    isCameraPresented = false
                    beginImageAnalysis(image)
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
        .alert("인식된 물체가 없습니다", isPresented: $showNoDetectedAlert) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("원하는 물체를 한 번 터치해서 수동으로 골라주세요.")
        }
        .onAppear {
            if let photo = preloadedImage, analysisTask == nil {
                beginImageAnalysis(photo)
            } else if autoAnalyzeSample, state == .picking, sourceImage == nil {
                let sample = DemoStickerFactory.makeSamplePhoto(assetName: sampleAssetName)
                beginImageAnalysis(sample)
            }
        }
        .onDisappear {
            analysisTask?.cancel()
            analysisTask = nil
            manualTask?.cancel()
            manualTask = nil
        }
    }

    @ViewBuilder
    private var flowContent: some View {
        ZStack {
            if state == .picking {
                GeometryReader { proxy in
                    let topPadding = Layout.topChromePadding(for: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 14) {
                            compactHeader.padding(.top, topPadding)
                            pickingCard
                        }
                        .padding(.horizontal, Layout.horizontalPadding)
                        .padding(.bottom, 22)
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .transition(.opacity)
            }

            if state == .analyzing {
                GeometryReader { proxy in
                    let topPadding = Layout.topChromePadding(for: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
                    analyzingView(topPadding: topPadding, proxy: proxy)
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .opacity
                ))
            }

            if state == .selecting {
                GeometryReader { proxy in
                    let topPadding = Layout.topChromePadding(for: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
                    VStack(spacing: 0) {
                        compactHeader
                            .padding(.horizontal, Layout.horizontalPadding)
                            .padding(.top, topPadding)

                        selectingView
                            .padding(.top, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .opacity
                ))
            }

            if state == .manualPicking {
                GeometryReader { proxy in
                    let topPadding = Layout.topChromePadding(for: proxy.size.height, safeAreaTop: proxy.safeAreaInsets.top)
                    VStack(spacing: 0) {
                        compactHeader
                            .padding(.horizontal, Layout.horizontalPadding)
                            .padding(.top, topPadding)

                        manualSelectionView(proxy: proxy)
                            .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            }
        }
        .animation(.spring(response: 0.40, dampingFraction: 0.82), value: state)
    }

    // MARK: - Analyzing View (app-style redesign)

    private func analyzingView(topPadding: CGFloat, proxy: GeometryProxy) -> some View {
        let availableWidth = max(0, proxy.size.width - Layout.horizontalPadding * 2)

        return VStack(spacing: 0) {
            compactHeader
                .padding(.top, topPadding)

            Spacer(minLength: 20)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Group {
                    if let sourceImage {
                        Image(uiImage: sourceImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: availableWidth, maxHeight: 360)
                            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                            .overlay(
                                ScanShimmer()
                                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .stroke(.white.opacity(0.5), lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.10), radius: 24, x: 0, y: 12)
                    } else {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.white.opacity(0.3))
                            .frame(maxWidth: availableWidth, maxHeight: 320)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            Spacer(minLength: 32)

            AnalyzingLabel()
                .frame(maxWidth: .infinity)

            Spacer(minLength: 40)
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Picking Card

    private var pickingCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(Color.white.opacity(0.56))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(.white.opacity(0.78), lineWidth: 1))
                .shadow(color: .black.opacity(0.06), radius: 24, x: 0, y: 12)

            VStack(spacing: 18) {
                Image(systemName: "sparkles")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(DayStackTheme.blushDeep)
                    .frame(width: 84, height: 84)
                    .background(DayStackTheme.navMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.75), lineWidth: 1))

                VStack(spacing: 8) {
                    Text("사진 속 물건을 스티커로 만들어요")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(DayStackTheme.ink)
                        .multilineTextAlignment(.center)
                    Text("카메라로 찍거나 앨범에서 고르면\nAI가 앱 안에서 바로 오려드려요.")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DayStackTheme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await presentCameraIfAvailable() }
                    } label: {
                        ActionPill(title: "카메라", icon: "camera.fill", tint: DayStackTheme.blushDeep)
                    }

                    PhotosPicker(selection: $selectedItem, matching: .images) {
                        ActionPill(title: "앨범", icon: "photo.on.rectangle.angled", tint: Color(red: 0.32, green: 0.67, blue: 0.58))
                    }
                    .simultaneousGesture(TapGesture().onEnded { HapticManager.lift() })
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.80, green: 0.24, blue: 0.28))
                }
            }
            .padding(24)
        }
        .frame(maxHeight: 356)
    }

    // MARK: - Compact Header

    private var compactHeader: some View {
        Group {
            if state == .selecting {
                selectingHeader
            } else if state == .manualPicking {
                manualHeader
            } else {
                standardHeader
            }
        }
        .frame(width: max(0, min(UIScreen.main.bounds.width - Layout.horizontalPadding * 2, 420)))
        .frame(minHeight: 42)
    }

    private var standardHeader: some View {
        HStack {
            closeButton

            Spacer()

            Text(title)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))

            Spacer()

            HapticButtonIcon(systemName: "sparkles", color: DayStackTheme.ink)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var selectingHeader: some View {
        HStack(spacing: 12) {
            closeButton

            Spacer(minLength: 8)

            Button(action: dropSelectedStickers) {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(selectedIDs.isEmpty ? "선택한 거 떨어뜨리기" : "\(selectedIDs.count)개 떨어뜨리기")
                        .font(.system(size: 15, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .foregroundStyle(.white)
                .frame(height: 42)
                .padding(.horizontal, 16)
                .background(selectedIDs.isEmpty ? Color.gray.opacity(0.42) : Color(red: 0.53, green: 0.78, blue: 0.70), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.72), lineWidth: 1))
                .shadow(color: Color(red: 0.30, green: 0.56, blue: 0.48).opacity(selectedIDs.isEmpty ? 0 : 0.20), radius: 14, x: 0, y: 8)
            }
            .disabled(selectedIDs.isEmpty)
            .accessibilityLabel(selectedIDs.isEmpty ? "선택된 스티커 없음" : "선택한 스티커 떨어뜨리기")
        }
    }

    private var manualHeader: some View {
        HStack(spacing: 12) {
            Button {
                HapticManager.softTap()
                cancelManualSelection()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    state = .selecting
                }
            } label: {
                HapticButtonIcon(systemName: "chevron.left", color: DayStackTheme.ink)
            }
            .accessibilityLabel("후보 화면으로 돌아가기")

            Spacer()

            Text("수동으로 고르기")
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))

            Spacer()

            HapticButtonIcon(systemName: "chevron.left", color: DayStackTheme.ink)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var closeButton: some View {
        Button {
            HapticManager.softTap()
            dismiss()
        } label: {
            HapticButtonIcon(systemName: "xmark", color: DayStackTheme.ink)
        }
        .accessibilityLabel("닫기")
    }

    private var title: String {
        switch state {
        case .picking: "스티커 만들기"
        case .analyzing: "오리는 중"
        case .selecting: "오늘에 떨어뜨리기"
        case .manualPicking: "수동으로 고르기"
        }
    }

    // MARK: - Selecting View

    private var selectingView: some View {
        VStack(spacing: 0) {
            if let sourceImage {
                sourcePreviewWithBoxes(image: sourceImage)
                    .frame(height: sourcePreviewHeight)
                    .padding(.horizontal, Layout.horizontalPadding)

                manualPickButton
                    .padding(.horizontal, Layout.horizontalPadding)
                    .padding(.top, 12)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: candidateGridColumns, spacing: 14) {
                    ForEach($candidates) { $candidate in
                        CandidateReviewCard(
                            candidate: $candidate,
                            isSelected: selectedIDs.contains(candidate.id),
                            color: candidateColor(for: candidate.id)
                        ) {
                            toggleSelection(candidate.id)
                        }
                    }
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }

            Spacer(minLength: 0)
        }
    }

    private var manualPickButton: some View {
        Button {
            beginManualSelection()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 15, weight: .bold))
                Text("수동으로 고르기")
                    .font(.system(size: 15, weight: .heavy))
            }
            .foregroundStyle(DayStackTheme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Color.white.opacity(0.58), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.76), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func manualSelectionView(proxy: GeometryProxy) -> some View {
        VStack(spacing: 14) {
            if let sourceImage {
                ManualImageTapView(
                    image: sourceImage,
                    tapPoint: manualTapPoint,
                    candidateBounds: manualCandidate?.sourceBounds,
                    isProcessing: isManualExtracting,
                    onTapImagePoint: { imagePoint in
                        beginManualExtraction(at: imagePoint)
                    }
                )
                .frame(height: manualImageHeight(for: proxy.size.height))
                .padding(.horizontal, Layout.horizontalPadding)
            }

            manualSelectionBottomBar
                .padding(.horizontal, Layout.horizontalPadding)

            Spacer(minLength: 0)
        }
    }

    private func manualImageHeight(for height: CGFloat) -> CGFloat {
        min(430, max(270, height * 0.54))
    }

    @ViewBuilder
    private var manualSelectionBottomBar: some View {
        if let manualCandidate {
            HStack(spacing: 12) {
                Image(uiImage: manualCandidate.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text("이 물체를 후보로 추가할까요?")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(DayStackTheme.ink)
                    Text("추가한 뒤에도 계속 수동으로 더 고를 수 있어요")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DayStackTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                }

                Spacer(minLength: 4)

                Button {
                    addManualCandidateToReview()
                } label: {
                    Text("후보로 추가")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(Color(red: 0.53, green: 0.78, blue: 0.70), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.72), lineWidth: 1))
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.78), lineWidth: 1))
        } else {
            HStack(spacing: 10) {
                Image(systemName: isManualExtracting ? "hourglass" : "hand.tap.fill")
                    .font(.system(size: 16, weight: .bold))
                Text(manualStatusText)
                    .font(.system(size: 14, weight: .heavy))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(DayStackTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.70), lineWidth: 1))
        }
    }

    private var manualStatusText: String {
        if isManualExtracting {
            return "터치한 물체를 찾는 중입니다"
        }
        if let manualErrorMessage {
            return manualErrorMessage
        }
        return "원하는 물체를 한 번 터치하세요"
    }

    private var candidateGridColumns: [GridItem] {
        [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
    }

    private var sourcePreviewHeight: CGFloat {
        let width = UIScreen.main.bounds.width - Layout.horizontalPadding * 2
        return min(220, max(140, width * 0.56))
    }

    private func sourcePreviewWithBoxes(image: UIImage) -> some View {
        GeometryReader { proxy in
            let fit = imageFitScale(imageSize: image.size, containerSize: proxy.size)
            let imageRect = CGRect(
                x: fit.xOffset,
                y: fit.yOffset,
                width: image.size.width * fit.scale,
                height: image.size.height * fit.scale
            )
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: imageRect.width, height: imageRect.height)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 16, x: 0, y: 8)
                    .position(x: imageRect.midX, y: imageRect.midY)

                ForEach(candidates) { candidate in
                    if let bounds = candidate.sourceBounds {
                        let rect = scaledBounds(bounds, imageSize: image.size, fit: fit)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(candidateColor(for: candidate.id), lineWidth: selectedIDs.contains(candidate.id) ? 3 : 1.5)
                            .background(
                                candidateColor(for: candidate.id)
                                    .opacity(selectedIDs.contains(candidate.id) ? 0.18 : 0.06)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
        }
    }

    private func imageFitScale(imageSize: CGSize, containerSize: CGSize) -> (scale: CGFloat, xOffset: CGFloat, yOffset: CGFloat) {
        let scale = min(containerSize.width / max(1, imageSize.width), containerSize.height / max(1, imageSize.height))
        let xOffset = (containerSize.width - imageSize.width * scale) / 2
        let yOffset = (containerSize.height - imageSize.height * scale) / 2
        return (scale, xOffset, yOffset)
    }

    private func scaledBounds(_ bounds: CGRect, imageSize: CGSize, fit: (scale: CGFloat, xOffset: CGFloat, yOffset: CGFloat)) -> CGRect {
        CGRect(
            x: bounds.minX * fit.scale + fit.xOffset,
            y: bounds.minY * fit.scale + fit.yOffset,
            width: bounds.width * fit.scale,
            height: bounds.height * fit.scale
        )
    }

    private func candidateColor(for id: UUID) -> Color {
        let colors: [Color] = [
            Color(red: 1.0, green: 0.55, blue: 0.62),
            Color(red: 0.42, green: 0.74, blue: 0.66),
            Color(red: 0.98, green: 0.78, blue: 0.36),
            Color(red: 0.55, green: 0.68, blue: 0.96),
            Color(red: 0.88, green: 0.55, blue: 0.86),
            Color(red: 0.52, green: 0.80, blue: 0.92)
        ]
        return colors[abs(id.uuidString.hashValue) % colors.count]
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        HapticManager.selectionChanged()
    }

    // MARK: - Analysis Logic

    private func beginPhotoAnalysis(from item: PhotosPickerItem) {
        let token = prepareAnalysis()
        sourceImage = nil

        analysisTask = Task {
            var loadedImage: UIImage?
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let rawImage = UIImage(data: data)
                else { throw StickerExtractionError.noImage }
                let image = rawImage.dayStackNormalized()
                loadedImage = image
                try Task.checkCancellation()
                await MainActor.run {
                    guard analysisToken == token else { return }
                    sourceImage = image
                }
                let result = try await service.extract(from: image)
                try Task.checkCancellation()
                await MainActor.run { finishAnalysis(result, token: token, fallbackImage: image) }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { failAnalysis(error, token: token, fallbackImage: loadedImage) }
            }
        }
    }

    private func beginImageAnalysis(_ image: UIImage) {
        let token = prepareAnalysis()
        let normalized = image.dayStackNormalized()
        sourceImage = normalized

        analysisTask = Task {
            do {
                let result = try await service.extract(from: normalized)
                try Task.checkCancellation()
                await MainActor.run { finishAnalysis(result, token: token, fallbackImage: normalized) }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { failAnalysis(error, token: token, fallbackImage: normalized) }
            }
        }
    }

    @MainActor
    private func prepareAnalysis() -> UUID {
        analysisTask?.cancel()
        let token = UUID()
        analysisToken = token
        candidates = []
        selectedIDs = []
        errorMessage = nil
        state = .analyzing
        return token
    }

    @MainActor
    private func finishAnalysis(_ result: [StickerCandidate], token: UUID, fallbackImage: UIImage) {
        guard analysisToken == token else { return }
        analysisTask = nil
        guard !result.isEmpty else {
            candidates = []
            selectedIDs = []
            manualCandidate = nil
            manualTapPoint = nil
            manualErrorMessage = nil
            showNoDetectedAlert = true
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                state = .manualPicking
            }
            return
        }

        let resolved = result
        let visibleCandidates = Array(resolved.sorted { $0.confidence > $1.confidence }.prefix(Layout.maxSelectableCandidates))
            .map(blankNamedCandidate)
        candidates = visibleCandidates
        let autoSelectCount = min(3, visibleCandidates.count)
        selectedIDs = Set(visibleCandidates.prefix(autoSelectCount).map(\.id))
        if autoDropSample {
            dropSelectedStickers()
            return
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            state = .selecting
        }
    }

    @MainActor
    private func failAnalysis(_ error: Error, token: UUID, fallbackImage: UIImage?) {
        guard analysisToken == token else { return }
        analysisTask = nil
        errorMessage = error.localizedDescription
        if let fallbackImage {
            sourceImage = fallbackImage
            candidates = []
            selectedIDs = []
            manualCandidate = nil
            manualTapPoint = nil
            manualErrorMessage = nil
            showNoDetectedAlert = true
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                state = .manualPicking
            }
        } else {
            candidates = []
            selectedIDs = []
            state = .picking
        }
    }

    @MainActor
    private func presentCameraIfAvailable() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            HapticManager.warning()
            errorMessage = "시뮬레이터에서는 카메라 대신 앨범을 사용해 주세요."
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            HapticManager.lift()
            isCameraPresented = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestVideoAccess()
            if granted { HapticManager.lift(); isCameraPresented = true }
            else { HapticManager.warning(); showCameraPermissionAlert = true }
        default:
            HapticManager.warning()
            showCameraPermissionAlert = true
        }
    }

    private func dropSelectedStickers() {
        let selected = candidates
            .filter { selectedIDs.contains($0.id) }
            .map { candidate in
                var copy = candidate
                copy.label = copy.label.trimmingCharacters(in: .whitespacesAndNewlines)
                return copy
            }
        guard !selected.isEmpty else { return }
        HapticManager.success()
        store.addCandidates(selected)
        dismiss()
    }

    private func blankNamedCandidate(_ candidate: StickerCandidate) -> StickerCandidate {
        var copy = candidate
        copy.label = ""
        return copy
    }

    private func beginManualSelection() {
        guard sourceImage != nil else { return }
        cancelManualSelection()
        HapticManager.selectionChanged()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            state = .manualPicking
        }
    }

    private func cancelManualSelection() {
        manualTask?.cancel()
        manualTask = nil
        manualToken = UUID()
        manualCandidate = nil
        manualTapPoint = nil
        manualErrorMessage = nil
        isManualExtracting = false
    }

    private func beginManualExtraction(at imagePoint: CGPoint) {
        guard let sourceImage else { return }
        manualTask?.cancel()
        let token = UUID()
        manualToken = token
        manualCandidate = nil
        manualTapPoint = imagePoint
        manualErrorMessage = nil
        isManualExtracting = true
        HapticManager.selectionChanged()

        manualTask = Task {
            do {
                let candidate = try await manualSelectionService.extract(from: sourceImage, point: imagePoint)
                try Task.checkCancellation()
                await MainActor.run {
                    guard manualToken == token else { return }
                    manualTask = nil
                    manualCandidate = blankNamedCandidate(candidate)
                    isManualExtracting = false
                    HapticManager.success()
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard manualToken == token else { return }
                    manualTask = nil
                    manualCandidate = nil
                    manualErrorMessage = error.localizedDescription
                    isManualExtracting = false
                    HapticManager.warning()
                }
            }
        }
    }

    private func addManualCandidateToReview() {
        guard let manualCandidate else { return }
        var candidate = manualCandidate
        candidate.label = ""
        candidates.append(candidate)
        selectedIDs.insert(candidate.id)
        HapticManager.success()
        cancelManualSelection()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            state = .selecting
        }
    }
}

extension AVCaptureDevice {
    static func requestVideoAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            requestAccess(for: .video) { continuation.resume(returning: $0) }
        }
    }
}

// MARK: - Analyzing Label

struct AnalyzingLabel: View {
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(DayStackTheme.blushDeep)
                .scaleEffect(pulse ? 1.12 : 1.0)
                .opacity(pulse ? 0.7 : 1.0)
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            Text("스티커로 오려내는 중...")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)

            Text("잠깐이면 돼요")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DayStackTheme.muted)
        }
        .multilineTextAlignment(.center)
    }
}

// MARK: - Supporting Views

struct HapticButtonIcon: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 38, height: 38)
            .background(.ultraThinMaterial, in: Circle())
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay(Circle().stroke(DayStackTheme.glassStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 4)
    }
}

struct ActionPill: View {
    let title: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(title)
        }
        .font(.system(size: 15, weight: .heavy))
        .foregroundStyle(tint)
        .frame(width: 128, height: 50)
        .background(.white.opacity(0.78), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.16), lineWidth: 1))
    }
}

struct DemoStickerRow: View {
    private let stickers = DemoStickerFactory.makeDemoCandidates()

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let horizontalPadding: CGFloat = 12
            let availableWidth = max(0, proxy.size.width - horizontalPadding * 2 - spacing * CGFloat(max(stickers.count - 1, 0)))
            let stickerSide = min(78, max(54, availableWidth / CGFloat(max(stickers.count, 1))))

            HStack(spacing: spacing) {
                ForEach(stickers) { sticker in
                    Image(uiImage: sticker.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: stickerSide, height: stickerSide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 12)
            .background(.white.opacity(0.54), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.74), lineWidth: 1))
        }
        .frame(height: 92)
    }
}

struct ScanShimmer: View {
    @State private var phase: CGFloat = -1.6

    var body: some View {
        GeometryReader { geo in
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white.opacity(0.40), location: 0.5),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(width: geo.size.width * 2, height: geo.size.height)
            .offset(x: phase * geo.size.width)
            .blendMode(.plusLighter)
        }
        .onAppear {
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                phase = 1.2
            }
        }
    }
}

struct ManualImageTapView: View {
    let image: UIImage
    let tapPoint: CGPoint?
    let candidateBounds: CGRect?
    let isProcessing: Bool
    let onTapImagePoint: (CGPoint) -> Void

    var body: some View {
        GeometryReader { proxy in
            let fit = imageFitScale(imageSize: image.size, containerSize: proxy.size)
            let imageRect = CGRect(
                x: fit.xOffset,
                y: fit.yOffset,
                width: image.size.width * fit.scale,
                height: image.size.height * fit.scale
            )

            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.white.opacity(0.36))

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: imageRect.width, height: imageRect.height)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .position(x: imageRect.midX, y: imageRect.midY)

                if let candidateBounds {
                    let rect = scaledBounds(candidateBounds, fit: fit)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color(red: 0.53, green: 0.78, blue: 0.70), lineWidth: 3)
                        .background(Color(red: 0.53, green: 0.78, blue: 0.70).opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }

                if let tapPoint {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Color(red: 0.53, green: 0.78, blue: 0.70), lineWidth: 6))
                        .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 4)
                        .position(
                            x: tapPoint.x * fit.scale + fit.xOffset,
                            y: tapPoint.y * fit.scale + fit.yOffset
                        )
                }

                if isProcessing {
                    ProgressView()
                        .tint(DayStackTheme.ink)
                        .padding(18)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.76), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        guard !isProcessing, imageRect.contains(value.location) else { return }
                        let point = CGPoint(
                            x: (value.location.x - fit.xOffset) / fit.scale,
                            y: (value.location.y - fit.yOffset) / fit.scale
                        )
                        onTapImagePoint(point)
                    }
            )
        }
    }

    private func imageFitScale(imageSize: CGSize, containerSize: CGSize) -> (scale: CGFloat, xOffset: CGFloat, yOffset: CGFloat) {
        let scale = min(containerSize.width / max(1, imageSize.width), containerSize.height / max(1, imageSize.height))
        return (
            scale,
            (containerSize.width - imageSize.width * scale) / 2,
            (containerSize.height - imageSize.height * scale) / 2
        )
    }

    private func scaledBounds(_ bounds: CGRect, fit: (scale: CGFloat, xOffset: CGFloat, yOffset: CGFloat)) -> CGRect {
        CGRect(
            x: bounds.minX * fit.scale + fit.xOffset,
            y: bounds.minY * fit.scale + fit.yOffset,
            width: bounds.width * fit.scale,
            height: bounds.height * fit.scale
        )
    }
}

struct CandidateReviewCard: View {
    @Binding var candidate: StickerCandidate
    let isSelected: Bool
    let color: Color
    let onTap: () -> Void
    @FocusState private var isNameFieldFocused: Bool

    var body: some View {
        VStack(spacing: 9) {
            Button(action: onTap) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: candidate.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 78, height: 78)
                        .shadow(color: .black.opacity(0.10), radius: 10, x: 0, y: 6)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(color, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                            .shadow(color: color.opacity(0.35), radius: 6, x: 0, y: 3)
                            .offset(x: 6, y: -6)
                    }
                }
            }
            .buttonStyle(.plain)

            TextField("이름을 정해주세요", text: $candidate.label)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(DayStackTheme.ink)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.done)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .padding(.horizontal, 6)
                .frame(height: 28)
                .focused($isNameFieldFocused)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(isSelected ? color.opacity(0.14) : .white.opacity(0.52))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(isSelected ? color.opacity(0.55) : .white.opacity(0.78), lineWidth: 1)
        )
        .buttonStyle(.plain)
        .dayStackLiftedAboveKeyboard(when: isNameFieldFocused, clearance: 16)
    }
}
