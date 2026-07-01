import AVFoundation
import Combine
import SwiftUI
import UIKit

// MARK: - Camera Model

@MainActor
final class CameraModel: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var captureCompletion: ((UIImage) -> Void)?
    private var videoDevice: AVCaptureDevice?
    private var maxZoomFactor: CGFloat = 1
    @Published var isReady = false
    @Published var isCapturing = false
    @Published var zoomFactor: CGFloat = 1

    func configure() {
        guard !isReady else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            guard
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                let input = try? AVCaptureDeviceInput(device: device),
                self.session.canAddInput(input)
            else {
                self.session.commitConfiguration()
                return
            }
            self.session.addInput(input)
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }
            self.session.commitConfiguration()
            self.session.startRunning()
            await MainActor.run {
                self.videoDevice = device
                self.maxZoomFactor = min(max(device.activeFormat.videoMaxZoomFactor, 1), 8)
                self.zoomFactor = device.videoZoomFactor
                self.isReady = true
            }
        }
    }

    func stop() {
        Task.detached { [weak self] in self?.session.stopRunning() }
    }

    func capturePhoto(completion: @escaping (UIImage) -> Void) {
        guard !isCapturing, isReady else { return }
        captureCompletion = completion
        isCapturing = true
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func setZoomFactor(_ factor: CGFloat) {
        guard let videoDevice else { return }
        let clamped = min(max(1, factor), maxZoomFactor)
        do {
            try videoDevice.lockForConfiguration()
            videoDevice.videoZoomFactor = clamped
            videoDevice.unlockForConfiguration()
            zoomFactor = clamped
        } catch {
            return
        }
    }
}

extension CameraModel: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isCapturing = false
            self.captureCompletion?(image)
            self.captureCompletion = nil
        }
    }
}

// MARK: - Preview

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {}
}

final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

// MARK: - Custom Camera View

struct CustomCameraView: View {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    @StateObject private var model = CameraModel()
    @State private var captureFlash = false
    @State private var pinchStartZoom: CGFloat = 1

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                CameraPreviewView(session: model.session)
                    .ignoresSafeArea()
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                model.setZoomFactor(pinchStartZoom * scale)
                            }
                            .onEnded { _ in
                                pinchStartZoom = model.zoomFactor
                            }
                    )

                // White flash on capture
                if captureFlash {
                    Color.white.opacity(0.75)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    topBar(safeTop: proxy.safeAreaInsets.top)
                    Spacer()
                    bottomBar(safeBottom: proxy.safeAreaInsets.bottom)
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            model.configure()
            pinchStartZoom = model.zoomFactor
        }
        .onDisappear { model.stop() }
    }

    // MARK: - Top Bar

    private func topBar(safeTop: CGFloat) -> some View {
        ZStack {
            // Glass background
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.white.opacity(0.50))
                .overlay(
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.95, blue: 0.93).opacity(0.70),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )

            HStack {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(DayStackTheme.ink)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.60), in: Circle())
                        .overlay(Circle().stroke(DayStackTheme.glassStroke, lineWidth: 1))
                }

                Spacer()

                VStack(spacing: 2) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(DayStackTheme.blushDeep)
                    Text("사진 찍기")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(DayStackTheme.ink)
                }

                Spacer()

                Color.clear.frame(width: 38, height: 38)
            }
            .padding(.horizontal, 22)
            .padding(.top, max(safeTop, 16) + 8)
            .padding(.bottom, 14)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Bottom Bar

    private func bottomBar(safeBottom: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.white.opacity(0.50))
                .overlay(
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color(red: 1.0, green: 0.95, blue: 0.93).opacity(0.60)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )

            HStack {
                Spacer()
                shutterButton
                Spacer()
            }
            .padding(.vertical, 26)
            .padding(.bottom, safeBottom)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Shutter Button

    private var shutterButton: some View {
        Button {
            guard !model.isCapturing, model.isReady else { return }
            HapticManager.drop()
            withAnimation(.easeIn(duration: 0.06)) { captureFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation(.easeOut(duration: 0.12)) { captureFlash = false }
            }
            model.capturePhoto { image in
                onCapture(image)
            }
        } label: {
            ZStack {
                // Outer ring
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.67, blue: 0.74),
                                Color(red: 0.88, green: 0.55, blue: 0.66)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 3.5
                    )
                    .frame(width: 82, height: 82)

                // Inner circle
                Circle()
                    .fill(model.isCapturing
                        ? Color(red: 1.0, green: 0.67, blue: 0.74).opacity(0.80)
                        : Color.white
                    )
                    .frame(width: 66, height: 66)
                    .shadow(
                        color: Color(red: 1.0, green: 0.67, blue: 0.74).opacity(0.45),
                        radius: 14, x: 0, y: 0
                    )

                // Sparkle icon when ready
                if !model.isCapturing {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color(red: 0.82, green: 0.40, blue: 0.55).opacity(0.72))
                }
            }
        }
        .disabled(!model.isReady || model.isCapturing)
        .scaleEffect(model.isCapturing ? 0.92 : 1.0)
        .animation(.easeInOut(duration: 0.12), value: model.isCapturing)
    }
}
