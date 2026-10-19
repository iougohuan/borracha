import BorrachaCore
import Foundation

// Servidor MCP do Borracha, iniciado pelo Claude Code (ou outro cliente MCP) via stdio.
// Uso: borracha-mcp [--snapshot <assistant-state.json>]
let args = CommandLine.arguments
var snapshot = AssistantSnapshot.defaultURL
if let i = args.firstIndex(of: "--snapshot"), args.indices.contains(i + 1) {
    snapshot = URL(filePath: args[i + 1])
}
MCPServer(snapshotURL: snapshot).run()
