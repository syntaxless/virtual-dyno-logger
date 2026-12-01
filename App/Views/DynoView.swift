import SwiftUI
import WebKit

/// The Dyno tab: the Virtual Dyno itself, bundled in the app, under the app's green title bar. "Open in Dyno" on a run
/// (Runs tab, or the Record screen after a run) loads its log and track here with no upload.
struct DynoView: View {
    @EnvironmentObject private var dyno: DynoBridge

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("trbo@losr: ~/dyno")
                Spacer()
                if let p = dyno.peaks {
                    Text("\(Int(p.hp.rounded())) HP" + (p.torque.map { " · \(Int($0.rounded())) LB-FT" } ?? ""))
                } else if let name = dyno.runName {
                    Text(name).lineLimit(1).truncationMode(.middle)
                }
            }
            .font(.vt(21))
            .tracking(1)
            .foregroundStyle(Phosphor.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(Phosphor.fg)

            if let e = dyno.loadError {
                PromptLine(text: e, color: Phosphor.err)
                    .font(.vtBody)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Phosphor.bg)
            }
            DynoWebView(web: dyno.webView)
        }
        .background(CRTBackground())
        .sheet(item: $dyno.shared) { ShareSheet(items: [$0.url]) }
    }
}

private struct DynoWebView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The system share sheet, for the image the dyno's Print button saves.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
