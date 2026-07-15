//
//  MarkdownStripper.swift
//  CometChatPushNotifications
//
//  Lightweight utility to strip markdown formatting from notification text.
//  Foundation-only, safe for use in app extensions.
//

import Foundation

struct MarkdownStripper {

    /// Strips all common markdown formatting from the given text, returning plain text.
    static func stripMarkdown(_ text: String) -> String {
        var result = text

        // Order matters — process multi-char markers before single-char ones

        // Bold + Italic (***text*** or ___text___)
        result = result.replacingOccurrences(
            of: #"\*{3}(.+?)\*{3}"#, with: "$1", options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"_{3}(.+?)_{3}"#, with: "$1", options: .regularExpression
        )

        // Bold (**text** or __text__)
        result = result.replacingOccurrences(
            of: #"\*{2}(.+?)\*{2}"#, with: "$1", options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"_{2}(.+?)_{2}"#, with: "$1", options: .regularExpression
        )

        // Italic (*text* or _text_)
        result = result.replacingOccurrences(
            of: #"\*(.+?)\*"#, with: "$1", options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\b_(.+?)_\b"#, with: "$1", options: .regularExpression
        )

        // Strikethrough (~~text~~)
        result = result.replacingOccurrences(
            of: #"~~(.+?)~~"#, with: "$1", options: .regularExpression
        )

        // Inline code (`text`)
        result = result.replacingOccurrences(
            of: #"`(.+?)`"#, with: "$1", options: .regularExpression
        )

        // Links [text](url) → text
        result = result.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression
        )

        // Images ![alt](url) → alt
        result = result.replacingOccurrences(
            of: #"!\[([^\]]*)\]\([^\)]+\)"#, with: "$1", options: .regularExpression
        )

        // Underline (<u>text</u>)
        result = result.replacingOccurrences(
            of: #"<u>(.+?)</u>"#, with: "$1", options: [.regularExpression, .caseInsensitive]
        )

        // Blockquotes (> at start of line)
        result = result.replacingOccurrences(
            of: #"(?m)^>\s?"#, with: "", options: .regularExpression
        )

        // Headings (# at start of line)
        result = result.replacingOccurrences(
            of: #"(?m)^#{1,6}\s+"#, with: "", options: .regularExpression
        )

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
