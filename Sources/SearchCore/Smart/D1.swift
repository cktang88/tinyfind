import Foundation

/// LiquidAI d1-2B through llama.cpp's llama-server, answering one "choice" question with the prompt template and
/// calibration the model's GGUF carries. The server starts on the first question, unloads the model after
/// `idleSeconds` without one, and stops with TinyFind.
public final class D1 {
    static let modelFile = "d1-2B-Q8_0.gguf"
    static let tokens = 4096  // the longest prompt: d1 reads a question in one batch, so batch and context are this size
    static let idleSeconds = 300

    private let model: URL
    private let executable: URL
    private let lock = NSLock()  // one question at a time; the server already uses the whole GPU
    private var server: Process?
    private var port = 0

    /// Throws when the GGUF is not in `folder` or llama-server is not installed.
    public init(folder: URL) throws {
        model = folder.appendingPathComponent(Self.modelFile)
        guard FileManager.default.fileExists(atPath: model.path) else { throw ModelError.unexpected("no \(Self.modelFile) in \(folder.path)") }
        guard let executable = Self.serverExecutable else { throw ModelError.unexpected("llama-server not found: brew install llama.cpp") }
        self.executable = executable
    }

    deinit {
        server.map(Self.stop)
    }

    /// llama-server from Homebrew, looked up by full path: an app opened from Finder does not get the shell's PATH.
    public static var serverExecutable: URL? {
        let folders = ["/opt/homebrew/bin", "/usr/local/bin"] + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.map { URL(fileURLWithPath: $0).appendingPathComponent("llama-server") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Each option's probability of being the answer to `instructions` about `state`. Nil when the prompt is longer
    /// than `tokens`.
    public func choose(_ instructions: String, options: [String], state: String) throws -> [Double]? {
        let codes = options.indices.map { String(UnicodeScalar(UInt8(65 + $0))) }  // option keys as d1's own codes: A, B, C...
        let question: [String: Any] = ["type": "choice", "instructions": instructions, "criteria": Dictionary(uniqueKeysWithValues: zip(codes, options))]
        lock.lock()
        defer { lock.unlock() }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(try runningPort())/v1/systemone")!, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["state": state, "questions": ["pick": question]])
        let (status, data) = try Self.send(request)
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let error = body?["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "error \(status)"
            // Longer than the batch is a server_error that only its message tells apart; reaching the context is its own type.
            if error["type"] as? String == "exceed_context_size_error" || message.contains("too large to process") { return nil }
            throw ModelError.unexpected("llama-server: \(message)")
        }
        let answer = (body?["answers"] as? [String: Any])?["pick"] as? [String: Any]
        let probabilities = (answer?["probabilities"] as? [String: Double]).map { all in codes.compactMap { all[$0] } }
        guard status == 200, let probabilities, probabilities.count == codes.count
        else { throw ModelError.unexpected("llama-server gave no probabilities (HTTP \(status))") }
        return probabilities
    }

    /// The port of a server that has loaded the model, started now if none is running.
    private func runningPort() throws -> Int {
        if let server {
            if server.isRunning { return port }
            Self.stop(server)  // it quit or crashed: start another
        }
        port = try Self.freePort()
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-m", model.path, "--host", "127.0.0.1", "--port", String(port), "-np", "1",
                             "-c", String(Self.tokens), "-b", String(Self.tokens), "-ub", String(Self.tokens),
                             "--sleep-idle-seconds", String(Self.idleSeconds), "--no-webui"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        server = process
        Self.started(process)
        let health = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!, timeoutInterval: 5)
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            guard process.isRunning else { throw ModelError.unexpected("llama-server quit while loading d1 (status \(process.terminationStatus))") }
            if (try? Self.send(health))?.status == 200 { return port }
            Thread.sleep(forTimeInterval: 0.1)
        }
        Self.stop(process)
        throw ModelError.unexpected("llama-server did not load d1 in 2 minutes")
    }

    private static func send(_ request: URLRequest) throws -> (status: Int, data: Data) {
        var result: Result<(status: Int, data: Data), Error> = .failure(ModelError.unexpected("no response"))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            result = error.map { .failure($0) } ?? .success(((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data()))
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }

    /// A port nothing listens on now, picked by the system.
    private static func freePort() throws -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0,
                                  sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let found = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0 }
        }
        guard socket >= 0, found else { throw ModelError.unexpected("no free port for llama-server") }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    // Servers still running when TinyFind exits are stopped then: a child process outlives its parent otherwise.
    private static let runningLock = NSLock()
    private static var running: [Int32] = []
    private static let stopAtExit: Void = {
        atexit {
            D1.runningLock.lock()
            D1.running.forEach { kill($0, SIGTERM) }
            D1.runningLock.unlock()
        }
    }()

    private static func started(_ process: Process) {
        _ = stopAtExit
        runningLock.lock()
        running.append(process.processIdentifier)
        runningLock.unlock()
    }

    private static func stop(_ process: Process) {
        runningLock.lock()
        running.removeAll { $0 == process.processIdentifier }
        runningLock.unlock()
        if process.isRunning { process.terminate() }
    }
}
