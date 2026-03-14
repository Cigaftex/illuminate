import AVFoundation
import Combine
import Foundation
import UIKit

@MainActor
final class LightTorchController: NSObject, ObservableObject {
    @Published var ambientLux: Double = 0
    @Published var torchLevel: Float = 0
    @Published var isTorchAvailable = false
    @Published var isRunning = false
    @Published var cameraAuthorized = false
    @Published var statusText = "准备中"
    @Published var errorMessage: String?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "illuminate.session.queue")
    private let videoOutput = AVCaptureVideoDataOutput()
    private var videoDevice: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var isConfigured = false

    override init() {
        super.init()
        configureAudioSession()
        Task { await refreshAuthorizationAndStart() }
    }

    func refreshAuthorizationAndStart() async {
        let granted = await requestCameraPermissionIfNeeded()
        cameraAuthorized = granted
        if granted {
            await startSession()
        } else {
            statusText = "需要相机权限才能读取环境光并控制手电筒"
        }
    }

    func startSession() async {
        guard cameraAuthorized else { return }
        guard !isRunning else { return }

        if !isConfigured {
            let configured = await configureSession()
            guard configured else { return }
        }

        statusText = "正在检测环境光"
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            Task { @MainActor in
                self.isRunning = true
            }
        }
    }

    func stopSession() {
        statusText = "已停止"
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.setTorch(level: 0)
            Task { @MainActor in
                self.isRunning = false
                self.torchLevel = 0
            }
        }
    }

    func toggleRunning() {
        Task {
            if isRunning {
                stopSession()
            } else {
                await startSession()
            }
        }
    }

    private func requestCameraPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    private func configureSession() async -> Bool {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: false)
                    return
                }

                self.session.beginConfiguration()
                self.session.sessionPreset = .low

                do {
                    let discovery = AVCaptureDevice.DiscoverySession(
                        deviceTypes: [.builtInWideAngleCamera],
                        mediaType: .video,
                        position: .back
                    )
                    guard let device = discovery.devices.first else {
                        self.handleConfigError("未找到后置摄像头")
                        self.session.commitConfiguration()
                        continuation.resume(returning: false)
                        return
                    }

                    self.videoDevice = device
                    let input = try AVCaptureDeviceInput(device: device)
                    if self.session.canAddInput(input) {
                        self.session.addInput(input)
                        self.input = input
                    }

                    self.videoOutput.alwaysDiscardsLateVideoFrames = true
                    self.videoOutput.videoSettings = [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                    ]
                    self.videoOutput.setSampleBufferDelegate(self, queue: self.sessionQueue)

                    if self.session.canAddOutput(self.videoOutput) {
                        self.session.addOutput(self.videoOutput)
                    }

                    if let connection = self.videoOutput.connection(with: .video), connection.isVideoOrientationSupported {
                        connection.videoOrientation = .portrait
                    }

                    self.isConfigured = true
                    self.session.commitConfiguration()
                    Task { @MainActor in
                        self.isTorchAvailable = device.hasTorch
                        self.statusText = device.hasTorch ? "就绪" : "设备不支持手电筒"
                    }
                    continuation.resume(returning: true)
                } catch {
                    self.session.commitConfiguration()
                    self.handleConfigError(error.localizedDescription)
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func handleConfigError(_ message: String) {
        Task { @MainActor in
            self.errorMessage = message
            self.statusText = "配置失败"
        }
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // ignore; not essential for torch control
        }
    }

    private func luxToTorchLevel(_ lux: Double) -> Float {
        guard lux > 5 else { return 0 }
        let clamped = min(max(lux, 5), 1200)
        let normalized = (clamped - 5) / (1200 - 5)
        return Float(max(0.08, min(1.0, normalized)))
    }

    private func setTorch(level: Float) {
        guard let device = videoDevice, device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            if level <= 0.001 {
                device.torchMode = .off
            } else {
                try device.setTorchModeOn(level: min(max(level, 0.01), AVCaptureDevice.maxAvailableTorchLevel))
            }
            device.unlockForConfiguration()
        } catch {
            Task { @MainActor in
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func updateTorch(with lux: Double) {
        let level = luxToTorchLevel(lux)
        if abs(level - torchLevel) < 0.02 { return }
        setTorch(level: level)
        Task { @MainActor in
            self.torchLevel = level
            self.statusText = level > 0 ? "有光，手电筒已开启" : "环境过暗，手电筒关闭"
        }
    }
}

extension LightTorchController: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let metadata = CMCopyDictionaryOfAttachments(allocator: kCFAllocatorDefault, target: sampleBuffer, attachmentMode: kCMAttachmentMode_ShouldPropagate) as? [CFString: Any],
              let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return }

        let brightnessValue = (exif[kCGImagePropertyExifBrightnessValue] as? NSNumber)?.doubleValue ?? -6
        let lux = max(0, pow(2.0, brightnessValue) * 12.5)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.ambientLux = lux
            self.updateTorch(with: lux)
        }
    }
}
