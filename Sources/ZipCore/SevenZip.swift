import Darwin
import Foundation

/// 앱 안에 넣은 7-Zip(7zz, 공식 Mac용 명령줄 판)으로 푼다.
/// libarchive가 못 푸는 것(암호 걸린 7z · RAR, 7z의 일부 압축 방식, 나눠진 압축)을 맡는다.
/// 암호는 명령줄이 아니라 표준 입력으로 넘겨서 다른 프로그램이 실행 목록에서 볼 수 없게 한다.
public enum SevenZip {
    /// 앱 안(Contents/MacOS/7zz), 아니면 개발 중에 받아 둔 Vendor/7zip/7zz
    public static var executable: URL? {
        if let url = Bundle.main.url(forAuxiliaryExecutable: "7zz") { return url }
        let vendored = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Vendor/7zip/7zz")
        return FileManager.default.isExecutableFile(atPath: vendored.path) ? vendored : nil
    }

    public static var isAvailable: Bool { executable != nil }

    /// 7zz는 암호와 이름을 로케일 문자 집합으로 읽는다. 앱은 로케일이 비어 있을 수 있어서 UTF-8을 정해 준다
    /// (Windows 7-Zip이 만든 암호는 유니코드라 UTF-8로 읽어야 한글 암호가 맞는다).
    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        return env
    }

    public static func extract(
        _ url: URL,
        to directory: URL? = nil,
        password: String?,
        excludeMacFiles: Bool = true,
        progress: ProgressHandler? = nil,
        cancel: CancelToken? = nil
    ) throws -> ZipReader.Result {
        guard let tool = executable else { throw ZipError.archiveEncrypted(url.lastPathComponent) }
        let fm = FileManager.default
        let parent = directory ?? url.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".finderie-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let process = Process()
        process.executableURL = tool
        var args = ["x", "-y", "-bso0", "-bse1", "-bsp1", "-o" + staging.path]
        // 암호가 없으면 빈 암호를 줘서 7zz가 입력을 기다리며 멈추지 않게 한다
        if password?.isEmpty ?? true { args.append("-p") }
        if excludeMacFiles { args += ["-xr!.DS_Store", "-xr!__MACOSX", "-xr!._*"] }
        args += ["--", url.path]
        process.arguments = args
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        let report = ProgressThrottle(progress)
        let collected = OutputCollector()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            collected.append(data)
            // 진행은 "  42% 3 - 자료/a.txt" 꼴을 백스페이스로 덮어쓴다
            if let text = String(data: data, encoding: .utf8),
               let percent = text.split(whereSeparator: { $0 == "\u{8}" || $0 == "\r" || $0 == "\n" })
                .compactMap({ $0.split(separator: "%").first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }).last {
                report.report(Double(percent) / 100, url.lastPathComponent)
            }
        }
        try process.run()
        if let password, !password.isEmpty {
            input.fileHandleForWriting.write(Data((password + "\n").utf8))
        }
        try? input.fileHandleForWriting.close()
        while process.isRunning {
            if cancel?.isCancelled == true {
                process.terminate()
                process.waitUntilExit()
                output.fileHandleForReading.readabilityHandler = nil
                throw ZipError.cancelled
            }
            usleep(50_000)
        }
        output.fileHandleForReading.readabilityHandler = nil
        collected.append(output.fileHandleForReading.readDataToEndOfFile())
        let log = collected.text

        guard process.terminationStatus == 0 else {
            throw failure(log, name: url.lastPathComponent, hadPassword: !(password?.isEmpty ?? true))
        }
        if excludeMacFiles { removeJunk(in: staging) }
        let files = countFiles(in: staging)
        Quarantine.copy(from: url.path, to: staging.path)
        let destination = try ArchiveReader.place(staging, in: parent, stem: ArchiveReader.stem(url))
        report.report(1, "", force: true)
        return ZipReader.Result(destination: destination, fileCount: files, encoding: .ascii, sequentialIO: true)
    }

    /// 7zz가 남긴 글로 무엇이 잘못됐는지 가린다
    static func failure(_ log: String, name: String, hadPassword: Bool) -> ZipError {
        if log.contains("Wrong password") || log.contains("Cannot open encrypted archive") {
            return hadPassword ? .wrongPassword(name) : .passwordRequired(name)
        }
        if let missing = log.range(of: "Missing volume") {
            return .corrupt("나눠진 압축의 다른 조각을 찾지 못했어요" + String(log[missing.upperBound...].prefix(80)))
        }
        if log.contains("Is not archive") || log.contains("Cannot open the file as") {
            return .corrupt("압축 파일로 열 수 없어요")
        }
        if log.contains("Data Error") || log.contains("CRC Failed") || log.contains("Unexpected end") {
            return .corrupt("압축 데이터 오류: \(name)")
        }
        if log.contains("There is not enough space") || log.contains("No space left") {
            return .io(path: name, code: ENOSPC, writing: true)
        }
        let last = log.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { $0.hasPrefix("ERROR") } ?? "7-Zip 오류"
        return .corrupt(last)
    }

    private static func removeJunk(in root: URL) {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
        var junk: [URL] = []
        for case let url as URL in walker where MacJunk.isJunk(component: url.lastPathComponent) { junk.append(url) }
        for url in junk { try? fm.removeItem(at: url) }
    }

    private static func countFiles(in root: URL) -> Int {
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var n = 0
        while let url = walker?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { n += 1 }
        }
        return n
    }
}

/// 다른 스레드에서 오는 출력을 모은다
private final class OutputCollector: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ more: Data) { lock.lock(); data.append(more); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}
