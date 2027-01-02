import Foundation
import SwiftUI

/// 传言消息与通知正文的 Markdown 渲染。
///
/// 通知收件箱与传言原生页共用：行内语法（粗体、斜体、删除线、行内代码、链接）交给
/// Foundation 的 `AttributedString`；标题、列表、引用、代码块与分隔线按行拆分后用
/// SwiftUI 排版，避免块级 Markdown 在 `Text` 里退化成带标记的纯文本。
struct MarkdownText: View {

    enum Style {
        /// 通知行内的紧凑预览：单一文本视图，整段仍受外层 `lineLimit` 约束。
        case compact
        /// 消息正文：完整的块级排版。
        case full
    }

    let source: String
    var style: Style = .full

    var body: some View {
        switch style {
        case .compact:
            Text(Self.compactAttributed(source))
                .fixedSize(horizontal: false, vertical: true)
        case .full:
            MarkdownBlocksView(source: source)
        }
    }

    /// 传给 `Text` 的行内 Markdown。保留换行与空白，不做块级重排。
    nonisolated static func inlineAttributed(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    }

    /// 系统通知正文只接受纯文本：解析 Markdown 后取出可读内容，去掉 `**`、链接地址等标记。
    nonisolated static func plainText(from source: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        let parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        return String(parsed.characters)
    }

    /// 紧凑预览：把块级标记降成可读的线性文本（列表转圆点、去掉标题与围栏标记），
    /// 再交给行内解析，整段只占一个 `Text`，行数上限仍然生效。
    private static func compactAttributed(_ source: String) -> AttributedString {
        var lines: [String] = []
        var fence: String?
        for rawLine in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let currentFence = fence {
                if trimmed.hasPrefix(currentFence) {
                    fence = nil
                } else {
                    lines.append(trimmed)
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                continue
            }
            if trimmed.isEmpty {
                if let last = lines.last, !last.isEmpty { lines.append("") }
                continue
            }
            if markdownIsRule(trimmed) {
                lines.append("——")
            } else if let heading = markdownHeading(trimmed) {
                lines.append(heading.text)
            } else if let item = markdownListItem(trimmed) {
                lines.append("\(item.marker) \(item.text)")
            } else if trimmed.hasPrefix(">") {
                var quote = trimmed.dropFirst()
                if quote.hasPrefix(" ") { quote = quote.dropFirst() }
                lines.append(String(quote))
            } else {
                lines.append(rawLine)
            }
        }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return inlineAttributed(joined)
    }
}

// MARK: - 块级排版

private enum MarkdownBlock {
    case paragraph(String)
    case heading(level: Int, text: String)
    case listItem(marker: String, text: String)
    case quote(String)
    case code(String)
    case rule
}

private enum MarkdownBlockParser {

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String] = []
        var fence: String?
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraph.removeAll()
            if !text.isEmpty { blocks.append(.paragraph(text)) }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let currentFence = fence {
                if trimmed.hasPrefix(currentFence) {
                    blocks.append(.code(code.joined(separator: "\n")))
                    code.removeAll()
                    fence = nil
                } else {
                    code.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                fence = String(trimmed.prefix(3))
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if markdownIsRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                continue
            }
            if let heading = markdownHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                continue
            }
            if let item = markdownListItem(trimmed) {
                flushParagraph()
                blocks.append(.listItem(marker: item.marker, text: item.text))
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote = trimmed.dropFirst()
                if quote.hasPrefix(" ") { quote = quote.dropFirst() }
                blocks.append(.quote(String(quote)))
                continue
            }
            paragraph.append(line)
        }
        if fence != nil, !code.isEmpty {
            blocks.append(.code(code.joined(separator: "\n")))
        }
        flushParagraph()
        return blocks
    }
}

private struct MarkdownBlocksView: View {

    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(MarkdownBlockParser.parse(source).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(MarkdownText.inlineAttributed(text))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(MarkdownText.inlineAttributed(text))
                .fontWeight(level <= 2 ? .bold : .semibold)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .foregroundStyle(.secondary)
                Text(MarkdownText.inlineAttributed(text))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .quote(let text):
            Text(MarkdownText.inlineAttributed(text))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.35))
                        .frame(width: 3)
                }
        case .code(let text):
            Text(text)
                .zmFont(.caption, design: .monospaced)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .rule:
            Divider()
        }
    }
}

// MARK: - 行解析

private func markdownHeading(_ line: String) -> (level: Int, text: String)? {
    let hashes = line.prefix(while: { $0 == "#" }).count
    guard (1...6).contains(hashes) else { return nil }
    let rest = line.dropFirst(hashes)
    guard rest.first == " " else { return nil }
    return (hashes, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
}

private func markdownListItem(_ line: String) -> (marker: String, text: String)? {
    for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
        return ("•", String(line.dropFirst(marker.count)))
    }
    let digits = line.prefix(while: { $0.isNumber })
    guard !digits.isEmpty else { return nil }
    let rest = line.dropFirst(digits.count)
    guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
    return ("\(digits).", String(rest.dropFirst(2)))
}

private func markdownIsRule(_ line: String) -> Bool {
    let compact = line.filter { !$0.isWhitespace }
    guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else {
        return false
    }
    return compact.allSatisfy { $0 == first }
}
