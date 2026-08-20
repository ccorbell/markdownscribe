//
//  DefinitionListHTML.swift
//  MarkdownScribe
//
//  Definition list → HTML, and the splice that puts it back into the fragment.
//

/// Renders extracted definition lists and substitutes them for their sentinels.
enum DefinitionListHTML {

    /// A definition list as `<dl>` with a `<dt>` per term and a `<dd>` per
    /// definition, groups emitted in source order.
    ///
    /// `inline` is supplied by `HTMLRenderer`, so terms and definitions get the
    /// same emitter as the rest of the document — emphasis, links, images,
    /// `==marks==`, and every customizing hook apply inside a definition
    /// exactly as they do in a paragraph.
    ///
    /// An empty definition (a bare `:` line) emits `<dd></dd>` rather than
    /// being dropped: it is what the author typed, and while typing it is the
    /// state a live preview sits in between the marker and the text.
    static func html(for list: DefinitionList,
                     prettyPrint: Bool,
                     inline: (String) -> String) -> String {
        var inner = ""
        for group in list.groups {
            for term in group.terms {
                inner += "<dt>\(inline(term))</dt>\n"
            }
            for definition in group.definitions {
                inner += "<dd>\(inline(definition))</dd>\n"
            }
        }
        return "<dl>\n\(prettyPrint ? indented(inner) : inner)</dl>\n"
    }

    /// Replaces each sentinel paragraph in `fragment` with its rendered list.
    static func splicing(_ fragment: String,
                         lists: [DefinitionList],
                         prettyPrint: Bool,
                         inline: (String) -> String) -> String {
        SourceSentinel.splicing(
            fragment,
            tag: DefinitionListExtractor.tag,
            rendered: lists.map { html(for: $0, prettyPrint: prettyPrint, inline: inline) })
    }

    private static func indented(_ html: String) -> String {
        html.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : "  \($0)" }
            .joined(separator: "\n")
    }
}
