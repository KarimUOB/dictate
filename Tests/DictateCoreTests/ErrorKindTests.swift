import DictateCore
import Foundation
import Testing

/// `errorKind` is what every log line uses for an error: a type and case, or a domain and code, never text.
@Suite struct ErrorKindTests {
    enum Plain: Error { case timedOut, failed(String) }
    enum Describes: Error, CustomStringConvertible {
        case failed
        var description: String { "could not read /Users/someone/secret.txt: hello world" }
    }
    struct Message: Error, CustomStringConvertible { let description: String }

    @Test func enumCaseWithPayloadGivesOnlyTheCaseName() {
        #expect(errorKind(Plain.failed("the transcript text")) == "Plain.failed")
    }

    @Test func enumCaseWithoutPayloadGivesItsName() {
        #expect(errorKind(Plain.timedOut) == "Plain.timedOut")
    }

    @Test func enumThatDescribesItselfNeverLogsTheDescription() {
        let k = errorKind(Describes.failed)
        #expect(!k.contains("secret"))
        #expect(!k.contains(" world"))
        #expect(k.hasSuffix(" 0")) // domain and code
    }

    @Test func structGivesDomainAndCode() {
        let k = errorKind(Message(description: "the transcript text"))
        #expect(!k.contains("transcript"))
        #expect(k.hasSuffix(" 1"))
    }

    @Test func nsErrorGivesDomainAndCode() {
        let e = NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [NSLocalizedDescriptionKey: "file /a/b missing"])
        #expect(errorKind(e) == "NSCocoaErrorDomain 260")
    }
}
