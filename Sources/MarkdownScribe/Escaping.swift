//
//  Escaping.swift
//  MarkdownScribe
//

/// HTML entity escaping for the two contexts the emitter writes into. Escaping
/// is always on for text and attribute output — it is not an option. Raw-HTML
/// passthrough (`HTMLRenderOptions.rawHTMLPolicy == .pass`) bypasses these by
/// design and is never double-escaped.
///
/// Public so `HTMLRenderCustomizing` implementations can build their own
/// correctly escaped fragments.
public enum HTMLEscaping {

    /// Escapes a string for element text content: `&`, `<`, `>`.
    public static func text(_ string: String) -> String {
        var output = ""
        output.reserveCapacity(string.count)
        for character in string {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            default: output.append(character)
            }
        }
        return output
    }

    /// Escapes a string for a double-quoted attribute value: text escapes plus
    /// `"` and `'`.
    public static func attribute(_ string: String) -> String {
        var output = ""
        output.reserveCapacity(string.count)
        for character in string {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&#39;"
            default: output.append(character)
            }
        }
        return output
    }
}
