import AppKit
import MacWheelsCore
import SwiftUI

struct ActionIcon: View {
    let preset: Preset
    var iconOverride: String?
    var applicationURL: URL?
    var appIconSize: CGFloat = 16

    var body: some View {
        if let icon = iconOverride {
            if NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil {
                Image(systemName: icon)
            } else {
                Text(icon).lineLimit(1).minimumScaleFactor(0.7)
            }
        } else if let icon = applicationIcon {
            Image(nsImage: icon)
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
                .frame(width: appIconSize, height: appIconSize)
        } else if let symbol = preset.wheelSymbol {
            Image(systemName: symbol)
        }
    }

    private var applicationIcon: NSImage? {
        guard let applicationURL, FileManager.default.fileExists(atPath: applicationURL.path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: applicationURL.path)
        return icon.isValid ? icon : nil
    }
}

extension Preset {
    var wheelSymbol: String? {
        switch self {
        case .none, .custom: nil
        case .missionControl: "rectangle.3.group"
        case .appWindows: "macwindow.on.rectangle"
        case .showDesktop: "desktopcomputer"
        case .previousSpace: "rectangle.leadinghalf.inset.filled"
        case .nextSpace: "rectangle.trailinghalf.inset.filled"
        case .cycleWindow: "arrow.clockwise"
        case .minimizeWindow: "minus.rectangle"
        case .hideApp: "eye.slash"
        case .closeWindow: "xmark.rectangle"
        case .fullScreen: "arrow.up.left.and.arrow.down.right"
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .newTab: "plus.rectangle.on.rectangle"
        case .closeTab: "xmark.square"
        case .reopenTab: "arrow.uturn.backward.square"
        case .nextTab: "rectangle.portrait.and.arrow.right"
        case .previousTab: "arrow.left.to.line"
        case .reloadPage: "arrow.clockwise.circle"
        case .addressBar: "text.cursor"
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .paste: "clipboard"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .selectAll: "selection.pin.in.out"
        case .find: "magnifyingglass"
        case .pasteAndMatchStyle: "doc.on.clipboard"
        case .volumeUp: "speaker.wave.3"
        case .volumeDown: "speaker.wave.1"
        case .mute: "speaker.slash"
        case .playPause: "playpause"
        case .nextTrack: "forward.end"
        case .previousTrack: "backward.end"
        case .leftClick: "l.circle"
        case .middleClick: "m.circle"
        case .rightClick: "r.circle"
        case .doubleClick: "cursorarrow.click.2"
        case .scrollUp: "arrow.up.circle"
        case .scrollDown: "arrow.down.circle"
        case .scrollLeft: "arrow.left.circle"
        case .scrollRight: "arrow.right.circle"
        case .openFinder: "folder"
        case .openApp: "arrow.up.forward.app"
        case .openFile: "doc"
        case .openWebsite: "globe"
        case .screenshot: "viewfinder"
        case .screenshotTools: "camera.metering.center.weighted"
        }
    }
}
