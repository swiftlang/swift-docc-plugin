// This source file is part of the Swift.org open source project
//
// Copyright (c) 2022 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation

extension StringProtocol {
    var isEmptyOrWhiteSpace: Bool {
        return self.isEmpty || self.allSatisfy { $0.isWhitespace }
    }
}

extension Array where Element == Substring {
    /// Returns a re-indented string with the most indentation removed
    /// without changing the relative indentation between lines. This is
    /// useful for re-indenting some inner part of a block of nested code.
    mutating func trimExtraIndentation() {
        var lines = self
        
        lines = Array(lines
                        .drop(while: { $0.isEmptyOrWhiteSpace })
                        .reversed()
                        .drop(while: { $0.isEmptyOrWhiteSpace })
                        .reversed())

        let minimumIndentation = lines.map {
            guard !$0.isEmpty else {
                return Int.max
            }
            return $0.prefix { $0 == " " }.count
        }.min() ?? 0

        guard minimumIndentation > 0 else {
            return
        }

        self = lines.map { $0.dropFirst(minimumIndentation) }
    }
    
    mutating func trimEmptyOrWhitespaceLines() {
        while let last = last , last.isEmptyOrWhiteSpace {
            removeLast()
        }
        self = Array(drop { $0.isEmptyOrWhiteSpace })
    }
}

extension Substring {
    // If the substring starts with `prefix`, remove it and return `true`, otherwise return `false`.
    mutating func trimExpectedPrefix<S: StringProtocol>(_ prefix: S, considerCase: Bool = true) -> Bool {
        if considerCase {
            guard starts(with: prefix) else {
                return false
            }
            removeFirst(prefix.count)
        } else {
            let lowercasePrefix = prefix.lowercased()
            guard lowercased().starts(with: lowercasePrefix) else {
                return false
            }
            removeFirst(lowercasePrefix.count)
        }

        return true
    }
}

/// Extracts a ``Snippet`` structure from source code
struct SnippetParser {
    var source: String
    var commentStyles: [CommentStyle]
    var explanationLines = [Substring]()
    var presentationLines = [Substring]()
    var slices = [String: Range<Int>]()
    var currentSlice: (identifier: String, startLine: Int)? = nil
    var warnings = [SnippetWarning]()
    private var isVisible = true
    
    mutating func startNewSlice(identifier: String, from lineNumber: Int) {
        if currentSlice != nil {
            endSlice()
        }
        currentSlice = (identifier, lineNumber)
    }
    
    mutating func endSlice() {
        guard let currentSlice = currentSlice else {
            return
        }
        guard currentSlice.startLine < presentationLines.count else {
            self.currentSlice = nil
            return
        }
        slices[currentSlice.identifier] = currentSlice.startLine..<presentationLines.count
        self.currentSlice = nil
    }

    /// Apply a parsed snippet marker result (hide/show/slice/end)
    private mutating func applyMarkerResult(_ result: LineParseResult, lineNumber: inout Int) {
        switch result {
        case let .visibilityChange(isVisible):
            self.isVisible = isVisible
        case let .startSlice(identifier: identifier):
            if self.isVisible {
                startNewSlice(identifier: identifier, from: lineNumber)
            }
        case .endSlice:
            endSlice()
        case .presentationLine:
            break
        }
    }

    /// Append lines as presentation content, respecting visibility and leading-blank-line rules
    private mutating func appendPresentationLines(_ lines: [Substring], lineNumber: inout Int) {
        for line in lines {
            if isVisible &&
                !(presentationLines.isEmpty && line.isEmptyOrWhiteSpace) {
                presentationLines.append(line)
                lineNumber += 1
            }
        }
    }
    
    mutating func extractExplanation(from lines: inout ArraySlice<Substring>) {
        var explanationLines = [Substring]()
        for var line in lines {
            guard !line.isEmptyOrWhiteSpace,
                  SnippetParser.tryParseSnippetMarker(from: line, commentStyles: commentStyles) == nil else {
                break
            }
            guard SnippetParser.tryParseCommentMarkerPrefix(from: &line, commentStyles: commentStyles) else {
                break
            }
            explanationLines.append(line)
        }
        
        // Indentation to be removed from subsequent lines is measured
        // from the first comment line with content.
        let measuredIndentationFromFirstLineWithContent = explanationLines.first {
            !$0.isEmptyOrWhiteSpace
        }?.prefix { $0.isWhitespace }.count ?? 0
        explanationLines = explanationLines.map {
            let whitespaceAmountOnThisLine = $0.prefix { $0.isWhitespace }.count
            return $0.dropFirst(min(whitespaceAmountOnThisLine, measuredIndentationFromFirstLineWithContent))
        }
        lines.removeFirst(explanationLines.count)
        explanationLines.trimEmptyOrWhitespaceLines()
        self.explanationLines = explanationLines
    }
    
    /// State for tracking a multiline block comment that might be a snippet marker
    private struct PendingBlockComment {
        var style: CommentStyle
        var startIndex: Int           // source line index where the prefix appeared
        var accumulatedContent: String // text after prefix, accumulated across lines
        var accumulatedLines: [Substring] // raw lines consumed so far
        var nestingDepth: Int = 1
        var supportsNesting: Bool = false

        /// Result of feeding a line into the pending block comment
        enum AccumulateResult {
            /// The block comment is still open, keep accumulating
            case accumulating
            /// The block comment closed and was a valid snippet marker
            case snippetMarker(LineParseResult)
            /// The block comment closed but was not a valid snippet marker;
            /// the accumulated lines should be treated as presentation content,
            /// and `trailing` holds any remaining text on the closing line after the suffix.
            case notAMarker([Substring], trailing: Substring)
        }

        /// Feed a new line into this pending block comment
        ///
        /// Returns how the caller should proceed: keep accumulating,
        /// apply a snippet marker, or emit the accumulated lines as content
        mutating func accumulateBlockComment(line: Substring) -> AccumulateResult {
            guard case .blockComment(let prefix, let suffix) = style else {
                fatalError("PendingBlockComment must have a blockComment style")
            }
            accumulatedLines.append(line)

            guard let suffixRange = findClosingRange(
                in: line,
                prefix: prefix,
                suffix: suffix
            ) else {
                // No matching closing suffix yet - keep accumulating
                accumulatedContent += " " + line
                return .accumulating
            }

            // Found matching closing suffix - extract content before it
            let contentBeforeSuffix = line[line.startIndex..<suffixRange.lowerBound]
            accumulatedContent += " " + contentBeforeSuffix

            // Try to parse the accumulated content as a snippet marker
            if let result = SnippetParser.tryParseAccumulatedBlockComment(
                content: accumulatedContent,
                style: style
            ) {
                return .snippetMarker(result)
            }
            let trailing = line[suffixRange.upperBound...]
            return .notAMarker(accumulatedLines, trailing: trailing)
        }

        private mutating func findClosingRange(
            in line: Substring,
            prefix: String,
            suffix: String
        ) -> Range<Substring.Index>? {
            guard supportsNesting else {
                guard let range = line.range(of: suffix) else {
                    return nil
                }
                nestingDepth = 0
                return range
            }

            var index = line.startIndex
            while index < line.endIndex {
                if let next = SnippetParser.matchPrefix(prefix, in: line, at: index) {
                    nestingDepth += 1
                    index = next
                } else if let next = SnippetParser.matchPrefix(suffix, in: line, at: index) {
                    nestingDepth -= 1
                    if nestingDepth == 0 {
                        return index..<next
                    }
                    index = next
                } else {
                    index = line.index(after: index)
                }
            }
            return nil
        }
    }

    /// Tracks open multiline string literals, interpolations, and mid-line block comments
    /// across lines so snippet markers inside multiline strings are treated as literal content.
    private struct LexicalState {
        private struct TripleDoubleQuoteConfig {
            let allowsBackslashEscapes: Bool
            let allowsExtendedDelimiters: Bool
            let requiresNewlineAfterOpening: Bool
            let allowsExtraQuotes: Bool
            let allowsTrailingQuotesBeforeClose: Bool
            let supportsDollarBraceInterpolation: Bool
        }

        private struct TripleSingleQuoteConfig {
            let allowsBackslashEscapes: Bool
            let allowsTrailingQuotesBeforeClose: Bool
        }

        private struct BacktickConfig {
            let allowsBackslashEscapes: Bool
            let supportsDollarBraceInterpolation: Bool
        }

        private enum ActiveMultilineString {
            case tripleDoubleQuote(
                quoteCount: Int,
                hashCount: Int,
                allowsBackslashEscapes: Bool,
                allowsTrailingQuotesBeforeClose: Bool,
                supportsSwiftInterpolation: Bool,
                supportsDollarBraceInterpolation: Bool
            )
            case tripleSingleQuote(
                allowsBackslashEscapes: Bool,
                allowsTrailingQuotesBeforeClose: Bool
            )
            case backtick(
                allowsBackslashEscapes: Bool,
                supportsDollarBraceInterpolation: Bool
            )
            case csharpVerbatim
        }

        private enum Frame {
            case multilineString(ActiveMultilineString)
            case interpolation(open: Character, close: Character, depth: Int)
            case blockComment(prefix: String, suffix: String, depth: Int)
        }

        private let commentStyles: [CommentStyle]
        private let singleQuoteBehavior: SingleQuoteBehavior
        private let supportsNestedBlockComments: Bool
        private let tripleDoubleQuoteConfig: TripleDoubleQuoteConfig?
        private let tripleSingleQuoteConfig: TripleSingleQuoteConfig?
        private let backtickConfig: BacktickConfig?
        private let supportsCSharpVerbatim: Bool

        private var frames: [Frame] = []

        var isEnabled: Bool {
            tripleDoubleQuoteConfig != nil ||
            tripleSingleQuoteConfig != nil ||
            backtickConfig != nil ||
            supportsCSharpVerbatim
        }

        var isInsideMultilineString: Bool {
            frames.contains { frame in
                if case .multilineString = frame {
                    return true
                }
                return false
            }
        }

        var isInsideBlockComment: Bool {
            guard !isInsideMultilineString else { return false }
            if case .blockComment = frames.last {
                return true
            }
            return false
        }

        init(commentStyles: [CommentStyle], language: SnippetLanguage?) {
            self.commentStyles = commentStyles
            self.singleQuoteBehavior = language?.singleQuoteBehavior ?? .none
            self.supportsNestedBlockComments = language?.supportsNestedBlockComments ?? false

            var tripleDouble: TripleDoubleQuoteConfig? = nil
            var tripleSingle: TripleSingleQuoteConfig? = nil
            var backtick: BacktickConfig? = nil
            var csharpVerbatim = false

            for style in language?.multilineStringStyles ?? [] {
                switch style {
                case let .tripleDoubleQuote(
                    allowsBackslashEscapes,
                    allowsExtendedDelimiters,
                    requiresNewlineAfterOpening,
                    allowsExtraQuotes,
                    allowsTrailingQuotesBeforeClose,
                    supportsDollarBraceInterpolation
                ):
                    tripleDouble = TripleDoubleQuoteConfig(
                        allowsBackslashEscapes: allowsBackslashEscapes,
                        allowsExtendedDelimiters: allowsExtendedDelimiters,
                        requiresNewlineAfterOpening: requiresNewlineAfterOpening,
                        allowsExtraQuotes: allowsExtraQuotes,
                        allowsTrailingQuotesBeforeClose: allowsTrailingQuotesBeforeClose,
                        supportsDollarBraceInterpolation: supportsDollarBraceInterpolation
                    )
                case let .tripleSingleQuote(allowsBackslashEscapes, allowsTrailingQuotesBeforeClose):
                    tripleSingle = TripleSingleQuoteConfig(
                        allowsBackslashEscapes: allowsBackslashEscapes,
                        allowsTrailingQuotesBeforeClose: allowsTrailingQuotesBeforeClose
                    )
                case let .backtick(allowsBackslashEscapes, supportsDollarBraceInterpolation):
                    backtick = BacktickConfig(
                        allowsBackslashEscapes: allowsBackslashEscapes,
                        supportsDollarBraceInterpolation: supportsDollarBraceInterpolation
                    )
                case .csharpVerbatim:
                    csharpVerbatim = true
                }
            }

            self.tripleDoubleQuoteConfig = tripleDouble
            self.tripleSingleQuoteConfig = tripleSingle
            self.backtickConfig = backtick
            self.supportsCSharpVerbatim = csharpVerbatim
        }

        mutating func scan(line: Substring) {
            guard isEnabled else { return }
            var index = line.startIndex
            while index < line.endIndex {
                switch frames.last {
                case .multilineString(let active):
                    scanInsideMultilineString(active, in: line, index: &index)

                case .blockComment(let prefix, let suffix, var depth):
                    if supportsNestedBlockComments,
                       let next = SnippetParser.matchPrefix(prefix, in: line, at: index) {
                        depth += 1
                        frames[frames.count - 1] = .blockComment(prefix: prefix, suffix: suffix, depth: depth)
                        index = next
                    } else if let next = SnippetParser.matchPrefix(suffix, in: line, at: index) {
                        depth -= 1
                        if depth == 0 {
                            frames.removeLast()
                        } else {
                            frames[frames.count - 1] = .blockComment(prefix: prefix, suffix: suffix, depth: depth)
                        }
                        index = next
                    } else {
                        index = line.index(after: index)
                    }

                case .interpolation(let open, let close, var depth):
                    let character = line[index]
                    if character == open {
                        depth += 1
                        frames[frames.count - 1] = .interpolation(open: open, close: close, depth: depth)
                        index = line.index(after: index)
                    } else if character == close {
                        depth -= 1
                        if depth == 0 {
                            frames.removeLast()
                        } else {
                            frames[frames.count - 1] = .interpolation(open: open, close: close, depth: depth)
                        }
                        index = line.index(after: index)
                    } else if scanCodeToken(in: line, index: &index) {
                        return
                    }

                case nil:
                    if scanCodeToken(in: line, index: &index) {
                        return
                    }
                }
            }
        }

        /// Scans a single token in normal code mode (top-level or inside interpolation).
        /// Returns `true` if a line comment was encountered and the rest of the line should be skipped.
        private mutating func scanCodeToken(in line: Substring, index: inout Substring.Index) -> Bool {
            // Skip line comments and enter block comments.
            for style in commentStyles {
                switch style {
                case .lineComment(let prefix):
                    if SnippetParser.matchPrefix(prefix, in: line, at: index) != nil {
                        return true
                    }
                case .blockComment(let prefix, let suffix):
                    if let next = SnippetParser.matchPrefix(prefix, in: line, at: index) {
                        frames.append(.blockComment(prefix: prefix, suffix: suffix, depth: 1))
                        index = next
                        return false
                    }
                }
            }

            let character = line[index]

            // Swift extended string delimiters: `#"""` (multiline) or `#"..."#` (single-line).
            if character == "#", let config = tripleDoubleQuoteConfig, config.allowsExtendedDelimiters {
                let (hashCount, cursor) = countRepeated("#", in: line, from: index)
                if cursor < line.endIndex && line[cursor] == "\"" {
                    if let afterThreeQuotes = matchRepeated("\"", count: 3, in: line, at: cursor),
                       !config.requiresNewlineAfterOpening || isOnlyHorizontalWhitespace(line[afterThreeQuotes...]) {
                        frames.append(.multilineString(.tripleDoubleQuote(
                            quoteCount: 3,
                            hashCount: hashCount,
                            allowsBackslashEscapes: config.allowsBackslashEscapes,
                            allowsTrailingQuotesBeforeClose: config.allowsTrailingQuotesBeforeClose,
                            supportsSwiftInterpolation: true,
                            supportsDollarBraceInterpolation: false
                        )))
                        index = afterThreeQuotes
                        return false
                    }
                    index = line.index(after: cursor)
                    scanSingleLineDoubleQuotedString(
                        in: line,
                        index: &index,
                        hashCount: hashCount,
                        allowsSwiftInterpolation: true
                    )
                    return false
                }
                index = cursor
                return false
            }

            // C# verbatim string literals: `@"..."` and `@$"..."` (`$@"..."` reaches `@"` after skipping `$`).
            if character == "@", supportsCSharpVerbatim {
                var cursor = line.index(after: index)
                if cursor < line.endIndex && line[cursor] == "$" {
                    cursor = line.index(after: cursor)
                }
                if cursor < line.endIndex && line[cursor] == "\"" {
                    frames.append(.multilineString(.csharpVerbatim))
                    index = line.index(after: cursor)
                    return false
                }
            }

            // Double-quoted strings (multiline `"""` or single-line `"..."`).
            if character == "\"" {
                if let config = tripleDoubleQuoteConfig {
                    let maxCount = config.allowsExtraQuotes ? nil : 3
                    let (quoteCount, cursor) = countRepeated("\"", in: line, from: index, maxCount: maxCount)
                    if quoteCount >= 3,
                       !config.requiresNewlineAfterOpening || isOnlyHorizontalWhitespace(line[cursor...]) {
                        frames.append(.multilineString(.tripleDoubleQuote(
                            quoteCount: quoteCount,
                            hashCount: 0,
                            allowsBackslashEscapes: config.allowsBackslashEscapes,
                            allowsTrailingQuotesBeforeClose: config.allowsTrailingQuotesBeforeClose,
                            supportsSwiftInterpolation: config.allowsExtendedDelimiters,
                            supportsDollarBraceInterpolation: config.supportsDollarBraceInterpolation
                        )))
                        index = cursor
                        return false
                    }
                }
                index = line.index(after: index)
                let allowsSwiftInterpolation = tripleDoubleQuoteConfig?.allowsExtendedDelimiters ?? false
                scanSingleLineDoubleQuotedString(
                    in: line,
                    index: &index,
                    hashCount: 0,
                    allowsSwiftInterpolation: allowsSwiftInterpolation
                )
                return false
            }

            // Single-quoted strings (multiline `'''` or single-line `'...'`).
            if character == "'" {
                if let config = tripleSingleQuoteConfig,
                   let afterThreeQuotes = matchRepeated("'", count: 3, in: line, at: index) {
                    frames.append(.multilineString(.tripleSingleQuote(
                        allowsBackslashEscapes: config.allowsBackslashEscapes,
                        allowsTrailingQuotesBeforeClose: config.allowsTrailingQuotesBeforeClose
                    )))
                    index = afterThreeQuotes
                    return false
                }
                if singleQuoteBehavior != .none {
                    let afterQuote = line.index(after: index)
                    if let closingEnd = findSingleLineSingleQuotedStringEnd(
                        in: line,
                        from: afterQuote,
                        allowsBackslashEscapes: singleQuoteBehavior == .escaped
                    ) {
                        index = closingEnd
                        return false
                    }
                    // No closing `'` on this line (e.g., apostrophe in JSX text or Scala symbol literal).
                    index = afterQuote
                    return false
                }
            }

            // Backtick-delimited multiline strings (JS/TS template literals, Go raw strings).
            if character == "`", let config = backtickConfig {
                frames.append(.multilineString(.backtick(
                    allowsBackslashEscapes: config.allowsBackslashEscapes,
                    supportsDollarBraceInterpolation: config.supportsDollarBraceInterpolation
                )))
                index = line.index(after: index)
                return false
            }

            index = line.index(after: index)
            return false
        }

        private mutating func scanInsideMultilineString(
            _ active: ActiveMultilineString,
            in line: Substring,
            index: inout Substring.Index
        ) {
            switch active {
            case let .tripleDoubleQuote(
                quoteCount,
                hashCount,
                allowsBackslashEscapes,
                allowsTrailingQuotesBeforeClose,
                supportsSwiftInterpolation,
                supportsDollarBraceInterpolation
            ):
                if allowsBackslashEscapes && line[index] == "\\" {
                    let afterBackslash = line.index(after: index)
                    if let afterHashes = matchRepeated("#", count: hashCount, in: line, at: afterBackslash) {
                        if supportsSwiftInterpolation,
                           afterHashes < line.endIndex,
                           line[afterHashes] == "(" {
                            frames.append(.interpolation(open: "(", close: ")", depth: 1))
                            index = line.index(after: afterHashes)
                            return
                        }
                        index = afterHashes < line.endIndex ? line.index(after: afterHashes) : afterHashes
                        return
                    }
                    index = afterBackslash
                    return
                }
                if supportsDollarBraceInterpolation,
                   let next = SnippetParser.matchPrefix("${", in: line, at: index) {
                    frames.append(.interpolation(open: "{", close: "}", depth: 1))
                    index = next
                    return
                }
                if line[index] == "\"" {
                    if allowsTrailingQuotesBeforeClose && hashCount == 0 {
                        let (runCount, afterRun) = countRepeated("\"", in: line, from: index)
                        if runCount >= quoteCount {
                            frames.removeLast()
                            index = afterRun
                            return
                        }
                        index = afterRun
                        return
                    }
                    if let afterQuotes = matchRepeated("\"", count: quoteCount, in: line, at: index),
                       let afterHashes = matchRepeated("#", count: hashCount, in: line, at: afterQuotes) {
                        frames.removeLast()
                        index = afterHashes
                        return
                    }
                }
                index = line.index(after: index)

            case let .tripleSingleQuote(allowsBackslashEscapes, allowsTrailingQuotesBeforeClose):
                if allowsBackslashEscapes && line[index] == "\\" {
                    index = advancePastEscape(in: line, from: index)
                    return
                }
                if line[index] == "'" {
                    if allowsTrailingQuotesBeforeClose {
                        let (runCount, afterRun) = countRepeated("'", in: line, from: index)
                        if runCount >= 3 {
                            frames.removeLast()
                            index = afterRun
                            return
                        }
                        index = afterRun
                        return
                    }
                    if let afterQuotes = matchRepeated("'", count: 3, in: line, at: index) {
                        frames.removeLast()
                        index = afterQuotes
                        return
                    }
                }
                index = line.index(after: index)

            case let .backtick(allowsBackslashEscapes, supportsDollarBraceInterpolation):
                if allowsBackslashEscapes && line[index] == "\\" {
                    index = advancePastEscape(in: line, from: index)
                    return
                }
                if supportsDollarBraceInterpolation,
                   let next = SnippetParser.matchPrefix("${", in: line, at: index) {
                    frames.append(.interpolation(open: "{", close: "}", depth: 1))
                    index = next
                    return
                }
                if line[index] == "`" {
                    frames.removeLast()
                }
                index = line.index(after: index)

            case .csharpVerbatim:
                if line[index] == "\"" {
                    let next = line.index(after: index)
                    if next < line.endIndex && line[next] == "\"" {
                        index = line.index(after: next)
                    } else {
                        frames.removeLast()
                        index = next
                    }
                    return
                }
                index = line.index(after: index)
            }
        }

        private func scanSingleLineDoubleQuotedString(
            in line: Substring,
            index: inout Substring.Index,
            hashCount: Int,
            allowsSwiftInterpolation: Bool
        ) {
            while index < line.endIndex {
                if line[index] == "\\" {
                    let afterBackslash = line.index(after: index)
                    if let afterHashes = matchRepeated("#", count: hashCount, in: line, at: afterBackslash) {
                        if allowsSwiftInterpolation, afterHashes < line.endIndex, line[afterHashes] == "(" {
                            index = line.index(after: afterHashes)
                            scanSwiftSingleLineInterpolation(in: line, index: &index)
                            continue
                        }
                        index = afterHashes < line.endIndex ? line.index(after: afterHashes) : afterHashes
                    } else {
                        index = afterBackslash
                    }
                    continue
                }
                if line[index] == "\"" {
                    let afterQuote = line.index(after: index)
                    if let afterHashes = matchRepeated("#", count: hashCount, in: line, at: afterQuote) {
                        index = afterHashes
                        return
                    }
                }
                index = line.index(after: index)
            }
        }

        private func scanSwiftSingleLineInterpolation(in line: Substring, index: inout Substring.Index) {
            var parenDepth = 1
            while index < line.endIndex && parenDepth > 0 {
                let character = line[index]
                if character == "(" {
                    parenDepth += 1
                    index = line.index(after: index)
                } else if character == ")" {
                    parenDepth -= 1
                    index = line.index(after: index)
                } else if character == "#" {
                    let (hashCount, cursor) = countRepeated("#", in: line, from: index)
                    if cursor < line.endIndex && line[cursor] == "\"" {
                        index = line.index(after: cursor)
                        scanSingleLineDoubleQuotedString(
                            in: line,
                            index: &index,
                            hashCount: hashCount,
                            allowsSwiftInterpolation: true
                        )
                    } else {
                        index = cursor
                    }
                } else if character == "\"" {
                    index = line.index(after: index)
                    scanSingleLineDoubleQuotedString(
                        in: line,
                        index: &index,
                        hashCount: 0,
                        allowsSwiftInterpolation: true
                    )
                } else if let next = SnippetParser.matchPrefix("/*", in: line, at: index) {
                    var commentDepth = 1
                    index = next
                    while index < line.endIndex && commentDepth > 0 {
                        if let nested = SnippetParser.matchPrefix("/*", in: line, at: index) {
                            commentDepth += 1
                            index = nested
                        } else if let closed = SnippetParser.matchPrefix("*/", in: line, at: index) {
                            commentDepth -= 1
                            index = closed
                        } else {
                            index = line.index(after: index)
                        }
                    }
                } else if SnippetParser.matchPrefix("//", in: line, at: index) != nil {
                    index = line.endIndex
                    return
                } else {
                    index = line.index(after: index)
                }
            }
        }

        /// Returns the index immediately after a matching closing `'` on the same line,
        /// or `nil` if no closing `'` exists on this line.
        private func findSingleLineSingleQuotedStringEnd(
            in line: Substring,
            from start: Substring.Index,
            allowsBackslashEscapes: Bool
        ) -> Substring.Index? {
            var index = start
            while index < line.endIndex {
                if allowsBackslashEscapes && line[index] == "\\" {
                    index = advancePastEscape(in: line, from: index)
                    continue
                }
                if line[index] == "'" {
                    return line.index(after: index)
                }
                index = line.index(after: index)
            }
            return nil
        }

        private func advancePastEscape(
            in line: Substring,
            from index: Substring.Index
        ) -> Substring.Index {
            let afterBackslash = line.index(after: index)
            return afterBackslash < line.endIndex ? line.index(after: afterBackslash) : afterBackslash
        }

        private func countRepeated(
            _ character: Character,
            in line: Substring,
            from start: Substring.Index,
            maxCount: Int? = nil
        ) -> (count: Int, endIndex: Substring.Index) {
            var count = 0
            var cursor = start
            while cursor < line.endIndex && line[cursor] == character {
                count += 1
                cursor = line.index(after: cursor)
                if let maxCount = maxCount, count == maxCount {
                    break
                }
            }
            return (count, cursor)
        }

        private func matchRepeated(
            _ character: Character,
            count: Int,
            in line: Substring,
            at index: Substring.Index
        ) -> Substring.Index? {
            var cursor = index
            for _ in 0..<count {
                guard cursor < line.endIndex && line[cursor] == character else {
                    return nil
                }
                cursor = line.index(after: cursor)
            }
            return cursor
        }

        private func isOnlyHorizontalWhitespace(_ substring: Substring) -> Bool {
            substring.allSatisfy { $0 == " " || $0 == "\t" }
        }
    }

    init(
        source: String,
        commentStyles: [CommentStyle],
        language: SnippetLanguage? = nil,
        sourceFile: String
    ) {
        self.source = source
        self.commentStyles = commentStyles
        let supportsNestedBlockComments = language?.supportsNestedBlockComments ?? false
        var lines = source.split(separator: "\n", omittingEmptySubsequences: false)[...]
            .drop { $0.isEmptyOrWhiteSpace }

        extractExplanation(from: &lines)

        var lineNumber = 0
        var pendingBlockComment: PendingBlockComment? = nil
        var lexicalState = LexicalState(commentStyles: commentStyles, language: language)

        for index in lines.indices {
            let line = lines[index]
            let sourceLineNumber = index + 1 // 1-based

            // Lines inside a multiline string literal are always treated as literal
            // presentation content, never as snippet markers or block comments.
            if lexicalState.isInsideMultilineString {
                appendPresentationLines([line], lineNumber: &lineNumber)
                lexicalState.scan(line: line)
                continue
            }

            // If we're accumulating a multiline block comment, feed this line in.
            if var pending = pendingBlockComment {
                switch pending.accumulateBlockComment(line: line) {
                case .accumulating:
                    pendingBlockComment = pending
                case .snippetMarker(let result):
                    applyMarkerResult(result, lineNumber: &lineNumber)
                    pendingBlockComment = nil
                case .notAMarker(let lines, let trailing):
                    appendPresentationLines(lines, lineNumber: &lineNumber)
                    pendingBlockComment = nil
                    if !trailing.isEmpty {
                        lexicalState.scan(line: trailing)
                    }
                }
                continue
            }

            // Lines inside a mid-line block comment (e.g. `let x = 1 /* ...`) cannot
            // contain standalone snippet markers or open multiline string literals.
            if lexicalState.isInsideBlockComment {
                appendPresentationLines([line], lineNumber: &lineNumber)
                lexicalState.scan(line: line)
                continue
            }

            let result = SnippetParser.parseContent(from: line, commentStyles: commentStyles)
            switch result {
            case let .visibilityChange(isVisible):
                self.isVisible = isVisible
            case let .startSlice(identifier: identifier):
                if isVisible {
                    startNewSlice(identifier: identifier, from: lineNumber)
                }
            case .endSlice:
                endSlice()
            case .presentationLine:
                // Check if this line starts a multiline block comment
                if let pending = SnippetParser.tryStartMultilineBlockComment(
                    from: line,
                    at: index,
                    commentStyles: commentStyles,
                    supportsNestedBlockComments: supportsNestedBlockComments
                ) {
                    pendingBlockComment = pending
                } else {
                    appendPresentationLines([line], lineNumber: &lineNumber)
                    lexicalState.scan(line: line)
                }
            }

            // Warn about content after a block comment snippet marker that would be silently dropped
            if case .presentationLine = result {} else {
                if let trailing = SnippetParser.trailingContentAfterBlockCommentMarker(
                    in: line, commentStyles: commentStyles
                ) {
                    warnings.append(SnippetWarning(
                        file: sourceFile,
                        line: sourceLineNumber,
                        warning: "content after block comment snippet marker will be ignored",
                        text: String(trailing)
                    ))
                }
            }
        }

        // If we ended with an unclosed block comment, emit the accumulated lines as presentation
        if let pending = pendingBlockComment {
            appendPresentationLines(pending.accumulatedLines, lineNumber: &lineNumber)
        }
        
        endSlice()
        slices = slices.mapValues {
            // Trim leading and trailing blank lines from slice ranges.
            var lowerBound = $0.lowerBound
            var upperBound = $0.upperBound
            while lowerBound < upperBound && presentationLines[lowerBound].isEmptyOrWhiteSpace {
                lowerBound += 1
            }
            while lowerBound < upperBound && presentationLines[upperBound - 1].isEmptyOrWhiteSpace {
                upperBound -= 1
            }
            return lowerBound..<upperBound
        }
        
        presentationLines.trimExtraIndentation()
        // Trim only trailing empty lines so as not to invalidate slice line ranges.
        while let last = presentationLines.last, last.isEmptyOrWhiteSpace {
            presentationLines.removeLast()
        }
    }
}

// MARK: Parsing Functions
extension SnippetParser {
    enum LineParseResult: Equatable {
        case visibilityChange(isVisible: Bool)
        case startSlice(identifier: String)
        case endSlice
        case presentationLine
    }
    
    static func tryParseSnippetMarker(
        from line: Substring,
        commentStyle: CommentStyle
    ) -> LineParseResult? {
        var line = line
        guard SnippetParser.tryParseCommentMarkerPrefix(from: &line, commentStyle: commentStyle) else {
            return nil
        }
        
        line = line.drop { $0.isWhitespace }
            
        guard line.trimExpectedPrefix("snippet.", considerCase: false) else {
            return nil
        }

        if line.trimExpectedPrefix("show", considerCase: false) {
            return .visibilityChange(isVisible: true)
        } else if line.trimExpectedPrefix("hide", considerCase: false) {
            return .visibilityChange(isVisible: false)
        } else if line.trimExpectedPrefix("end", considerCase: false) {
            return .endSlice
        } else {
            let identifier = String(line.prefix(while: { !$0.isWhitespace }))
            guard CharacterSet(charactersIn: identifier).isSubset(of: CharacterSet.urlPathAllowed) else {
                // TODO: Collect an error message.
                return nil
            }
            return .startSlice(identifier: identifier)
        }
    }
    
    static func tryParseCommentMarkerPrefix(
        from line: inout Substring,
        commentStyle: CommentStyle
    ) -> Bool {
        var trimmed = line.drop { $0.isWhitespace }
        switch commentStyle {
        case .lineComment(let prefix):
            guard trimmed.trimExpectedPrefix(prefix) else { return false }
        case .blockComment(let prefix, let suffix):
            guard trimmed.trimExpectedPrefix(prefix) else { return false }
            if let closingRange = trimmed.range(of: suffix, options: .backwards) {
                trimmed = trimmed[..<closingRange.lowerBound]
                // Note: This trims trailing whitespace inside the block comment,
                // which is correct for snippet markers (e.g. `/* snippet.hide */`).
                // If there were code after the suffix (e.g. `/* snippet.hide */ code`),
                // the trailing whitespace trimmed here would be the wrong whitespace,
                // but that's not a realistic scenario for snippet markers
                while trimmed.last?.isWhitespace == true {
                    trimmed = trimmed.dropLast()
                }
            }
        }
        line = trimmed
        return true
    }
    
    static func parseContent(
        from line: Substring,
        commentStyle: CommentStyle
    ) -> LineParseResult {
        if let marker = tryParseSnippetMarker(from: line, commentStyle: commentStyle) {
            return marker
        }
        return .presentationLine
    }

    // ==== -----------------------------------------------------------------------
    // MARK: Multi-style overloads

    static func tryParseSnippetMarker(
        from line: Substring,
        commentStyles: [CommentStyle]
    ) -> LineParseResult? {
        for style in commentStyles {
            if let result = tryParseSnippetMarker(from: line, commentStyle: style) {
                return result
            }
        }
        return nil
    }

    static func tryParseCommentMarkerPrefix(
        from line: inout Substring,
        commentStyles: [CommentStyle]
    ) -> Bool {
        for style in commentStyles {
            var candidate = line
            if tryParseCommentMarkerPrefix(from: &candidate, commentStyle: style) {
                line = candidate
                return true
            }
        }
        return false
    }

    static func parseContent(
        from line: Substring,
        commentStyles: [CommentStyle]
    ) -> LineParseResult {
        if let marker = tryParseSnippetMarker(from: line, commentStyles: commentStyles) {
            return marker
        }
        return .presentationLine
    }

    // ==== -----------------------------------------------------------------------
    // MARK: Multiline block comment support

    /// Matches `prefix` in `line` starting at `index`, returning the index immediately after it.
    private static func matchPrefix(
        _ prefix: String,
        in line: Substring,
        at index: Substring.Index
    ) -> Substring.Index? {
        guard !prefix.isEmpty else {
            return nil
        }
        var cursor = index
        for expected in prefix {
            guard cursor < line.endIndex && line[cursor] == expected else {
                return nil
            }
            cursor = line.index(after: cursor)
        }
        return cursor
    }

    /// Check if a line opens a block comment without closing it on the same line
    ///
    /// Returns a `PendingBlockComment` if this line contains a block comment
    /// prefix (e.g. `<!--`) but no matching suffix, indicating the start of a
    /// multiline block comment that might be a snippet marker
    private static func tryStartMultilineBlockComment(
        from line: Substring,
        at index: Int,
        commentStyles: [CommentStyle],
        supportsNestedBlockComments: Bool
    ) -> PendingBlockComment? {
        for style in commentStyles {
            guard case .blockComment(let prefix, let suffix) = style,
                  !prefix.isEmpty,
                  !suffix.isEmpty else {
                continue
            }
            let trimmed = line.drop { $0.isWhitespace }
            guard let afterPrefix = matchPrefix(prefix, in: trimmed, at: trimmed.startIndex) else {
                continue
            }
            let rest = trimmed[afterPrefix...]
            if supportsNestedBlockComments {
                var depth = 1
                var cursor = rest.startIndex
                while cursor < rest.endIndex {
                    if let next = matchPrefix(prefix, in: rest, at: cursor) {
                        depth += 1
                        cursor = next
                    } else if let next = matchPrefix(suffix, in: rest, at: cursor) {
                        depth -= 1
                        cursor = next
                        if depth == 0 {
                            break
                        }
                    } else {
                        cursor = rest.index(after: cursor)
                    }
                }
                guard depth > 0 else {
                    continue
                }
                return PendingBlockComment(
                    style: style,
                    startIndex: index,
                    accumulatedContent: String(rest),
                    accumulatedLines: [line],
                    nestingDepth: depth,
                    supportsNesting: true
                )
            } else {
                // If the suffix is also present, this is a single-line block comment (already handled)
                guard rest.range(of: suffix) == nil else {
                    continue
                }
                // Started a block comment without closing - begin accumulation
                return PendingBlockComment(
                    style: style,
                    startIndex: index,
                    accumulatedContent: String(rest),
                    accumulatedLines: [line],
                    nestingDepth: 1,
                    supportsNesting: false
                )
            }
        }
        return nil
    }

    /// Try to parse accumulated multiline block comment content as a snippet marker
    ///
    /// The content must contain only whitespace and a valid snippet command
    /// (e.g. `snippet.hide`) - any additional non-whitespace text means this
    /// is a regular comment, not a snippet marker
    private static func tryParseAccumulatedBlockComment(
        content: String,
        style: CommentStyle
    ) -> LineParseResult? {
        guard case .blockComment(let prefix, let suffix) = style else {
            return nil
        }
        // The accumulated content should be only whitespace + one snippet command
        // Verify there's no extra text beyond the snippet marker
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return nil
        }

        // Check that the entire trimmed content is just "snippet.<command>" with no extra words
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard words.count == 1 else {
            // Multiple non-whitespace tokens -> not a pure snippet marker, just a normal comment
            return nil
        }

        // Build a synthetic single-line block comment for parsing
        let synthetic: Substring = Substring("\(prefix) \(trimmed) \(suffix)")
        return tryParseSnippetMarker(from: synthetic, commentStyle: style)
    }

    /// Check if a line has non-whitespace content after a block comment
    /// snippet marker suffix (e.g. `/* snippet.hide */ let x = 1`)
    ///
    /// Returns the trailing content if found, or `nil` if the line is clean
    static func trailingContentAfterBlockCommentMarker(
        in line: Substring,
        commentStyles: [CommentStyle]
    ) -> Substring? {
        for style in commentStyles {
            guard case .blockComment(let prefix, let suffix) = style else {
                continue
            }
            let trimmed = line.drop { $0.isWhitespace }
            guard trimmed.hasPrefix(prefix),
                  let suffixRange = trimmed.range(of: suffix, options: .backwards) else {
                continue
            }
            let afterSuffix = trimmed[suffixRange.upperBound...]
            if !afterSuffix.allSatisfy(\.isWhitespace) {
                return afterSuffix.drop { $0.isWhitespace }
            }
        }
        return nil
    }
}

/// A warning emitted during snippet parsing
public struct SnippetWarning: Sendable {
    /// The source file that triggered the warning
    public var file: String
    /// The 1-based line number in the source file
    public var line: Int
    /// A short description of the issue
    public var warning: String
    /// The source text that caused the warning
    public var text: String

    public var description: String {
        "\(file):\(line): warning: \(warning): \(text)"
    }
}
