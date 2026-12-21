/// What Control+Shift+V does with the clipboard. The text is pasted without its formatting:
/// a clipboard that holds anything besides plain text is replaced by its text for the paste,
/// and put back afterwards unless something else wrote to it in the meantime.
public enum PlainPasteRule {
    /// Pasteboard types that are plain text already. Apps add several names for the same text.
    static let plainTextTypes: Set<String> = [
        "public.utf8-plain-text",
        "public.utf16-plain-text",
        "public.utf16-external-plain-text",
        "public.plain-text",
        "NSStringPboardType",
    ]

    public enum Action: Equatable, Sendable {
        /// No text on the clipboard: nothing is pasted.
        case nothing
        /// Only plain text: a normal paste gives the same result.
        case paste
        /// Text with formatting or other content: paste this text, then restore.
        case pasteReplacing(String)
    }

    public static func action(text: String?, types: [String]) -> Action {
        guard let text, !text.isEmpty else { return .nothing }
        if types.allSatisfy({ plainTextTypes.contains($0) }) {
            return .paste
        }
        return .pasteReplacing(text)
    }

    /// nspasteboard.org markers that clipboard history apps honour. A password manager marks
    /// a password as concealed; that mark must survive on the text Gustave puts in its place.
    public static let concealedType = "org.nspasteboard.ConcealedType"
    public static let transientType = "org.nspasteboard.TransientType"

    /// Markers for what Gustave writes, the temporary text and the restored original alike.
    /// Both are transient, so a history app neither records the text alone nor the original a
    /// second time; the concealed mark is kept when the original had it.
    public static func markers(originalTypes: [String]) -> [String] {
        originalTypes.contains(concealedType) ? [transientType, concealedType] : [transientType]
    }

    /// The pasteboard change count only grows. Equal means nobody wrote after Gustave did.
    public static func shouldRestore(changeCountNow: Int, changeCountAfterWrite: Int) -> Bool {
        changeCountNow == changeCountAfterWrite
    }

    /// The app's own Paste menu item: Command+V with no other modifier (Accessibility reports
    /// Command alone as 0). Pressing it does not depend on the keys still held down.
    public static func isPasteMenuItem(commandChar: String?, modifiers: Int?, isEnabled: Bool?) -> Bool {
        commandChar?.uppercased() == "V" && modifiers == 0 && isEnabled == true
    }
}
