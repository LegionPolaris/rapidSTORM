import Foundation

/// The rapidSTORM engine as a child process speaking its text protocol on
/// stdin/stdout. Lines arrive on the main queue in order.
final class EngineProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private let queue = DispatchQueue(label: "rapidstorm.engine.reader")

    var onLine: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    init(executable: URL, arguments: [String], environment: [String: String] = [:]) {
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env.merge(environment) { $1 }
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
    }

    var isRunning: Bool { process.isRunning }

    func start() throws {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async { self.consume(data) }
        }
        process.terminationHandler = { [weak self] p in
            DispatchQueue.main.async { self?.onExit?(p.terminationStatus) }
        }
        try process.run()
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            let line = String(decoding: lineData, as: UTF8.self)
            DispatchQueue.main.async { self.onLine?(line) }
        }
    }

    func send(_ command: String) {
        guard process.isRunning, let data = (command + "\n").data(using: .utf8) else { return }
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    /// Ask the engine to quit and give it a moment; kill it if it lingers.
    func stop(timeout: TimeInterval = 3) {
        guard process.isRunning else { return }
        send("quit")
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        if process.isRunning { process.terminate() }
    }
}
