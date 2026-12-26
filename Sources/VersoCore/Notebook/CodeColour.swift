import Foundation

public enum CodeColour {
    public enum Role: Sendable { case comment, string, number, keyword, name }

    public struct Mark: Equatable, Sendable {
        public let range: NSRange
        public let role: Role
    }

    /// UTF-16 offsets for attributed strings. Advance past a whole token even if its closing quote is missing.
    public static func scan(_ text: String, language: CodeKind.Language) -> [Mark] {
        let letters = Array(text.prefix(20_000))
        let keywords = Set(language.keywords.split(separator: " ").map(String.init))
        let hash = [.shell, .python, .yaml, .dockerfile].contains(language)
        let markup = [.html, .xml, .markdown].contains(language)
        let slash = !hash && !markup && ![.sql, .json, .css].contains(language)
        var marks: [Mark] = []
        var i = 0, offset = 0
        func at(_ token: String) -> Bool { letters[i...].starts(with: token) }
        func advance() { offset += letters[i].utf16.count; i += 1 }
        while i < letters.count {
            let start = i, location = offset, c = letters[i]
            let role: Role
            if hash && c == "#" || slash && at("//") || language == .sql && at("--") {
                while i < letters.count && !letters[i].isNewline { advance() }
                role = .comment
            } else if markup && at("<!--") || (slash || language == .css || language == .sql) && at("/*") {
                let end = markup ? "-->" : "*/"
                for _ in 0..<(markup ? 4 : 2) { advance() }
                while i < letters.count && !at(end) { advance() }
                if i < letters.count { for _ in end { advance() } }
                role = .comment
            } else if c == "'", i + 1 < letters.count,
                      ((markup || language == .yaml) && i > 0 && letters[i-1].isLetter && letters[i+1].isLetter)
                      || (language == .rust && (letters[i+1].isLetter || letters[i+1] == "_")
                          && (i + 2 >= letters.count || letters[i+2] != "'")) {
                advance()
                continue
            } else if c == "\"" || c == "'" || c == "`" {
                advance()
                while i < letters.count {
                    let letter = letters[i]
                    advance()
                    if letter == c { break }
                    if letter == "\\", i < letters.count { advance() }
                }
                role = .string
            } else if c.isNumber {
                advance()
                if c == "0", i < letters.count, letters[i] == "x" {
                    advance()
                    while i < letters.count && letters[i].isHexDigit { advance() }
                } else {
                    while i < letters.count && letters[i].isNumber { advance() }
                    if i + 1 < letters.count, letters[i] == ".", letters[i + 1].isNumber {
                        advance()
                        while i < letters.count && letters[i].isNumber { advance() }
                    }
                }
                role = .number
            } else if language == .shell, c == "-", i + 1 < letters.count, letters[i + 1].isLetter || letters[i + 1] == "-",
                      i == 0 || letters[i - 1].isWhitespace {
                advance()
                while i < letters.count && (letters[i].isLetter || letters[i] == "-") { advance() }
                role = .keyword
            } else if c.isLetter || c == "_" {
                advance()
                while i < letters.count && (letters[i].isLetter || letters[i].isNumber || letters[i] == "_") { advance() }
                let word = String(letters[start..<i])
                if keywords.contains(language == .sql ? word.uppercased() : word) { role = .keyword }
                else if language == .shell && (start == 0 || letters[start - 1].isNewline) { role = .name }
                else {
                    var next = i
                    while next < letters.count && letters[next].isWhitespace { next += 1 }
                    guard next < letters.count && (letters[next] == "(" || letters[next] == "[") else { continue }
                    role = .name
                }
            } else { advance(); continue }
            marks.append(Mark(range: NSRange(location: location, length: offset - location), role: role))
        }
        return marks
    }
}

private extension CodeKind.Language {
    var keywords: String {
        let shared = "if else for while do switch case break continue return default true false "
        switch self {
        case .shell: return "if then else elif fi for while do done case esac in function export local return"
        case .javascript, .typescript: return shared + "const var let function new this class extends import export from async await try catch throw null undefined type interface"
        case .python: return "def class if elif else for in while break continue return True False None import from as async await try except raise with not and or lambda yield pass"
        case .java: return shared + "class interface extends implements static final public private protected void int boolean new this null try catch throw import package"
        case .kotlin: return shared + "fun val var class data when in is null object override private suspend import package"
        case .swift: return shared + "import func let var struct enum class actor protocol extension private public static guard in where try throws async await self nil"
        case .go: return shared + "package import func var const type struct interface range go defer map chan nil"
        case .rust: return shared + "fn let mut pub struct impl use mod enum match type self in loop move async await"
        case .c, .cpp: return shared + "include define struct typedef const static void int char float double unsigned long short sizeof class namespace using template auto new delete"
        case .sql: return "SELECT FROM WHERE UPDATE INSERT INTO DELETE VALUES AND OR NOT SET ORDER BY GROUP LIMIT AS JOIN ON LEFT RIGHT INNER OUTER CREATE TABLE NULL DISTINCT"
        case .json: return "true false null"
        case .yaml: return "true false null yes no"
        case .html, .xml: return "html head body title script div span p a img style class id href src xml version"
        case .css: return "color background margin padding display width height font border important"
        case .dockerfile: return "FROM RUN CMD COPY ADD ENV ARG WORKDIR ENTRYPOINT EXPOSE USER AS LABEL VOLUME"
        case .markdown: return ""
        }
    }
}
