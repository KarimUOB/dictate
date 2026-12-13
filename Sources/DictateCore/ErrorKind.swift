import Foundation

/// An error's type and case (or its NSError domain and code) for the log, never its message:
/// messages can carry paths or text.
public func errorKind(_ e: Error) -> String {
    let m = Mirror(reflecting: e)
    if m.displayStyle == .enum {
        if let label = m.children.first?.label { return "\(type(of: e)).\(label)" } // a case with a payload
        // A case without one prints as its name, unless its type describes itself: then it could print anything.
        let name = "\(e)"
        if (1...40).contains(name.count), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
            return "\(type(of: e)).\(name)"
        }
    }
    let ns = e as NSError
    return "\(ns.domain) \(ns.code)"
}
