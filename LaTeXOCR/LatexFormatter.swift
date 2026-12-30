//
//  LatexFormatter.swift
//  LaTeXOCR
//
//  复制前的 LaTeX 处理：清理模型输出、按设置包裹定界符、转换为 PowerPoint 可用的单行格式。
//  全部是纯函数，便于单元测试。
//

import Foundation

/// 复制 LaTeX 时使用的包裹符号。
enum LatexWrapStyle: String, CaseIterable, Identifiable {
    case plain = "none"
    case dollar
    case doubleDollar
    case paren
    case bracket

    var id: String { rawValue }

    /// 设置界面和提示中显示的名称。
    var label: String {
        switch self {
        case .plain: return "不包裹"
        case .dollar: return "$...$"
        case .doubleDollar: return "$$...$$"
        case .paren: return "\\(...\\)"
        case .bracket: return "\\[...\\]"
        }
    }

    fileprivate var delimiters: (open: String, close: String) {
        switch self {
        case .plain: return ("", "")
        case .dollar: return ("$", "$")
        case .doubleDollar: return ("$$", "$$")
        case .paren: return ("\\(", "\\)")
        case .bracket: return ("\\[", "\\]")
        }
    }
}

enum LatexFormatter {

    // MARK: - 模型输出

    /// 清理模型返回的文本：去掉 ``` 代码块标记和最外层数学定界符。
    static func cleanModelOutput(_ text: String) -> String {
        let withoutFences = text.replacingOccurrences(of: "```[A-Za-z]*\\n?", with: "", options: .regularExpression)
        return stripOuterDelimiters(withoutFences)
    }

    /// 去掉包住整个公式的定界符：$$...$$、\[...\]、\(...\)、$...$。
    /// 只有定界符确实包住整个公式时才去掉，例如 "$a$ + $b$" 保持不变。
    static func stripOuterDelimiters(_ latex: String) -> String {
        let text = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("$$", "$$"), ("\\[", "\\]"), ("\\(", "\\)"), ("$", "$")] {
            guard text.count >= open.count + close.count,
                  text.hasPrefix(open), text.hasSuffix(close) else { continue }
            let inner = String(text.dropFirst(open.count).dropLast(close.count))
            // 末尾有奇数个反斜杠：结尾的定界符其实是转义字符，例如 "$5\$"
            let trailingBackslashes = inner.reversed().prefix { $0 == "\\" }.count
            // 内部还有未转义的同样定界符：不是一整个公式
            if trailingBackslashes % 2 == 1 || containsDelimiter(open, in: inner) { continue }
            return inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// text 中是否有未转义的 token；\$、\\[2pt] 这类转义序列不算。
    private static func containsDelimiter(_ token: String, in text: String) -> Bool {
        let chars = Array(text)
        let tokenChars = Array(token)
        var index = 0
        while index < chars.count {
            if chars[index...].starts(with: tokenChars) { return true }
            index += chars[index] == "\\" ? 2 : 1
        }
        return false
    }

    // MARK: - 复制 LaTeX

    /// 按包裹方式生成要复制的 LaTeX；公式为空时返回空字符串。
    /// 不包裹时原样复制（只去掉首尾空白）；其他方式先去掉原有定界符，避免重复包裹。
    static func wrap(_ latex: String, style: LatexWrapStyle) -> String {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard style != .plain else { return trimmed }
        var core = stripOuterDelimiters(trimmed)
        guard !core.isEmpty else { return "" }
        // 文本里已有自己的定界符（如 "$a$ + $b$"）：再包一层会出错，原样返回
        if containsMathDelimiter(core) { return trimmed }
        if style == .dollar || style == .paren {
            core = inlineCompatible(core)
        }
        let (open, close) = style.delimiters
        return open + core + close
    }

    /// 是否含有未转义的数学定界符 $、\(、\[。
    private static func containsMathDelimiter(_ text: String) -> Bool {
        ["$", "\\(", "\\["].contains { containsDelimiter($0, in: text) }
    }

    /// 行内定界符里不能用 align、gather、equation 等独立公式环境：
    /// 换成可以行内使用的 aligned、gathered，equation 只保留内容。
    private static func inlineCompatible(_ latex: String) -> String {
        var text = latex
        for (name, replacement) in [("align", "aligned"), ("flalign", "aligned"),
                                    ("gather", "gathered"), ("multline", "gathered")] {
            text = text.replacingOccurrences(of: #"\\(begin|end)\{"# + name + #"\*?\}"#,
                                             with: #"\\$1{"# + replacement + "}", options: .regularExpression)
        }
        return text.replacingOccurrences(of: #"\\(begin|end)\{equation\*?\}"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - PowerPoint

    /// 转为可粘贴到 PowerPoint 公式（LaTeX 输入）的单行文本，并用 $...$ 包裹。
    ///
    /// PowerPoint 不支持 \begin{...}…\end{...} 环境，处理规则：
    /// - matrix / pmatrix / bmatrix / array 等：改写为 \matrix{…}、\pmatrix{…}，保留行列；
    /// - cases：改写为 \left\{\matrix{…}\right.；
    /// - aligned / align / gathered / split 等多行环境：合并为一行，行间用 \quad 分隔，去掉对齐符 &；
    /// - 删除注释、\label、\tag、\displaystyle 等 PowerPoint 不认识或无意义的命令；
    /// - 所有换行合并为空格。
    static func powerPoint(_ latex: String) -> String {
        var text = stripOuterDelimiters(removeComments(latex))
        guard !text.isEmpty else { return "" }
        // 文本里已有自己的定界符（如 "$a$ + $b$"）：只合并成一行，不再包裹
        if containsMathDelimiter(text) {
            return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }
        // 统一写法：\begin {x} → \begin{x}；\\*、\\[4pt]、\\[0.5\baselineskip] 都按普通 \\ 处理
        text = text.replacingOccurrences(of: #"\\(begin|end)\s+\{"#, with: #"\\$1{"#, options: .regularExpression)
        text = text.replacingOccurrences(
            of: #"\\\\\*?(\s*\[\s*-?(?:[0-9.]+\s*[a-z]{2}|[0-9.]*\s*\\[A-Za-z]+)\s*\])?"#,
            with: #"\\\\"#, options: .regularExpression)
        text = convertEnvironments(text)
        for (pattern, template) in powerPointReplacements {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        // 环境之外残留的 \\ 和 &（例如模型直接输出的多行公式）
        text = flattenRows(text)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "" : "$\(text)$"
    }

    /// PowerPoint 不支持或没有意义的命令：(正则, 替换模板)。
    private static let powerPointReplacements: [(String, String)] = [
        (#"\\(label|tag\*?)\s*\{(?:[^{}]|\{[^{}]*\})*\}"#, ""),                   // 编号与标签
        (#"\\(nonumber|notag)(?![A-Za-z])"#, ""),
        (#"\\(displaystyle|textstyle|scriptstyle|scriptscriptstyle)(?![A-Za-z])"#, ""),
        (#"\\[dt]frac(?![A-Za-z])"#, #"\\frac"#),
        (#"\\(boldsymbol|bm)(?![A-Za-z])"#, #"\\mathbf"#),
        (#"\\operatorname\*?(?![A-Za-z])"#, #"\\mathrm"#),
        (#"\\(big|Big|bigg|Bigg)[lrm]?(?![A-Za-z])"#, ""),                        // 手动指定的括号大小
        (#"\\hline(?![A-Za-z])"#, ""),
        (#"\\(begin|end)\{[^{}]*\}"#, "")                                         // 未成对的环境标记
    ]

    /// 环境名后带参数的环境：array{cc}、alignat{2} 等，转换时跳过这些参数。
    private static let environmentsWithArgument: Set<String> = ["array", "subarray", "alignat", "alignat*", "alignedat"]

    /// 由内向外转换所有 \begin{name}…\end{name}。
    private static func convertEnvironments(_ text: String) -> String {
        guard let begin = text.range(of: "\\begin{"),
              let nameEnd = text[begin.upperBound...].firstIndex(of: "}") else { return text }
        let name = String(text[begin.upperBound..<nameEnd])
        var bodyStart = text.index(after: nameEnd)
        if environmentsWithArgument.contains(name) {
            bodyStart = skipArguments(in: text, from: bodyStart, required: true)
        } else if name.hasSuffix("matrix*") {
            // mathtools 的 pmatrix*[r] 等：只有可选的对齐参数
            bodyStart = skipArguments(in: text, from: bodyStart, required: false)
        }
        guard let end = matchingEnd(of: name, in: text, from: bodyStart) else {
            // 缺少 \end：去掉这个 \begin{...}，其余内容继续处理
            return String(text[..<begin.lowerBound]) + convertEnvironments(String(text[bodyStart...]))
        }
        let body = convertEnvironments(String(text[bodyStart..<end.lowerBound]))
        let converted = transformEnvironment(name: name, body: body)
        return String(text[..<begin.lowerBound]) + " \(converted) " + convertEnvironments(String(text[end.upperBound...]))
    }

    /// 找到与 \begin{name} 配对的 \end{name}（考虑同名嵌套）。
    private static func matchingEnd(of name: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        let open = "\\begin{\(name)}"
        let close = "\\end{\(name)}"
        var depth = 1
        var cursor = start
        while let nextClose = text.range(of: close, range: cursor..<text.endIndex) {
            if let nextOpen = text.range(of: open, range: cursor..<nextClose.lowerBound) {
                depth += 1
                cursor = nextOpen.upperBound
                continue
            }
            depth -= 1
            if depth == 0 { return nextClose }
            cursor = nextClose.upperBound
        }
        return nil
    }

    /// 跳过环境名后面的可选参数 [t]，以及 required 为 true 时的必选参数 {cc}。
    /// 括号不配对时不跳过任何内容，避免吞掉后面的公式。
    private static func skipArguments(in text: String, from start: String.Index, required: Bool) -> String.Index {
        var index = start
        func skipSpaces() {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
        }
        skipSpaces()
        if index < text.endIndex, text[index] == "[" {
            guard let close = text[index...].firstIndex(of: "]") else { return start }
            index = text.index(after: close)
            skipSpaces()
        }
        guard required, index < text.endIndex, text[index] == "{" else { return index }
        var depth = 0
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" {
                depth -= 1
                if depth == 0 { return text.index(after: index) }
            }
            index = text.index(after: index)
        }
        return start
    }

    private static func transformEnvironment(name: String, body: String) -> String {
        let base = name.hasSuffix("*") ? String(name.dropLast()) : name
        switch base {
        case "matrix", "smallmatrix", "array", "subarray":
            return "\\matrix{\(rows(body))}"
        case "pmatrix":
            return "\\pmatrix{\(rows(body))}"
        case "bmatrix":
            return "\\left[\\matrix{\(rows(body))}\\right]"
        case "Bmatrix":
            return "\\left\\{\\matrix{\(rows(body))}\\right\\}"
        case "vmatrix":
            return "\\left|\\matrix{\(rows(body))}\\right|"
        case "Vmatrix":
            return "\\left\\|\\matrix{\(rows(body))}\\right\\|"
        case "cases", "dcases":
            return "\\left\\{\\matrix{\(rows(body))}\\right."
        case "rcases":
            return "\\left.\\matrix{\(rows(body))}\\right\\}"
        case "aligned", "align", "alignat", "alignedat", "flalign",
             "gathered", "gather", "split", "multline", "eqnarray":
            return flattenRows(body)
        default:
            // equation、displaymath 等其余环境：PowerPoint 同样不支持，只保留内容
            return body
        }
    }

    /// 矩阵类环境的内容：去掉 \hline 和末尾多余的换行。
    private static func rows(_ body: String) -> String {
        body.replacingOccurrences(of: #"\\hline(?![A-Za-z])"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\\\\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把顶层（不在 {...} 内）的换行 \\ 替换为 \quad，并删除对齐符 &。
    /// 花括号里的内容（例如已转换的 \matrix{…}）保持不变。
    private static func flattenRows(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        var depth = 0
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if char == "\\", index + 1 < chars.count {
                let next = chars[index + 1]
                index += 2
                guard next == "\\", depth == 0 else {
                    // 其他控制序列（\& \{ \alpha 等）原样保留，不影响层级
                    result.append(char)
                    result.append(next)
                    continue
                }
                result += " \\quad "
                continue
            }
            if char == "{" { depth += 1 }
            if char == "}" { depth = max(0, depth - 1) }
            if char == "&", depth == 0 {
                index += 1
                continue
            }
            result.append(char)
            index += 1
        }
        return trimSeparators(result)
    }

    /// 去掉首尾多余的 \quad（来自开头或结尾的换行）。
    private static func trimSeparators(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("\\quad") {
            result = String(result.dropLast(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while result.hasPrefix("\\quad") {
            result = String(result.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    /// 删除 % 注释（\% 是百分号，保留）。
    private static func removeComments(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if char == "\\", index + 1 < chars.count {
                result.append(char)
                result.append(chars[index + 1])
                index += 2
            } else if char == "%" {
                while index < chars.count, chars[index] != "\n" { index += 1 }
            } else {
                result.append(char)
                index += 1
            }
        }
        return result
    }
}
