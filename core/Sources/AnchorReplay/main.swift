import Foundation

// anchor-replay: see ReplayCommand.usage.
let result = ReplayCommand.files.run(Array(CommandLine.arguments.dropFirst()))
FileHandle.standardOutput.write(Data(result.output.utf8))
FileHandle.standardError.write(Data(result.errorOutput.utf8))
exit(result.status)
