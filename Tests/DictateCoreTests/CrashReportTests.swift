import DictateCore
import Foundation
import Testing

@Suite struct CrashReportTests {
    private let ips = """
    {"app_name":"Dictate","bug_type":"309"}
    {"exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV"},
     "usedImages":[{"name":"dyld"},{"name":"Dictate"}],
     "threads":[
       {"frames":[{"symbol":"other","imageIndex":0}]},
       {"triggered":true,"frames":[{"symbol":"os_fault","imageIndex":0},{"imageOffset":6699,"imageIndex":1}]}]}
    """

    @Test func parsesTheTriggeredThread() {
        let crash = CrashReport.parse(ips: ips)
        #expect(crash?.what == "EXC_BAD_ACCESS SIGSEGV")
        #expect(crash?.frames == ["os_fault", "Dictate 0x1a2b"])
    }

    @Test func garbageIsNil() {
        #expect(CrashReport.parse(ips: "not a report") == nil)
        #expect(CrashReport.parse(ips: "header\nnot json") == nil)
    }

    @Test func issueURLEncodesPlusAndAmpersand() throws {
        let crash = CrashReport.Crash(what: "SIGSEGV", frames: ["a+b & c"])
        let url = CrashReport.issueURL(version: "0.9.1", build: "84", macOS: "Version 27", crash: crash)
        let s = url.absoluteString
        #expect(s.hasPrefix("https://github.com/KarimUOB/dictate/issues/new?title=Crash%20in%200%2E9%2E1"))
        #expect(!s.contains("+"))
        #expect(s.filter { $0 == "&" }.count == 1)
        let value = try #require(s.components(separatedBy: "&body=").last?.removingPercentEncoding)
        #expect(value.contains("**Dictate** 0.9.1 (84)\n**macOS** Version 27"))
        #expect(value.contains("```\nSIGSEGV\na+b & c\n```"))
    }
}
