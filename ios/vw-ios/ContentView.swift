import SwiftUI

/// The app's root: a Scan tab and a Print tab sharing one printer connection and one label draft.
struct ContentView: View {
    enum Page: Hashable { case scan, print }

    @State private var page: Page = ScanView.isAvailableOnThisPlatform ? .scan : .print
    @State private var printer = PhomemoPrinter()
    @State private var draft = LabelDraft()
    @State private var scans: [ScanResult] = []

    var body: some View {
        // Uses .tabItem/.tag (not the iOS 18 `Tab` API) so the app still runs on iPadOS 17.
        TabView(selection: $page) {
            if ScanView.isAvailableOnThisPlatform {
                ScanView(scans: $scans, isActive: page == .scan) { scan in
                    draft.use(scan)
                    page = .print
                }
                .tabItem { Label("Scan", systemImage: "qrcode.viewfinder") }
                .tag(Page.scan)
            }
            PrintView(printer: printer, draft: draft)
                .tabItem { Label("Print", systemImage: "printer") }
                .tag(Page.print)
        }
        .themedApp()
    }
}

#Preview {
    ContentView()
}
