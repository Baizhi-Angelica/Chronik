import AVFoundation
import SwiftUI
import UIKit

struct QRScannerSheetView: View {
    let onScanned: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var permissionDenied = false
    @State private var unavailable = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SwissLabel(text: "SCAN TOKEN QR")
                Spacer()
                Button("取消") { dismiss() }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SwissPalette.ink)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .background(SwissPalette.paper)

            SwissRule()

            ZStack {
                if permissionDenied {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(SwissPalette.inkSoft)
                        Text("未授予相机权限")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(SwissPalette.ink)
                        Text("请在 iPad「设置 → Chronik」中允许访问相机，或返回直接粘贴令牌。")
                            .font(.system(size: 13))
                            .foregroundStyle(SwissPalette.inkSoft)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SwissPalette.paper)
                } else if unavailable {
                    VStack(spacing: 12) {
                        Text("当前设备不支持相机扫码")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(SwissPalette.ink)
                        Text("请返回使用剪贴板粘贴 GitHub 令牌。")
                            .font(.system(size: 13))
                            .foregroundStyle(SwissPalette.inkSoft)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SwissPalette.paper)
                } else {
                    QRCameraPreview(
                        onCodeFound: { code in
                            onScanned(code)
                            dismiss()
                        },
                        onError: { denied in
                            if denied {
                                permissionDenied = true
                            } else {
                                unavailable = true
                            }
                        }
                    )

                    // Minimalist Swiss viewfinder square
                    Rectangle()
                        .strokeBorder(SwissPalette.paper, lineWidth: 2)
                        .frame(width: 240, height: 240)
                        .overlay(alignment: .bottom) {
                            Text("将 GitHub PAT 二维码对准框内")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(SwissPalette.paper)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.65))
                                .offset(y: 36)
                        }
                }
            }
        }
        .background(SwissPalette.paper)
    }
}

private struct QRCameraPreview: UIViewControllerRepresentable {
    let onCodeFound: (String) -> Void
    let onError: (Bool) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let vc = QRScannerController()
        vc.onCodeFound = onCodeFound
        vc.onError = onError
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerController, context: Context) {}
}

private final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeFound: ((String) -> Void)?
    var onError: ((Bool) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasReported = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        checkPermissionAndConfigure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureSession()
                    } else {
                        self?.onError?(true)
                    }
                }
            }
        default:
            onError?(true)
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onError?(false)
            return
        }

        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onError?(false)
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        output.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        self.previewLayer = preview

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.startRunning()
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasReported,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = obj.stringValue,
              !value.isEmpty else {
            return
        }
        hasReported = true
        session.stopRunning()
        onCodeFound?(value)
    }
}
