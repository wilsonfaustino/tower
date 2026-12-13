import Core
import Foundation
import Testing

struct TicketKeyMatcherTests {
  @Test func matchesKeyAtStartOfTitle() {
    #expect(ticketKey("PROJ-14", matches: "PROJ-14 add export"))
  }

  @Test func matchesLowercaseKeyInBranchName() {
    #expect(ticketKey("PROJ-14", matches: "feature/proj-14-export"))
  }

  @Test func rejectsLongerTicketNumber() {
    #expect(!ticketKey("PROJ-14", matches: "proj-143-export"))
  }

  @Test func rejectsLongerProjectPrefix() {
    #expect(!ticketKey("PROJ-14", matches: "XPROJ-14"))
  }

  @Test func matchesLaterKeyAfterRejectedOne() {
    #expect(ticketKey("PROJ-14", matches: "proj-143 and proj-14"))
  }

  @Test func matchesKeyAtEndOfText() {
    #expect(ticketKey("PROJ-14", matches: "Fix export (Proj-14)"))
  }

  @Test func matchesKeyBetweenUnderscores() {
    #expect(ticketKey("PROJ-14", matches: "feature_proj-14_export"))
  }

  @Test func rejectsEmptyText() {
    #expect(!ticketKey("PROJ-14", matches: ""))
  }

  // The earlier regex matcher, kept as the reference so the faster matcher gives the same answers.
  @Test(arguments: [
    "PROJ-14", "proj-14", "xproj-14", "proj-140", "proj-14x", "proj-14-1", "1proj-14", "proj-14proj-14 proj-14",
    "a-proj-14.b", "PROJ-1", "PROJ-14é", "éPROJ-14", "proj–14", "PROJ-14\nnext", "", "proj-14proj-14",
  ])
  func matchesRegexReference(text: String) {
    let pattern = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: "PROJ-14") + "(?![A-Za-z0-9])"
    let expected = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    #expect(ticketKey("PROJ-14", matches: text) == expected)
  }
}
