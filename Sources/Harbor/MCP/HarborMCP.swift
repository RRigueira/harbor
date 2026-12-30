import Foundation

/// `Harbor mcp`.
enum HarborMCP {
    static func run() {
        let tools = HarborTools()
        let info = Bundle.main.infoDictionary
        MCPServer(
            name: "harbor",
            version: info?["CFBundleShortVersionString"] as? String ?? "0",
            instructions: HarborTools.instructions,
            tools: HarborTools.definitions,
            call: { try tools.call($0, $1) }
        ).run()
    }
}
