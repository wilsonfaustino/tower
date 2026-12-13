import Foundation

// Whole-token match: no letter or digit may touch the key on either side,
// so "PROJ-14" does not match "proj-143" or "XPROJ-14".
// A plain search, not a regex: Activity calls this thousands of times per redraw, and a regex costs about 50 us a call.
public func ticketKey(_ key: String, matches text: String) -> Bool {
  func isKeyNeighbor(_ scalar: Unicode.Scalar) -> Bool { scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) }
  let scalars = text.unicodeScalars
  var searchStart = text.startIndex
  while let found = text.range(of: key, options: .caseInsensitive, range: searchStart..<text.endIndex) {
    let touchesBefore = found.lowerBound > text.startIndex && isKeyNeighbor(scalars[scalars.index(before: found.lowerBound)])
    let touchesAfter = found.upperBound < text.endIndex && isKeyNeighbor(scalars[found.upperBound])
    if !touchesBefore && !touchesAfter { return true }
    searchStart = text.index(after: found.lowerBound)
  }
  return false
}
