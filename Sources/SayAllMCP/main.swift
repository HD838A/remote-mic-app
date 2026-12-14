import Foundation
import SayAllMCPProtocol

@main
private struct SayAllMCPCommand {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments == ["serve"] else {
            FileHandle.standardError.write(
                Data(
                    """
                    Usage:
                      SayAllMCP serve

                    """.utf8
                )
            )
            Foundation.exit(2)
        }
        SayAllMCPRetiredServer().run()
    }
}
