import Foundation

public enum CodeKind: Equatable, Sendable {
    case text, link, code(Language)

    public enum Language: String, CaseIterable, Sendable {
        case shell, javascript, typescript, python, java, kotlin, swift, go, rust, c, cpp
        case sql, json, yaml, html, xml, css, dockerfile, markdown
    }

    /// Look for a signature near the top. A brace or a few words in common with a language aren't enough.
    public static func guess(_ text: String) -> Self {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Fetcher.webLink(trimmed) != nil, !trimmed.contains(where: \.isWhitespace) { return .link }
        let sample = String(trimmed.prefix(8192))
        if sample.hasPrefix("```") || sample.hasPrefix("~~~") { return .code(.markdown) }
        if sample.hasPrefix("{") || sample.hasPrefix("["),
           (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil { return .code(.json) }
        if sample.contains(/^(?:Traceback \(most recent call last\)|Exception in thread |Caused by: |[\w.]+(?:Error|Exception):|\[?(?:DEBUG|INFO|WARN|ERROR|TRACE|FATAL)\b|\[?\d{4}-\d\d-\d\d[T ]|at \S+\()/) { return .text }
        if sample.contains(/^<\?xml\b/) { return .code(.xml) }
        if sample.lowercased().hasPrefix("<!doctype html") { return .code(.html) }
        if sample.contains(/^<[a-zA-Z][\w:-]*\b[^>]*>/), sample.contains("</") || sample.contains("/>") { return .code(.html) }
        let sql = sample.split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
        if sql.contains(/^SELECT (?:DISTINCT )?(?:\*|[\w."()]+)(?: *, *[\w."()]+)* FROM [\w."]+(?:$|;| (?:WHERE|ORDER|GROUP|LIMIT|AS|JOIN|LEFT|RIGHT|INNER|UNION|HAVING)\b)/) ||
            sql.contains(/^(?:INSERT INTO \S+ *\(|UPDATE \S+ SET \w+ *=|DELETE FROM \S+ WHERE\b|CREATE TABLE \S+ *\( *[A-Z_"][\w"]* +\w+(?:\(\d+\))? *(?:,|\)|PRIMARY|NOT|UNIQUE)|CREATE INDEX \S+ ON \S+ *\(|CREATE VIEW \S+ AS SELECT )/) { return .code(.sql) }
        let lines = sample.split(whereSeparator: \.isNewline).prefix(24).map { $0.prefix(512).trimmingCharacters(in: .whitespaces) }
        if lines.first?.contains(/^FROM (?:--platform=\S+ )?[\w.\/:-]+(?: AS \S+)?$/) == true { return .code(.dockerfile) }
        var keys = 0, structured = false
        for line in lines {
            if line.contains(/^(?:#!.*\b(?:ba|z|k)?sh\b|\$ [a-zA-Z.\/]|sudo \S+ [-.\/]|export \w+=)/) ||
                line.contains(/^(?:kubectl|docker|npm|pnpm|yarn|brew|git|pip3?|systemctl|terraform|helm) (?:-|get|apply|rollout|describe|logs|run|build|install|push|pull|clone|commit|add|diff|status|checkout|switch|fetch|init|start|test|exec|compose|ps|restart|plan)\b(?:$| (?!is\b|was\b|has\b|failed\b|fails\b|does\b|can\b|will\b|for\b|the\b|a\b)(?:\S+|(?:origin|restart|status|undo|history|apply|get) [\w.\/:-]+|.*(?: --?[\w-]+|[|&]|\S\/\S).*)$)/) ||
                line.contains(/^(?:curl|ssh|rsync|chmod|grep|make|cd|ls|cat|echo) (?:[-.\/"'$~]|\S+ (?:\||&&)|\w+[-.\/:]\S*(?:$| (?:-|[|>]|&&)))/) { return .code(.shell) }
            if line.contains(/^(?:#!.*\bpython\d*|(?:async )?def \w+\s*\(|class (?:[A-Z_]\w*|\w+\([^)]*\)):\s*$|from [.\w]+ import |import \w+ as |print\(|if __name__ ==)/) { return .code(.python) }
            if line.contains(/^(?:(?:pub |async |unsafe )*fn \w+\s*[(<]|(?:pub )?use \w+::|let mut \w+|(?:println|vec)!\()/) { return .code(.rust) }
            if line.contains(/^(?:package main$|func (?:\(.+?\) )?\w+\([^)]*\)\s*(?:[\w*\[\]]+\s*)?\{|(?:\w+, )?\w+ := |fmt\.Print)/),
               !line.contains(":") || line.contains(":=") { return .code(.go) }
            if line.contains(/^(?:import (?:Foundation|SwiftUI|AppKit|UIKit)$|(?:public |private |static |mutating )*func \w+\(|(?:guard|if) let \w+ = |(?:let|var) \w+:\s*(?:String|Int|Bool|Double|\[)|(?:struct|enum) \w+: \w+)/) { return .code(.swift) }
            if line.contains(/^(?:(?:private |suspend |override |inline )*fun \w+\(|data class \w+\(|val \w+\s*[:=]|println\()/) { return .code(.kotlin) }
            if line.contains(/^(?:import java\.|(?:public |private |protected )(?:static |final |abstract )*(?:class \w+|[\w<>\[\]]+ \w+\()|System\.out\.print)/) { return .code(.java) }
            if line.contains(/^(?:#include\s*<(?:iostream|vector|string|memory|algorithm|map)>|using namespace std;|std::|template\s*<)/) { return .code(.cpp) }
            if line.contains(/^(?:#include\s*[<"]|#define \w+ |(?:static )?(?:void|int|char|double|float) \*?\w+\([^)]*\)\s*[{;]|printf\()/) { return .code(.c) }
            if line.contains(/^(?:export )?(?:interface \w+\s*[{<]|type \w+\s*=|(?:const|let|var) \w+:\s*\w+|(?:async )?function \w+\([^)]*\w+:\s*\w+)/) { return .code(.typescript) }
            if line.contains(/^(?:export (?:default )?)?(?:(?:async )?function \w+\(|console\.\w+\(|(?:const|let|var) \w+\s*=\s*.+|import .+ from ['"])/) {
                return (line.hasPrefix("let ") || line.hasPrefix("var ")) && !line.contains(";") && !line.contains("=>") ? .code(.swift) : .code(.javascript)
            }
            if line.contains(/^(?:- )?[a-z_][\w.-]*:(?:\s|$)/) {
                keys += 1
                if line.contains(/:(?:$| +(?:true|false|null|[\[{"'].*)$)/) ||
                    (!line.hasPrefix("- ") && line.contains(/: +\d+$/)) { structured = true }
            }
        }
        if sample.contains(/^[.#@a-zA-Z][\w.:# >,+~-]*\{\s*[-\w]+\s*:\s*[^}]+[;}]/) { return .code(.css) }
        return keys >= 2 && structured ? .code(.yaml) : .text
    }
}
