// Lets AI assistants work with Specboard over MCP. The assistant's program starts this and talks to it
// through standard input and output, one message on each line. Ends when the input closes.
import Core
import Foundation
import MCP

let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
let server = MCPServer(app: AppConnection(folder: DataFolder.location()), version: version)

while let line = readLine() {
    guard !line.isEmpty, let answer = await server.answer(Data(line.utf8)) else { continue }
    try FileHandle.standardOutput.write(contentsOf: answer + Data("\n".utf8))
}
