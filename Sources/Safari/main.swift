import Foundation

await Extension.run(
    on: Tinycast(input: .standardInput, output: .standardOutput),
    files: SafariFiles(home: .homeDirectory), script: Browser.execute)
