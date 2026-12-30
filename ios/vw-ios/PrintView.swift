import PhotosUI
import SwiftUI

/// What's going to be printed. Shared between the Scan and Print tabs so a scan can be sent here.
@MainActor @Observable
final class LabelDraft {
    enum Source: String, CaseIterable, Identifiable {
        case text = "Text", photo = "Image"
        var id: Self { self }
    }

    var source: Source = .text
    var text = "Hello, M120!"
    /// The scan the current text came from, if any.
    var scan: ScanResult?

    func use(_ scan: ScanResult) {
        self.scan = scan
        text = scan.value
        source = .text
    }
}

/// The Print tab: printer connection, label layout, settings, preview and the Print button.
struct PrintView: View {
    let printer: PhomemoPrinter
    @Bindable var draft: LabelDraft

    // Label
    @State private var labelWidthMM = 40
    @State private var labelHeightMM = 30
    @State private var fontSize = 48.0
    @State private var bold = true
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: CGImage?
    @State private var ditherPhoto = true

    // Print
    @State private var settings = M120.Settings()
    @State private var copies = 1
    @State private var isPrinting = false

    private static let presets: [(width: Int, height: Int)] = [(50, 30), (40, 30), (40, 20), (30, 20), (25, 15)]

    var body: some View {
        NavigationStack {
            Form {
                printerSection.themedRows()
                labelSection.themedRows()
                contentSection.themedRows()
                settingsSection.themedRows()
                previewSection.themedRows()
            }
            .themedScrollBackground()
            .themedBars()
            .navigationTitle("Print")
            .safeAreaInset(edge: .bottom) { printButton }
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .alert("Printer error", isPresented: errorBinding) {
                Button("OK") { printer.lastError = nil }
            } message: {
                Text(printer.lastError ?? "")
            }
        }
    }

    // MARK: - Sections

    private var printerSection: some View {
        Section("Printer") {
            switch printer.state {
            case .unavailable(let reason):
                Label(reason, systemImage: "exclamationmark.triangle")
            case .idle:
                Button("Scan for printers", systemImage: "antenna.radiowaves.left.and.right") { printer.startScan() }
                discoveredList
            case .scanning:
                HStack {
                    ProgressView()
                    Text("Scanning… make sure the printer is on.")
                    Spacer()
                    Button("Stop") { printer.stopScan() }
                }
                discoveredList
            case .connecting(let name):
                HStack { ProgressView(); Text("Connecting to \(name)…") }
            case .connected(let name), .printing(let name, _):
                LabeledContent("Connected", value: name)
                if let status = printer.lastStatus {
                    LabeledContent("Status", value: status).font(.caption.monospaced())
                }
                Button("Disconnect", role: .destructive) { printer.disconnect() }
                    .disabled(isPrinting)
            }
        }
    }

    @ViewBuilder private var discoveredList: some View {
        ForEach(printer.discovered) { device in
            Button {
                printer.connect(to: device)
            } label: {
                HStack {
                    Image(systemName: device.looksLikePhomemo ? "printer.fill" : "dot.radiowaves.right")
                    Text(device.name)
                    Spacer()
                    Text("\(device.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var labelSection: some View {
        Section {
            Menu("Common sizes") {
                ForEach(Self.presets.indices, id: \.self) { index in
                    let preset = Self.presets[index]
                    Button("\(preset.width) × \(preset.height) mm") {
                        labelWidthMM = preset.width
                        labelHeightMM = preset.height
                    }
                }
            }
            Stepper("Width: \(labelWidthMM) mm", value: $labelWidthMM, in: 10...48)
            Stepper("Length: \(labelHeightMM) mm", value: $labelHeightMM, in: 10...200, step: 5)
        } header: {
            Text("Label size")
        } footer: {
            Text("Width is across the print head (max 48 mm); length is along the feed direction.")
        }
    }

    private var contentSection: some View {
        Section("Content") {
            Picker("Content", selection: $draft.source) {
                ForEach(LabelDraft.Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch draft.source {
            case .text:
                TextField("Label text", text: $draft.text, axis: .vertical)
                    .lineLimit(1...6)
                if let scan = draft.scan, scan.value == draft.text {
                    Label("From scan: \(scan.kindDescription)", systemImage: "camera.viewfinder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Size")
                    Slider(value: $fontSize, in: 12...160)
                }
                Toggle("Bold", isOn: $bold)
            case .photo:
                PhotosPicker(photo == nil ? "Choose image" : "Change image", selection: $photoItem, matching: .images)
                Toggle("Dither (better for photos)", isOn: $ditherPhoto)
            }
        }
    }

    private var settingsSection: some View {
        Section("Print settings") {
            Picker("Paper", selection: $settings.media) {
                ForEach(M120.MediaType.allCases) { Text($0.displayName).tag($0) }
            }
            Stepper("Density: \(settings.density)", value: $settings.density, in: M120.Settings.densityRange)
            Stepper("Speed: \(settings.speed)", value: $settings.speed, in: M120.Settings.speedRange)
            Stepper("Copies: \(copies)", value: $copies, in: 1...50)
        }
    }

    private var previewSection: some View {
        Section("Preview") {
            if let image = makeBitmap()?.cgImage() {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 300)
                    .border(.gray.opacity(0.5))
            } else {
                Text(draft.source == .photo ? "Choose an image to preview." : "Nothing to print.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var printButton: some View {
        Button(action: printLabel) {
            Group {
                if case .printing(_, let progress) = printer.state {
                    ProgressView(value: progress) { Text("Sending…") }
                } else {
                    Label("Print", systemImage: "printer")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!printer.isConnected || isPrinting || makeBitmap() == nil)
        .padding()
        .background(Theme.background.opacity(0.95))
    }

    // MARK: - Rendering

    private var widthDots: Int { min(labelWidthMM * M120.dotsPerMillimetre, M120.maxPrintWidthDots) }
    private var heightDots: Int { labelHeightMM * M120.dotsPerMillimetre }

    private func makeBitmap() -> MonochromeBitmap? {
        switch draft.source {
        case .text:
            guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let image = renderText() else { return nil }
            return Rasterizer.bitmap(from: image, widthDots: widthDots, heightDots: heightDots)
        case .photo:
            guard let photo else { return nil }
            return Rasterizer.bitmap(
                from: photo, widthDots: widthDots, heightDots: heightDots,
                dithering: ditherPhoto ? .floydSteinberg : .threshold(128)
            )
        }
    }

    /// Renders the text at exactly one pixel per printer dot.
    private func renderText() -> CGImage? {
        let content = Text(draft.text)
            .font(.system(size: fontSize, weight: bold ? .bold : .regular))
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.1)
            .foregroundStyle(.black)
            .padding(4)
            .frame(width: CGFloat(widthDots), height: CGFloat(heightDots))
            .background(.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        return renderer.cgImage
    }

    // MARK: - Actions

    private func printLabel() {
        guard let bitmap = makeBitmap() else { return }
        var job = Data()
        for _ in 0..<copies { job += M120.printJob(for: bitmap, settings: settings) }

        isPrinting = true
        Task {
            defer { isPrinting = false }
            do {
                try await printer.send(job)
            } catch {
                printer.lastError = error.localizedDescription
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = Rasterizer.decodeImage(data) {
                photo = image
            } else {
                printer.lastError = "Couldn't load that image."
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { printer.lastError != nil }, set: { if !$0 { printer.lastError = nil } })
    }
}

#Preview {
    PrintView(printer: PhomemoPrinter(), draft: LabelDraft())
        .themedApp()
}
