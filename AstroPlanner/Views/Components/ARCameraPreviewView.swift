import AVFoundation
import SwiftUI

/// Live rear-camera pass-through surface for the AR Sky Map.
/// Fails gracefully when camera hardware is unavailable (e.g. Simulator) or permission is denied.
struct ARCameraPreviewView: UIViewRepresentable {
    let isRunning: Bool
    let onAvailabilityChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onAvailabilityChange: onAvailabilityChange)
    }

    func makeUIView(context: Context) -> CameraContainerView {
        let view = CameraContainerView()
        view.backgroundColor = .black
        context.coordinator.attach(to: view)
        if isRunning {
            context.coordinator.startSession()
        }
        return view
    }

    func updateUIView(_ uiView: CameraContainerView, context: Context) {
        if isRunning {
            context.coordinator.startSession()
        } else {
            context.coordinator.stopSession()
        }
    }

    static func dismantleUIView(_ uiView: CameraContainerView, coordinator: Coordinator) {
        coordinator.stopSession()
    }

    final class CameraContainerView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // layerClass guarantees this cast succeeds.
            layer as! AVCaptureVideoPreviewLayer
        }
    }

    final class Coordinator: @unchecked Sendable {
        private let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "com.astroplanner.ar.camera")
        private var isConfigured = false
        private let onAvailabilityChange: (Bool) -> Void

        init(onAvailabilityChange: @escaping (Bool) -> Void) {
            self.onAvailabilityChange = onAvailabilityChange
        }

        @MainActor
        func attach(to view: CameraContainerView) {
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
        }

        func startSession() {
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            switch status {
            case .authorized:
                configureAndStart()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    guard let self else { return }
                    if granted {
                        self.configureAndStart()
                    } else {
                        self.reportAvailability(false)
                    }
                }
            case .denied, .restricted:
                reportAvailability(false)
            @unknown default:
                reportAvailability(false)
            }
        }

        func stopSession() {
            sessionQueue.async { [weak self] in
                guard let self, self.session.isRunning else { return }
                self.session.stopRunning()
            }
        }

        private func configureAndStart() {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if !self.isConfigured {
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .high
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input) else {
                        self.session.commitConfiguration()
                        self.reportAvailability(false)
                        return
                    }
                    self.session.addInput(input)
                    self.session.commitConfiguration()
                    self.isConfigured = true
                }

                if !self.session.isRunning {
                    self.session.startRunning()
                }
                self.reportAvailability(true)
            }
        }

        private func reportAvailability(_ available: Bool) {
            DispatchQueue.main.async { [onAvailabilityChange] in
                onAvailabilityChange(available)
            }
        }
    }
}
