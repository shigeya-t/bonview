import Foundation
import GuideMCP

// bonview-mcp — MCP server (stdio) for the programme guide BonView has saved.
//
//   bonview-mcp                                 (started by an MCP client such as Claude)
//   bonview-mcp --epg-dir DIR --defaults-domain DOMAIN
//
// Read-only: it reads the app's settings (servers, channel scan, channel order) and
// ~/Library/Application Support/BonView/EPG/<server>.json. Nothing is sent over the network.

let usage = """
usage: bonview-mcp [--epg-dir DIR] [--defaults-domain DOMAIN]
  MCP server (stdio, JSON-RPC) for BonView's programme guide. Register it with an MCP client, e.g.
    claude mcp add bonview-epg -- /Applications/BonView.app/Contents/MacOS/bonview-mcp

"""

func log(_ msg: String) {
    try? FileHandle.standardError.write(contentsOf: Data(msg.utf8))
}

var epgDir = GuideLibrary.defaultEPGDirectory
var domain = GuideLibrary.appDefaultsDomain
var args = CommandLine.arguments.dropFirst()
while let a = args.popFirst() {
    switch a {
    case "--epg-dir":
        guard let v = args.popFirst() else { log(usage); exit(2) }
        epgDir = URL(fileURLWithPath: (v as NSString).expandingTildeInPath, isDirectory: true)
    case "--defaults-domain":
        guard let v = args.popFirst() else { log(usage); exit(2) }
        domain = v
    case "-h", "--help":
        log(usage)
        exit(0)
    case "--version":
        print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
        exit(0)
    default:
        log("unknown option: \(a)\n" + usage)
        exit(2)
    }
}

signal(SIGPIPE, SIG_IGN)
if isatty(STDIN_FILENO) != 0 {
    log("bonview-mcp: waiting for MCP (JSON-RPC) messages on stdin. Run it from an MCP client; --help for details.\n")
}

let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
let library = GuideLibrary(defaults: GuideLibrary.appDefaults(domain: domain), epgDirectory: epgDir)
let server = MCPServer(tools: GuideTools(library: library), version: version)
let stdout = FileHandle.standardOutput

let reader = LineReader()
while let next = reader.next() {
    let reply: String?
    if let line = next {
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
        reply = server.handle(line: line)
    } else {
        reply = server.lineTooLong()
    }
    guard let reply else { continue }
    do {
        try stdout.write(contentsOf: Data((reply + "\n").utf8))
    } catch {
        exit(0) // client went away
    }
}
