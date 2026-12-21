import Testing
@testable import GustaveCore

@Test func noTextPastesNothing() {
    #expect(PlainPasteRule.action(text: nil, types: ["public.png"]) == .nothing)
    #expect(PlainPasteRule.action(text: "", types: ["public.utf8-plain-text"]) == .nothing)
}

@Test func plainTextOnlyIsAPlainPaste() {
    let types = ["public.utf8-plain-text", "NSStringPboardType"]
    #expect(PlainPasteRule.action(text: "hello", types: types) == .paste)
}

@Test(arguments: [
    ["public.rtf", "public.utf8-plain-text"],
    ["public.html", "public.utf8-plain-text"],
    ["public.utf8-plain-text", "com.apple.webarchive"],
    ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
])
func formattedTextIsReplacedByItsText(types: [String]) {
    #expect(PlainPasteRule.action(text: "hello", types: types) == .pasteReplacing("hello"))
}

@Test func restoresOnlyWhenNobodyWroteAfterGustave() {
    #expect(PlainPasteRule.shouldRestore(changeCountNow: 12, changeCountAfterWrite: 12))
    #expect(!PlainPasteRule.shouldRestore(changeCountNow: 13, changeCountAfterWrite: 12))
}

@Test func onlyAnEnabledCommandVItemIsPaste() {
    #expect(PlainPasteRule.isPasteMenuItem(commandChar: "V", modifiers: 0, isEnabled: true))
    #expect(PlainPasteRule.isPasteMenuItem(commandChar: "v", modifiers: 0, isEnabled: true))
    // Paste and Match Style (Option+Shift+Command+V) and a disabled Paste are not it.
    #expect(!PlainPasteRule.isPasteMenuItem(commandChar: "V", modifiers: 3, isEnabled: true))
    #expect(!PlainPasteRule.isPasteMenuItem(commandChar: "V", modifiers: 0, isEnabled: false))
    #expect(!PlainPasteRule.isPasteMenuItem(commandChar: "C", modifiers: 0, isEnabled: true))
    #expect(!PlainPasteRule.isPasteMenuItem(commandChar: nil, modifiers: nil, isEnabled: nil))
}

@Test func whatGustaveWritesIsTransientAndKeepsTheConcealedMark() {
    #expect(PlainPasteRule.markers(originalTypes: ["public.rtf", "public.utf8-plain-text"])
        == ["org.nspasteboard.TransientType"])
    #expect(PlainPasteRule.markers(originalTypes: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"])
        == ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"])
}
