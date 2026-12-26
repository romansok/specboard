import Foundation

/// A change to one part of a long text, such as ticking a checkbox.
/// The part has to be in the text as it is now, so a newer edit elsewhere in it is never lost.
public struct TextEdit: Equatable {
    public let find: String
    public let replace: String

    public init(find: String, replace: String) { (self.find, self.replace) = (find, replace) }

    fileprivate func apply(to text: String) throws -> String {
        guard !find.isEmpty else { throw StoreError.invalid("The text to find can't be empty.") }
        let start = "\"\(find.prefix(80))\(find.count > 80 ? "…" : "")\""
        guard let place = text.range(of: find, options: .literal) else {
            throw StoreError.conflict("\(start) is not in the text. It may have changed: read it again.")
        }
        let next = text.unicodeScalars.index(after: place.lowerBound)
        guard text.range(of: find, options: .literal, range: next..<text.endIndex) == nil else {
            throw StoreError.invalid("\(start) is in the text more than once. Include more of the text around it.")
        }
        return text.replacingCharacters(in: place, with: replace)
    }
}

public extension String {
    /// Makes the edits one after the other. If one can't be made, none is.
    func applying(_ edits: [TextEdit]) throws -> String { try edits.reduce(self) { try $1.apply(to: $0) } }
}
