import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Plays a recorded TS dropped anywhere on the view, in place of what is playing.
    func playsDroppedTSFile(_ model: AppModel) -> some View { modifier(TSFileDrop(model: model)) }
}

private struct TSFileDrop: ViewModifier {
    let model: AppModel
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 4)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], delegate: Delegate(model: model, isTargeted: $isTargeted))
    }

    private struct Delegate: DropDelegate {
        let model: AppModel
        @Binding var isTargeted: Bool

        /// Other files are refused while still being dragged, so nothing suggests they could be played.
        func validateDrop(info: DropInfo) -> Bool { !model.showScanSheet && Self.draggedTSFile() != nil }

        func dropEntered(info: DropInfo) { isTargeted = true }
        func dropExited(info: DropInfo) { isTargeted = false }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

        func performDrop(info: DropInfo) -> Bool {
            isTargeted = false
            guard let url = Self.draggedTSFile() else { return false }
            // The app dragged from is still in front: without this the playback keys would go there.
            NSApp.activate(ignoringOtherApps: true)
            model.openFile(url)
            return true
        }

        /// The first TS among the dragged files. From the drag pasteboard, because `DropInfo` gives
        /// the URLs only asynchronously, too late for `validateDrop`.
        private static func draggedTSFile() -> URL? {
            let urls = NSPasteboard(name: .drag)
                .readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            return urls?.first(where: isTSFile)
        }

        /// By extension first: another app may have claimed `.ts` for something else (TypeScript).
        private static func isTSFile(_ url: URL) -> Bool {
            guard !url.hasDirectoryPath else { return false }
            let ext = url.pathExtension.lowercased()
            return ["ts", "m2ts"].contains(ext)
                || UTType(filenameExtension: ext)?.conforms(to: .mpeg2TransportStream) == true
        }
    }
}
