import Foundation

enum Helper {
    // The sudoers rule installed by install-helper.sh names this exact path.
    static let path = "/usr/local/libexec/smcfan"
    static let installHint = "Run `sudo ./install-helper.sh install` from the FanBar source folder."

    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    static func readStatus() throws -> Result {
        try run(path, ["status"])
    }

    static func write(_ arguments: [String]) throws -> Result {
        try run("/usr/bin/sudo", ["-n", path] + arguments)
    }

    private static func run(_ executable: String, _ arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(exitCode: process.terminationStatus,
                      stdout: String(decoding: stdoutData, as: UTF8.self),
                      stderr: String(decoding: stderrData, as: UTF8.self))
    }
}
