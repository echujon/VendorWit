import SwiftUI

#if os(iOS)
import AVFoundation
import Vision
import VisionKit
#endif

/// Something read by the camera: a QR code, a barcode, or a piece of text.
struct ScanResult: Identifiable, Equatable {
    enum Kind: Equatable {
        case qrCode
        case barcode(symbology: String)
        case text
    }

    let id = UUID()
    let kind: Kind
    let value: String
    var date = Date()

    var kindDescription: String {
        switch kind {
        case .qrCode: "QR code"
        case .barcode(let symbology): "Barcode (\(symbology))"
        case .text: "Text"
        }
    }

    var systemImage: String {
        switch kind {
        case .qrCode: "qrcode"
        case .barcode: "barcode"
        case .text: "text.viewfinder"
        }
    }
}

/// Which kinds of things the live scanner looks for.
enum ScanMode: String, CaseIterable, Identifiable {
    case all = "All"
    case codes = "QR & barcodes"
    case text = "Text"

    var id: Self { self }

    var hint: String {
        switch self {
        case .all: "Tap a highlighted code or text to add it."
        case .codes: "Point at a QR code or barcode. It's added automatically."
        case .text: "Tap highlighted text to add it."
        }
    }
}

/// The Scan tab: a live camera scanner on top, the list of scanned items below.
struct ScanView: View {
    /// Live scanning needs VisionKit's camera scanner, which only exists on iPhone and iPad.
    static var isAvailableOnThisPlatform: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    @Binding var scans: [ScanResult]
    /// The camera only runs while this tab is on screen.
    var isActive: Bool
    /// Called when the user chooses to print a scanned item.
    var onPrint: (ScanResult) -> Void

    @State private var mode: ScanMode = .all

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Scan for", selection: $mode) {
                    ForEach(ScanMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .bottom])

                LiveScanner(mode: mode, isActive: isActive, onScan: add)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 260, idealHeight: 420)
                    .overlay(alignment: .bottom) {
                        if Self.deviceCanScan {
                            hint
                        }
                    }
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.accent.opacity(0.5), lineWidth: 1))
                    .padding(.horizontal)

                scannedList
            }
            .background(Theme.backgroundGradient.ignoresSafeArea())
            .themedBars()
            .navigationTitle("Scan")
            .toolbar {
                if !scans.isEmpty {
                    Button("Clear", role: .destructive) { scans.removeAll() }
                }
            }
        }
    }

    private static var deviceCanScan: Bool {
        #if os(iOS)
        DataScannerViewController.isSupported
        #else
        false
        #endif
    }

    private var hint: some View {
        Text(mode.hint)
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(10)
    }

    private var scannedList: some View {
        List {
            Section(scans.isEmpty ? "Nothing scanned yet" : "Scanned") {
                ForEach(scans) { scan in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: scan.systemImage)
                            .font(.title2)
                            .frame(width: 32)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scan.value)
                                .lineLimit(3)
                                .textSelection(.enabled)
                            Text("\(scan.kindDescription) · \(scan.date.formatted(date: .omitted, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Print", systemImage: "printer") { onPrint(scan) }
                            .buttonStyle(.bordered)
                    }
                }
                .onDelete { scans.remove(atOffsets: $0) }
            }
            .themedRows()
        }
        .scrollContentBackground(.hidden) // let the screen's navy gradient show through
    }

    /// Adds a scan to the top of the list; scanning something already listed moves it to the top.
    private func add(_ scan: ScanResult) {
        scans.removeAll { $0.kind == scan.kind && $0.value == scan.value }
        scans.insert(scan, at: 0)
    }
}

/// The live camera view, or an explanation of why it can't run.
private struct LiveScanner: View {
    let mode: ScanMode
    let isActive: Bool
    let onScan: (ScanResult) -> Void

    @State private var cameraAllowed: Bool?

    var body: some View {
        Group {
            #if os(iOS)
            if !DataScannerViewController.isSupported {
                unavailable("This device can't scan. Live scanning needs an iPhone or iPad with an A12 chip or newer; the Simulator can't scan.")
            } else if cameraAllowed == nil {
                ProgressView()
            } else if cameraAllowed == false || !DataScannerViewController.isAvailable {
                unavailable("Camera access is off. Turn it on in Settings → Privacy & Security → Camera → vw-ios.")
            } else if isActive {
                DataScannerRepresentable(mode: mode, onScan: onScan)
                    .id(mode) // recognised data types can't change after creation, so rebuild per mode
            } else {
                Color.black
            }
            #else
            unavailable("Scanning is only available on iPhone and iPad.")
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .task { cameraAllowed = await Self.requestCameraAccess() }
    }

    private func unavailable(_ message: String) -> some View {
        ContentUnavailableView("Scanner unavailable", systemImage: "camera.metering.unknown", description: Text(message))
            .background(Theme.surface)
    }

    private static func requestCameraAccess() async -> Bool {
        #if os(iOS)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
        #else
        return false
        #endif
    }
}

#if os(iOS)
/// Wraps VisionKit's `DataScannerViewController` for SwiftUI.
private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let mode: ScanMode
    let onScan: (ScanResult) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        var types: Set<DataScannerViewController.RecognizedDataType> = []
        if mode != .text { types.insert(.barcode()) }
        if mode != .codes { types.insert(.text()) }

        let scanner = DataScannerViewController(
            recognizedDataTypes: types,
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: DataScannerRepresentable

        init(parent: DataScannerRepresentable) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if let result = ScanResult(item) { parent.onScan(result) }
        }

        /// In codes-only mode, add each newly seen code automatically — no tap needed.
        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            guard parent.mode == .codes else { return }
            for item in addedItems {
                if case .barcode = item, let result = ScanResult(item) { parent.onScan(result) }
            }
        }
    }
}

private extension ScanResult {
    init?(_ item: RecognizedItem) {
        switch item {
        case .barcode(let barcode):
            guard let payload = barcode.payloadStringValue, !payload.isEmpty else { return nil }
            let symbology = barcode.observation.symbology
            self.init(
                kind: symbology == .qr ? .qrCode : .barcode(symbology: Self.name(of: symbology)),
                value: payload
            )
        case .text(let text):
            let transcript = text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !transcript.isEmpty else { return nil }
            self.init(kind: .text, value: transcript)
        @unknown default:
            return nil
        }
    }

    /// "VNBarcodeSymbologyEAN13" → "EAN13"
    static func name(of symbology: VNBarcodeSymbology) -> String {
        let raw = symbology.rawValue
        return raw.hasPrefix("VNBarcodeSymbology") ? String(raw.dropFirst("VNBarcodeSymbology".count)) : raw
    }
}
#endif

#Preview {
    ScanView(scans: .constant([
        ScanResult(kind: .qrCode, value: "https://example.com"),
        ScanResult(kind: .barcode(symbology: "EAN13"), value: "4006381333931"),
        ScanResult(kind: .text, value: "Batch 42 – Best before 2027-01"),
    ]), isActive: false) { _ in }
        .themedApp()
}
