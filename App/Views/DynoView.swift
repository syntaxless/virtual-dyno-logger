import SwiftUI
import WebKit

/// The Dyno tab: the Virtual Dyno itself, bundled in the app, under the app's green title bar. "Open in Dyno" on a run
/// (Runs tab, or the Record screen after a run) loads its log and track here with no upload.
struct DynoView: View {
    @EnvironmentObject private var dyno: DynoBridge
    @State private var sharing: SharePayload?
    @State private var preparing = false
    @ObservedObject private var dd = DragonDrive.shared
    @State private var asking = false
    @State private var posting = false
    @State private var posted: String?

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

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

            if dyno.peaks != nil {
                HStack(spacing: 12) {
                    Button(preparing ? "Making the card..." : "Share chart") {
                        preparing = true
                        Task {
                            if let items = await dyno.shareItems() { sharing = SharePayload(items: items) }
                            preparing = false
                        }
                    }
                    .buttonStyle(BracketButtonStyle())
                    .disabled(preparing)
                    if dd.signedIn {
                        Button(posting ? "Posting..." : "Post to Dragon Drive") { asking = true }
                            .buttonStyle(BracketButtonStyle())
                            .disabled(posting)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(Phosphor.bg)
            }
            // A coast-down's drag and rolling resistance, or car values typed in the dyno, kept in the car's details.
            if let m = dyno.measuredForCar {
                HStack(spacing: 8) {
                    Button("Save to \(m.car)") { posted = dyno.saveMeasuredToCar() }
                        .buttonStyle(BracketButtonStyle())
                    Text(m.changed.map(\.name).joined(separator: ", "))
                        .font(.vtSmall).foregroundStyle(Phosphor.mut).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(Phosphor.bg)
            }
            if let posted {
                PromptLine(text: posted, color: posted.hasPrefix("Posted") || posted.hasPrefix("Saved") ? Phosphor.fg : Phosphor.err)
                    .font(.vtBody)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Phosphor.bg)
            }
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
        .sheet(item: $sharing) { ShareSheet(items: $0.items) }
        .confirmationDialog("Post this chart to your Dragon Drive feed?", isPresented: $asking, titleVisibility: .visible) {
            Button("Post for followers") { post(.followers) }
            Button("Post for everyone") { post(.public) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Dragon Drive gets the shown pull's peaks, its curve and the chart link. No GPS track is posted.")
        }
        .onChange(of: dyno.runName) { posted = nil }
    }

    private func post(_ visibility: DragonDrive.Visibility) {
        posting = true
        posted = nil
        Task {
            if let run = await dyno.dragonDriveRun() {
                do {
                    try await dd.post(run, visibility: visibility)
                    posted = "Posted to your Dragon Drive feed" + (visibility == .public ? " for everyone." : " for your followers.")
                } catch {
                    posted = error.localizedDescription
                }
            } else {
                posted = "There's no pull on the dyno to post."
            }
            posting = false
        }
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
