//
//  VariableSubstitution.swift
//  MarkdownScribe
//

import Foundation

/// `${name}` variable substitution over Markdown **source**, applied before
/// parsing (see `HTMLRenderer.render(markdown:)` and its `variables`
/// dictionary). A MarkdownScribe-specific convention, not a Markdown one.
///
/// Because substitution precedes parsing, a value may itself be Markdown or
/// raw HTML — HTML then flows through the normal `rawHTMLPolicy`. It also
/// means `${name}` inside code spans and code blocks is substituted like
/// anywhere else ("throughout the source").
public enum VariableSubstitution {

    /// Replaces each `${name}` whose name is a key in `variables`; any other
    /// `${…}` (unknown name, unclosed brace) is left literally as typed.
    /// One deterministic left-to-right pass — substituted values are never
    /// re-scanned, so a value mentioning `${other}` stays literal.
    public static func apply(_ variables: [String: String], to source: String) -> String {
        guard !variables.isEmpty, source.contains("${") else { return source }

        var output = ""
        output.reserveCapacity(source.count)
        var index = source.startIndex
        while let start = source.range(of: "${", range: index..<source.endIndex) {
            output += source[index..<start.lowerBound]
            if let close = source[start.upperBound...].firstIndex(of: "}"),
               let value = variables[String(source[start.upperBound..<close])] {
                output += value
                index = source.index(after: close)
            } else {
                // Not a known variable: emit the opener literally and keep
                // scanning right after it (so `${a${known}` still resolves
                // the inner reference).
                output += "${"
                index = start.upperBound
            }
        }
        output += source[index...]
        return output
    }
}
