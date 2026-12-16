import Foundation

// anchor-validate: see ValidateCommand.usage.
let result = ValidateCommand.files.run(Array(CommandLine.arguments.dropFirst()))
FileHandle.standardOutput.write(Data(result.output.utf8))
FileHandle.standardError.write(Data(result.errorOutput.utf8))
exit(result.status)
