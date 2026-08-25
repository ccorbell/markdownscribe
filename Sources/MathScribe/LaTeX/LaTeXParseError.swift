//
//  LaTeXParseError.swift
//  MathScribe
//

/// What went wrong while reading LaTeX, and where.
///
/// The offset is the point of the whole type. On the MathML path an author gets an
/// `XMLParser` line and column against markup they very likely did not write by hand;
/// here they wrote every character, so pointing at one is worth doing. A caller
/// rendering a failed expression as literal text can use it to underline the offending
/// run, and ``description`` is already a serviceable one-line message.
public struct LaTeXParseError: Error, Equatable, Sendable, CustomStringConvertible {

    public enum Reason: Equatable, Sendable {
        /// A control sequence outside the supported command and symbol set.
        case unknownCommand(String)
        /// A token that cannot appear here, e.g. `^` with nothing to attach to.
        case unexpectedToken(String)
        /// The source ended while something was still open.
        case unexpectedEnd(expected: String)
        /// A command that takes arguments ran out of them.
        case missingArgument(command: String)
        /// A `}` with no `{`.
        case unmatchedGroupClose
        /// `\left` or `\right` followed by something that is not a delimiter.
        case invalidDelimiter(String)
        /// `\begin{a} … \end{b}`.
        case mismatchedEnvironment(began: String, ended: String)
        /// An environment outside the supported set.
        case unknownEnvironment(String)
        /// Two subscripts or two superscripts on one base.
        case doubleScript(String)
        /// The source held no expression at all.
        case emptyExpression
    }

    public let reason: Reason

    /// Zero-based character offset into the source the parser was given.
    public let offset: Int

    public init(_ reason: Reason, offset: Int) {
        self.reason = reason
        self.offset = offset
    }

    public var description: String {
        "\(message) (at offset \(offset))"
    }

    private var message: String {
        switch reason {
        case let .unknownCommand(name):
            return "unknown command \\\(name)"
        case let .unexpectedToken(text):
            return "unexpected \(text)"
        case let .unexpectedEnd(expected):
            return "expression ended while expecting \(expected)"
        case let .missingArgument(command):
            return "\\\(command) is missing an argument"
        case .unmatchedGroupClose:
            return "unmatched }"
        case let .invalidDelimiter(text):
            return "\(text) is not a delimiter"
        case let .mismatchedEnvironment(began, ended):
            return "\\begin{\(began)} closed by \\end{\(ended)}"
        case let .unknownEnvironment(name):
            return "unknown environment \(name)"
        case let .doubleScript(marker):
            return "double \(marker) — use braces to group the script"
        case .emptyExpression:
            return "no expression"
        }
    }
}
