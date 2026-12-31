import AppKit
import SwiftUI

/// The public marks of the services Verso talks to, used where a symbol would go. They are the published ones, unchanged:
/// GitLab's fox in its own three oranges (devicon.dev), and GitHub's cat in one colour, as GitHub asks (simpleicons.org).
/// Given a tint, as on a balloon, a mark is drawn in that one colour so that it stands out on any background.
@MainActor enum Logo {
    static let github = "logo.github", gitlab = "logo.gitlab"

    /// Whether it has colours of its own. The others take the tint of what is around them.
    static func hasColours(_ name: String) -> Bool { name == gitlab }

    /// A copy at the given width and height, or nil when the name is an ordinary symbol.
    static func image(_ name: String, side: CGFloat, tint: NSColor? = nil) -> NSImage? {
        guard let base = marks[name] else { return nil }
        let size = NSSize(width: side, height: side)
        guard let tint else {
            let image = base.copy() as! NSImage
            image.size = size
            image.isTemplate = !hasColours(name)
            return image
        }
        return NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    private static let marks: [String: NSImage] = [
        github: #"<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>"#,
        gitlab: ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128"><path fill="#E24329" d="m124.755 51.382-.177-.452L107.47 6.282a4.459 4.459 0 0 0-1.761-2.121 4.581 4.581 0 0 0-5.236.281 4.578 4.578 0 0 0-1.518 2.304L87.404 42.088H40.629L29.077 6.746a4.492 4.492 0 0 0-1.518-2.31 4.581 4.581 0 0 0-5.236-.281 4.502 4.502 0 0 0-1.761 2.121L3.422 50.904l-.17.452c-5.059 13.219-.763 28.192 10.537 36.716l.059.046.157.111 26.061 19.516 12.893 9.758 7.854 5.93a5.283 5.283 0 0 0 6.388 0l7.854-5.93 12.893-9.758 26.218-19.634.065-.052c11.273-8.526 15.562-23.472 10.524-36.677z"/><path fill="#FC6D26" d="m124.755 51.382-.177-.452a57.79 57.79 0 0 0-23.005 10.341L64 89.682c12.795 9.68 23.934 18.09 23.934 18.09l26.218-19.634.065-.052c11.291-8.527 15.586-23.488 10.538-36.704z"/><path fill="#FCA326" d="m40.066 107.771 12.893 9.758 7.854 5.93a5.283 5.283 0 0 0 6.388 0l7.854-5.93 12.893-9.758s-11.152-8.436-23.947-18.09a18379.202 18379.202 0 0 0-23.935 18.09z"/><path fill="#FC6D26" d="M26.42 61.271A57.73 57.73 0 0 0 3.422 50.904l-.17.452c-5.059 13.219-.763 28.192 10.537 36.716l.059.046.157.111 26.061 19.516L64 89.655 26.42 61.271z"/></svg>"##,
    ].compactMapValues { NSImage(data: Data($0.utf8)) }
}

/// A symbol, or one of the marks in ``Logo`` when the name is one. A mark is a little larger than the font size, so that it
/// looks as big as a symbol at that size.
struct Symbol: View {
    let name: String
    var size: CGFloat = 13
    var weight: Font.Weight = .regular

    init(_ name: String, size: CGFloat = 13, weight: Font.Weight = .regular) {
        (self.name, self.size, self.weight) = (name, size, weight)
    }

    var body: some View {
        if let mark = Logo.image(name, side: (size * 1.05).rounded()) {
            if Logo.hasColours(name) {
                Image(nsImage: mark).renderingMode(.original)
            } else {
                // One colour: black or white like the text, as the service shows it, not the accent.
                Image(nsImage: mark).renderingMode(.template).foregroundStyle(Theme.ink)
            }
        } else {
            Image(systemName: name).font(.system(size: size, weight: weight))
        }
    }
}
