import AVFoundation
import SwiftUI
import UIKit

/// Camera preview that reports the first QR code it reads.
struct QRScannerView: UIViewControllerRepresentable {
    /// Return `true` to accept the code and stop scanning, `false` to keep scanning.
    var onCode: (String) -> Bool
    var onError: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let controller = QRScannerController()
        controller.onCode = onCode
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerController, context: Context) {}
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Bool)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.configure()
                    } else {
                        self.onError?(T("Accès caméra refusé. Autorise-le dans Réglages > Control Center."))
                    }
                }
            }
        default:
            onError?(T("Accès caméra refusé. Autorise-le dans Réglages > Control Center."))
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onError?(T("Caméra indisponible sur cet appareil."))
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onError?(T("Lecture des QR codes indisponible."))
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        // `startRunning()` blocks: never call it on the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [session] in
            session.startRunning()
        }
    }

    private func stop() {
        guard session.isRunning else { return }
        DispatchQueue.global(qos: .userInitiated).async { [session] in
            session.stopRunning()
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !handled,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue,
              !value.isEmpty else { return }
        handled = true
        if onCode?(value) == true {
            stop()
        } else {
            // Not a Kixou pairing code: keep scanning after a short cooldown.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.handled = false
            }
        }
    }
}

// MARK: - Pairing sheet

struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var api: KixouAPI
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                QRScannerView(
                    onCode: { code in
                        if api.applyPairingURL(code) {
                            dismiss()
                            return true
                        }
                        error = T("QR non reconnu : utilise l'URL d'appairage affichée par le PC.")
                        return false
                    },
                    onError: { message in
                        error = message
                    }
                )
                .ignoresSafeArea()

                Text(error ?? T("Vise le QR code affiché par le PC (TUI ou terminal)."))
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(error == nil ? KixouTheme.text : KixouTheme.orange)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
            }
            .navigationTitle(T("Scanner le QR"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(T("Fermer")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Pairing URL

extension KixouAPI {
    /// Applies a `http(s)://host:port/?token=…` pairing URL (QR code or link).
    /// Returns `false` when the payload is not a Kixou pairing URL.
    @discardableResult
    func applyPairingURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let token = components.queryItems?.first(where: { $0.name == "token" })?.value,
              !token.isEmpty else { return false }

        serverHost = host
        if let port = components.port {
            serverPort = String(port)
        }
        useHTTPS = scheme == "https"
        apiToken = token
        applyServerSettings()
        showToast(T("Appareil appairé"), tone: .success)
        return true
    }
}
