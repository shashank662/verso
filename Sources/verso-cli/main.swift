import VersoCore
import Foundation

let help = """
verso: hand something to the companion on your screen

  verso notify <title> [<text>] [options]   Show an alert
  verso idea <text>                         Save an idea
  verso task <text>                         Add a task, e.g. "Fix login !high #auth by friday"
  verso remind <text>                       Add a reminder, e.g. "call mom tomorrow at 6"
  verso connect gitlab                      Watch your pipelines and to-dos, with the sign-in of glab
  verso connect github                      Watch your workflows and reviews, with the sign-in of gh
  verso connect wispr                       Hear when the notes of a meeting are ready in Wispr Flow

Options for notify:
  --hook <name>         Group alerts under a name, so they can be muted or paused together
  --detail <key=value>  Add a line of detail. Repeat for more.
  --link <url>          Open this when the alert is clicked
  --good, --warning     Colour it as good news or a problem

Text can also be piped in, on its own or in the place of a dash:
  git log -1 | verso idea
  make 2>&1 | tail -3 | verso notify "Build finished" -

If Verso isn't running, everything is delivered the next time it opens.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("verso: \(message)\n".utf8))
    exit(2)
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first, !["help", "--help", "-h"].contains(command) else { print(help); exit(0) }
arguments.removeFirst()

var words: [String] = [], hook: String?, link: String?, level = Alert.Level.info, details: [Detail] = []
var index = 0
@MainActor func value(of option: String) -> String {
    index += 1
    guard arguments.indices.contains(index) else { fail("\(option) needs a value") }
    return arguments[index]
}
func piped() -> String {
    var data = Data()
    do {
        while let chunk = try FileHandle.standardInput.read(upToCount: min(8192, Inbox.maxBytes + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            if data.count > Inbox.maxBytes { fail(Inbox.tooLong) }
        }
    } catch { fail(error.localizedDescription) }
    return String(decoding: data, as: UTF8.self)
}
var onlyText = false
while index < arguments.count {
    let argument = arguments[index]
    switch argument {
    case "-" where !onlyText: words.append(piped())
    case _ where onlyText || !argument.hasPrefix("--"): words.append(argument)
    case "--": onlyText = true
    case "--hook": hook = value(of: argument)
    case "--link", "--url":
        let text = value(of: argument)
        guard let url = Fetcher.webURL(text), Fetcher.webLink(url.absoluteString) != nil else { fail("--link needs a web address, not “\(text)”") }
        link = text
    case "--detail":
        let pair = value(of: argument)
        guard let split = pair.firstIndex(of: "=") else { fail("--detail needs key=value, not “\(pair)”") }
        details.append(Detail(String(pair[..<split]), String(pair[pair.index(after: split)...])))
    case "--good": level = .good
    case "--warning": level = .warning
    default: fail("unknown option \(argument). Try: verso help")
    }
    index += 1
}
if words.isEmpty, isatty(STDIN_FILENO) == 0 {
    let text = piped().trimmingCharacters(in: .whitespacesAndNewlines)
    // The first line of an alert is its title, and there is more room below.
    words = command == "notify" ? text.split(separator: "\n", maxSplits: 1).map(String.init) : [text]
}

let kind: InboxEvent.Kind
switch command {
case "notify": kind = .notify
case "idea", "note": kind = .idea
case "task": kind = .task
case "remind": kind = .remind
case "connect":
    kind = .connect
    guard ["gitlab", "github", "wispr"].contains(words.first?.lowercased()) else { fail("only gitlab, github and wispr can be connected. Try: verso connect gitlab") }
default: fail("unknown command “\(command)”. Try: verso help")
}
if kind != .notify, hook != nil || link != nil || !details.isEmpty || level != .info { fail("those options only work with notify") }

let title = (kind == .notify ? words.first ?? "" : words.joined(separator: " ")).trimmingCharacters(in: .whitespacesAndNewlines)
guard !title.isEmpty else { fail("nothing to send. Try: verso help") }
var event = InboxEvent(type: kind, title: title)
if kind == .notify { event.body = words.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
(event.hook, event.link, event.level, event.details) = (hook, link, level, details)

do { try Inbox.drop(event, into: Home.standard.inbox) } catch let problem as CheckProblem { fail(problem.message) } catch { fail(error.localizedDescription) }
