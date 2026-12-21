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
