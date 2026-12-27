import AppKit
@preconcurrency import House
import SwiftUI

/// A log as it grows.
struct LogView: View {
    let url: URL
    let live: Bool
    var height: CGFloat = 320

    @State private var follow = true
    @State private var text = ""
    @State private var truncated = false

    private struct Key: Hashable { let path: String; let live: Bool }

    var body: some View {
        VStack(alignment: .trailing, spacing: House.Space.xs) {
            LogTextView(text: (truncated ? "… (earlier output trimmed)\n" : "") + (text.isEmpty ? "(no output yet)" : text), follow: follow)
                .frame(height: height)
                .background(House.Ink.tagFill)
                .clipShape(RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous))
            HStack(spacing: 0) {
                if live { HouseTextLink(follow ? "Following" : "Follow", icon: follow ? "arrow.down.to.line" : nil) { follow.toggle() } }
                HouseTextLink("Open the file") { NSWorkspace.shared.open(url) }
            }
        }
        .task(id: Key(path: url.path, live: live)) {
            while !Task.isCancelled {
                let u = url
                let r = await Task.detached(priority: .utility) { ManifestStore.readTail(u, maxBytes: 192 * 1024) }.value
                if r.text != text { text = r.text; truncated = r.truncated }
                if !live { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// NSTextView: fast for big logs, native find and selection.
struct LogTextView: NSViewRepresentable {
    let text: String
    let follow: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextView()
        let tv = sv.documentView as! NSTextView
        tv.isEditable = false
        tv.isRichText = false
        tv.usesFindBar = true
        tv.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tv.textColor = .labelColor
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        let tv = sv.documentView as! NSTextView
        if tv.string != text {
            tv.string = text
            if follow { tv.scrollToEndOfDocument(nil) }
        }
    }
}
