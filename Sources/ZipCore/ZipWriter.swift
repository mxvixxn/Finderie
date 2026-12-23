import Foundation

/// 파일/폴더를 ZIP으로 압축한다. 한글 파일 이름 인코딩을 옵션으로 고를 수 있다.
public enum ZipWriter {
    private struct Source {
        let url: URL
        let root: Int // 몇 번째로 고른 항목에서 왔는지 (다른 곳에 있는 같은 이름의 폴더를 구분한다)
        var name: String // 압축 파일 안의 경로. 폴더는 "/"로 끝남
        let isDirectory: Bool
        let size: UInt64
        let modified: Date
        let mode: UInt16
        /// 심볼릭 링크면 가리키는 경로 (크기는 0으로 두고, 압축하지 않은 채 그대로 담는다)
        let link: [UInt8]?
    }

    private struct CentralRecord {
        let nameBytes: [UInt8]
        let extra: Data
        let flags: UInt16
        let method: UInt16
        let dosTime: UInt16
        let dosDate: UInt16
        let crc: UInt32
        let compressedSize: UInt64
        let size: UInt64
        let externalAttributes: UInt32
        let localOffset: UInt64
        /// 로컬 헤더에 Zip64 정보를 넣었는지 (그랬다면 중앙 목록에도 크기를 Zip64로 적는다)
        let local64: Bool
    }

    private static let utf8Flag: UInt16 = 1 << 11
    private static let maxUInt32 = UInt64(UInt32.max)
    /// 이보다 큰 파일은 처음부터 Zip64 헤더로 쓴다. 압축하다 아주 조금 커지는 경우까지 대비해 4GB보다 1MB 작게 잡는다.
    private static let zip64FileThreshold: UInt64 = 0xFFF0_0000
    /// 조각 색인이 보조 필드(최대 64KB)에 들어가도록 파일당 조각 수를 이 정도로 제한한다.
    private static let maxIndexedChunks: UInt64 = 15_000

    /// 파일마다 쓸 조각 크기. 아주 큰 파일은 조각을 키워 색인이 보조 필드에 들어가게 한다.
    private static func chunkSize(for size: UInt64, base: UInt64) -> UInt64 {
        guard size > base * maxIndexedChunks else { return base }
        let needed = (size + maxIndexedChunks - 1) / maxIndexedChunks
        let unit: UInt64 = 64 * 1024
        return (needed + unit - 1) / unit * unit
    }

    /// 여러 항목을 압축할 때 쓸 기본 출력 경로("이름.zip", 겹치면 "이름 2.zip").
    public static func suggestedOutputURL(for items: [URL]) -> URL {
        let first = items[0]
        let dir = first.deletingLastPathComponent()
        let base: String
        if items.count == 1 {
            let isDir = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            base = isDir ? first.lastPathComponent : first.deletingPathExtension().lastPathComponent
        } else {
            base = "압축파일"
        }
        return uniqueURL(in: dir, base: base, ext: "zip")
    }

    /// "이름.txt" → "이름 (2).txt". 폴더 이름은 점이 있어도 끝에 붙인다.
    static func numbered(_ name: String, _ n: Int, isDirectory: Bool = false) -> String {
        let ext = (name as NSString).pathExtension
        return isDirectory || ext.isEmpty ? "\(name) (\(n))" : "\((name as NSString).deletingPathExtension) (\(n)).\(ext)"
    }

    static func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        let fm = FileManager.default
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = dir.appendingPathComponent(base + suffix)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) \(n)\(suffix)")
            n += 1
        }
        return candidate
    }

    // MARK: - 압축

    /// output에 이미 파일이 있으면 replaceExisting일 때만 바꿔 놓고, 아니면 "이름 2.zip"처럼 빈 이름에 만든다.
    /// 압축하는 동안 생긴 파일도 지키려고 이름은 끝날 때 정한다. 진짜 결과는 ZipStats.output이다.
    @discardableResult
    public static func compress(
        _ items: [URL],
        to output: URL,
        options: ZipOptions,
        replaceExisting: Bool = true,
        progress: ProgressHandler? = nil,
        cancel: CancelToken? = nil
    ) throws -> ZipStats {
        let report = ProgressThrottle(progress)
        report.report(0, "준비 중", force: true)
        let plan = ExecutionPlan.make(options, involving: items + [output])
        return try plan.withIOPolicy {
            try compress(items, to: output, options: options, replaceExisting: replaceExisting,
                         plan: plan, report: report, cancel: cancel)
        }
    }

    private static func compress(
        _ items: [URL],
        to output: URL,
        options: ZipOptions,
        replaceExisting: Bool,
        plan: ExecutionPlan,
        report: ProgressThrottle,
        cancel: CancelToken?
    ) throws -> ZipStats {
        var sources = try collect(items, options: options)
        guard !sources.isEmpty else { throw ZipError.nothingToCompress }
        let names = archiveNames(sources, encoding: options.nameEncoding)
        for i in sources.indices { sources[i].name = names[i] }

        let totalBytes = max(sources.reduce(UInt64(0)) { $0 + $1.size }, 1)
        var doneBytes: UInt64 = 0
        let chunkSize = UInt64(options.chunkSize)

        // 이미 압축된 파일인지 미리 판별 (여러 코어로 동시에, 순차 모드면 순서대로)
        var storeFlags = [Bool](repeating: false, count: sources.count)
        if options.storeCompressedFiles {
            storeFlags.withUnsafeMutableBufferPointer { flags in
                let base = flags.baseAddress!
                let counter = AtomicCounter()
                plan.runWorkers(plan.sequential ? 1 : plan.threads) { _ in
                    while true {
                        let i = counter.increment()
                        if i >= sources.count { return }
                        let s = sources[i]
                        if !s.isDirectory && s.size > 0 { base[i] = ParallelDeflate.shouldStore(s.url, size: s.size) }
                    }
                }
            }
        }

        // 모든 파일을 조각 작업으로 나눈다
        var jobs: [ParallelDeflate.Job] = []
        for (i, src) in sources.enumerated() where !src.isDirectory && src.size > 0 {
            let fileChunk = Self.chunkSize(for: src.size, base: chunkSize)
            var pos: UInt64 = 0
            while pos < src.size {
                let len = Int(min(fileChunk, src.size - pos))
                jobs.append(.init(url: src.url, name: src.name, offset: pos, length: len,
                                  isFirst: pos == 0, isLast: pos + UInt64(len) == src.size, store: storeFlags[i],
                                  fileSize: src.size))
                pos += UInt64(len)
            }
        }
        let pipeline = ChunkPipeline(jobs: jobs, options: options, plan: plan)
        defer { pipeline.cancel() }

        // 같은 폴더에 임시 파일로 쓰고, 끝나면 제자리로 옮긴다.
        let fm = FileManager.default
        let temp = output.deletingLastPathComponent()
            .appendingPathComponent(".finderie-\(UUID().uuidString).tmp")
        let made = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard made >= 0 else { throw ZipError.posix(output.path, writing: true) }
        close(made)
        var finished = false
        defer { if !finished { try? fm.removeItem(at: temp) } }

        let handle = try FileHandle(forWritingTo: temp)
        defer { try? handle.close() }
        let out = BufferedWriter(handle)

        var records: [CentralRecord] = []

        for (i, src) in sources.enumerated() {
            try cancel?.check()
            let offset = out.position
            let encoded = encodeName(src.name, as: options.nameEncoding)
            let (dosTime, dosDate) = DOSDate.encode(src.modified)
            let isEmpty = src.isDirectory || src.size == 0
            let method: UInt16 = isEmpty || storeFlags[i] ? 0 : 8
            let flags: UInt16 = encoded.utf8 ? utf8Flag : 0
            let local64 = !isEmpty && src.size > zip64FileThreshold
            let fileChunk = Self.chunkSize(for: src.size, base: chunkSize)

            // Zip64 보조 필드(0x0001): 원래 크기, 압축 크기 (각 8바이트). 로컬 헤더 보조 필드의 맨 앞에 둔다.
            func zip64Sizes(_ size: UInt64, _ compressed: UInt64) -> Data {
                var d = Data()
                d.le16(0x0001); d.le16(16)
                d.le64(size); d.le64(compressed)
                return d
            }

            func localHeader(crc: UInt32, compressed: UInt64, size: UInt64) -> Data {
                let extra = local64 ? zip64Sizes(size, compressed) + encoded.extra : encoded.extra
                var h = Data()
                h.le32(0x0403_4B50)
                h.le16(local64 ? 45 : 20)
                h.le16(flags)
                h.le16(method)
                h.le16(dosTime)
                h.le16(dosDate)
                h.le32(crc)
                h.le32(local64 ? UInt32.max : UInt32(compressed))
                h.le32(local64 ? UInt32.max : UInt32(size))
                h.le16(UInt16(encoded.bytes.count))
                h.le16(UInt16(extra.count))
                h.append(contentsOf: encoded.bytes)
                h.append(extra)
                return h
            }

            var crc: UInt32 = 0
            var compressed: UInt64 = 0
            var written: UInt64 = 0
            var centralExtra = encoded.extra

            if let link = src.link {
                (crc, compressed, written) = (CRC32.checksum(link), UInt64(link.count), UInt64(link.count))
                try out.write(localHeader(crc: crc, compressed: compressed, size: written))
                try out.write(Data(link))
            } else if isEmpty {
                try out.write(localHeader(crc: 0, compressed: 0, size: 0))
            } else if src.size <= fileChunk {
                // 조각 하나짜리(대부분의 파일): 결과를 먼저 받아서 헤더를 한 번에 완성해 쓴다
                let piece = try pipeline.nextOutput()
                (crc, compressed, written) = (piece.crc, UInt64(piece.data.count), UInt64(piece.length))
                try out.write(localHeader(crc: crc, compressed: compressed, size: written))
                try out.write(piece.data)
                doneBytes += written
                report.report(Double(doneBytes) / Double(totalBytes), src.name)
            } else {
                // 큰 파일: 조각들을 순서대로 이어 쓰고, 헤더의 CRC/크기는 나중에 고친다
                try out.write(localHeader(crc: 0, compressed: 0, size: 0))
                var pieceSizes: [UInt32] = []
                while written < src.size {
                    try cancel?.check()
                    let piece = try pipeline.nextOutput()
                    try out.write(piece.data)
                    crc = written == 0 ? piece.crc : CRC32.combine(crc, piece.crc, length: piece.length)
                    compressed += UInt64(piece.data.count)
                    written += UInt64(piece.length)
                    pieceSizes.append(UInt32(piece.data.count))
                    doneBytes += UInt64(piece.length)
                    report.report(Double(doneBytes) / Double(totalBytes), src.name)
                }
                var patch = Data()
                patch.le32(crc)
                if local64 {
                    try out.patch(at: offset + 14, patch)
                    // 이름 뒤 Zip64 보조 필드의 값 부분 (머리 4바이트 다음)
                    var sizes = Data()
                    sizes.le64(written); sizes.le64(compressed)
                    try out.patch(at: offset + 30 + UInt64(encoded.bytes.count) + 4, sizes)
                } else {
                    patch.le32(UInt32(compressed)); patch.le32(UInt32(written))
                    try out.patch(at: offset + 14, patch)
                }

                // 조각끼리 독립적으로 압축됐으니, 풀 때 병렬로 풀 수 있도록 색인을 남긴다
                if method == 8 {
                    let index = ChunkIndex(chunkSize: UInt32(fileChunk), compressedSizes: pieceSizes).encoded()
                    // Zip64 필드(최대 28바이트) 자리를 남겨 둔다
                    if centralExtra.count + index.count + 28 <= Int(UInt16.max) { centralExtra.append(index) }
                }
            }
            // 4GB 바로 아래 파일이 압축하다 4GB를 넘는 극히 드문 경우: 헤더를 이미 32비트로 써서 되돌릴 수 없다
            guard local64 || compressed < maxUInt32 else { throw ZipError.tooLarge(src.name) }

            let type: UInt32 = src.isDirectory ? 0o040000 : (src.link != nil ? 0o120000 : 0o100000)
            records.append(CentralRecord(
                nameBytes: encoded.bytes,
                extra: centralExtra,
                flags: flags,
                method: method,
                dosTime: dosTime,
                dosDate: dosDate,
                crc: crc,
                compressedSize: compressed,
                size: written,
                externalAttributes: (type | UInt32(src.mode)) << 16 | (src.isDirectory ? 0x10 : 0),
                localOffset: offset,
                local64: local64
            ))
        }

        // 중앙 디렉터리
        let centralOffset = out.position
        var central = Data()
        for r in records {
            // 32비트 칸에 안 들어가는 값은 0xFFFFFFFF로 두고 Zip64 보조 필드에 순서대로(크기, 압축 크기, 위치) 적는다
            let bigSize = r.local64 || r.size >= maxUInt32
            let bigCompressed = r.local64 || r.compressedSize >= maxUInt32
            let bigOffset = r.localOffset >= maxUInt32
            var zip64 = Data()
            if bigSize { zip64.le64(r.size) }
            if bigCompressed { zip64.le64(r.compressedSize) }
            if bigOffset { zip64.le64(r.localOffset) }
            var extra = Data()
            if !zip64.isEmpty {
                extra.le16(0x0001); extra.le16(UInt16(zip64.count)); extra.append(zip64)
            }
            extra.append(r.extra)
            let needed: UInt16 = zip64.isEmpty ? 20 : 45

            central.le32(0x0201_4B50)
            central.le16(3 << 8 | 45) // 만든 곳: Unix, ZIP 4.5 (Zip64)
            central.le16(needed)
            central.le16(r.flags)
            central.le16(r.method)
            central.le16(r.dosTime)
            central.le16(r.dosDate)
            central.le32(r.crc)
            central.le32(bigCompressed ? UInt32.max : UInt32(r.compressedSize))
            central.le32(bigSize ? UInt32.max : UInt32(r.size))
            central.le16(UInt16(r.nameBytes.count))
            central.le16(UInt16(extra.count))
            central.le16(0) // 주석
            central.le16(0) // 디스크 번호
            central.le16(0) // 내부 속성
            central.le32(r.externalAttributes)
            central.le32(bigOffset ? UInt32.max : UInt32(r.localOffset))
            central.append(contentsOf: r.nameBytes)
            central.append(extra)
        }
        let centralSize = UInt64(central.count)
        let count = UInt64(records.count)

        var end = Data()
        // 파일이 65,535개 이상이거나 목록 위치/크기가 4GB를 넘으면 Zip64 끝 레코드와 위치 표시를 앞에 둔다
        if count >= 0xFFFF || centralOffset >= maxUInt32 || centralSize >= maxUInt32 {
            let zip64EndOffset = centralOffset + centralSize
            end.le32(0x0606_4B50)
            end.le64(44)              // 이 레코드의 나머지 크기
            end.le16(3 << 8 | 45)
            end.le16(45)
            end.le32(0); end.le32(0)  // 디스크 번호
            end.le64(count); end.le64(count)
            end.le64(centralSize)
            end.le64(centralOffset)
            end.le32(0x0706_4B50)     // Zip64 끝 레코드 위치 표시
            end.le32(0)
            end.le64(zip64EndOffset)
            end.le32(1)
        }
        end.le32(0x0605_4B50)
        end.le16(0); end.le16(0)
        end.le16(UInt16(min(count, 0xFFFF))); end.le16(UInt16(min(count, 0xFFFF)))
        end.le32(UInt32(min(centralSize, maxUInt32)))
        end.le32(UInt32(min(centralOffset, maxUInt32)))
        end.le16(0)

        try out.write(central)
        try out.write(end)
        try out.flush()
        try handle.close()

        let placed = try settle(temp, at: output, replaceExisting: replaceExisting)
        finished = true
        report.report(1, "", force: true)
        return ZipStats(sequentialIO: plan.sequential, threads: plan.threads, output: placed)
    }

    /// 다 쓴 임시 파일을 제자리로 옮기고, 실제로 놓인 자리를 돌려준다
    private static func settle(_ temp: URL, at output: URL, replaceExisting: Bool) throws -> URL {
        let fm = FileManager.default
        if replaceExisting {
            if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
            try fm.moveItem(at: temp, to: output)
            return output
        }
        var tries = 0
        while true {
            let free = uniqueURL(in: output.deletingLastPathComponent(),
                                 base: output.deletingPathExtension().lastPathComponent, ext: output.pathExtension)
            do {
                try fm.moveItem(at: temp, to: free)
                return free
            } catch let error as CocoaError where error.code == .fileWriteFileExists && tries < 20 {
                tries += 1 // 이름을 고른 바로 뒤에 다른 작업이 그 이름을 썼다. 다음 이름으로 다시
            }
        }
    }

    // MARK: - 대상 수집

    private static func collect(_ items: [URL], options: ZipOptions) throws -> [Source] {
        let fm = FileManager.default
        var result: [Source] = []

        func add(_ url: URL, root: Int, name: String) throws {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { throw ZipError.posix(url.path, writing: false) }
            let type = st.st_mode & S_IFMT
            guard type == S_IFDIR || type == S_IFREG || type == S_IFLNK else { return } // 소켓, 장치 파일은 건너뜀
            let isDir = type == S_IFDIR
            if isDir {
                // 아래의 enumerator는 열 수 없는 폴더를 말없이 비어 있는 것처럼 지나친다
                guard let dir = opendir(url.path) else { throw ZipError.posix(url.path, writing: false) }
                closedir(dir)
            }
            var link: [UInt8]?
            if type == S_IFLNK {
                var target = [UInt8](repeating: 0, count: Int(PATH_MAX))
                let n = readlink(url.path, &target, target.count)
                guard n > 0 else { throw ZipError.posix(url.path, writing: false) }
                link = Array(target[..<n])
            }
            let size = UInt64(st.st_size)
            let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            result.append(Source(
                url: url,
                root: root,
                name: isDir ? name + "/" : name,
                isDirectory: isDir,
                size: isDir || link != nil ? 0 : size,
                modified: mtime,
                mode: UInt16(st.st_mode & 0o7777),
                link: link
            ))
        }

        for (root, item) in items.enumerated() {
            let top = item.lastPathComponent
            if options.excludeMacFiles && MacJunk.isJunk(component: top) { continue }
            try add(item, root: root, name: top)

            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir, let walker = fm.enumerator(atPath: item.path) else { continue }
            while let rel = walker.nextObject() as? String {
                let leaf = (rel as NSString).lastPathComponent
                if options.excludeMacFiles && MacJunk.isJunk(component: leaf) {
                    walker.skipDescendants()
                    continue
                }
                try add(item.appendingPathComponent(rel), root: root, name: top + "/" + rel)
            }
        }
        return result
    }

    // MARK: - 담을 이름

    /// 경로의 각 부분을 "Windows로 보낼 준비"와 같은 규칙으로 고친다 (금지 문자, 끝의 점·공백, 예약 이름). Mac 기본 방식은 글자를 고치지 않는다.
    /// Windows와 Mac은 대소문자를 가리지 않아서 한 폴더 안에서 이름이 겹치면 " (2)"를 붙인다. 바뀌지 않는 이름이 먼저 자리를 잡는다.
    private static func archiveNames(_ sources: [Source], encoding: NameEncoding) -> [String] {
        struct Entry { let index: Int; let leaf: String; let fixed: String; let changes: Bool }
        // 겹치는지는 ZIP에 실제로 적힐 글자로 본다. CP949에서는 😀.txt와 😁.txt가 둘 다 _.txt가 된다.
        func written(_ name: String) -> String { encoding == .windowsCP949 ? cp949Spelling(name) : name }
        func fix(_ leaf: String) -> String {
            encoding == .macDefault ? leaf : SendPrep.fixName(leaf, convertHEIC: false).name
        }
        struct Folder: Hashable { let root: Int; let path: String }
        let top = Folder(root: -1, path: "") // 맨 위는 고른 항목이 모두 함께 쓴다
        var groups: [Folder: [Entry]] = [:] // 원래 부모 폴더 → 그 안의 항목
        var order: [Folder] = []
        for (i, src) in sources.enumerated() {
            let path = src.isDirectory ? String(src.name.dropLast()) : src.name
            let slash = path.lastIndex(of: "/")
            let parent = slash.map { Folder(root: src.root, path: String(path[..<$0])) } ?? top
            let leaf = slash.map { String(path[path.index(after: $0)...]) } ?? path
            if groups[parent] == nil { order.append(parent) }
            let fixed = fix(leaf)
            groups[parent, default: []].append(Entry(index: i, leaf: leaf, fixed: fixed, changes: written(fixed) != leaf))
        }

        // 폴더는 안의 항목보다 먼저 나오므로, 부모 폴더의 고친 경로는 늘 먼저 정해져 있다
        var renamedDirs: [Folder: String] = [top: ""]
        var names = [String](repeating: "", count: sources.count)
        for parent in order {
            let base = renamedDirs[parent] ?? parent.path
            let entries = groups[parent] ?? []
            var taken = Set<String>()
            for e in entries.filter({ !$0.changes }) + entries.filter(\.changes) {
                let isDir = sources[e.index].isDirectory
                var candidate = e.fixed
                var n = 2
                while !taken.insert(written(candidate).lowercased()).inserted {
                    candidate = numbered(e.fixed, n, isDirectory: isDir)
                    n += 1
                }
                let full = base.isEmpty ? candidate : base + "/" + candidate
                if isDir {
                    let path = parent == top ? e.leaf : parent.path + "/" + e.leaf
                    renamedDirs[Folder(root: sources[e.index].root, path: path)] = full
                }
                names[e.index] = isDir ? full + "/" : full
            }
        }
        return names
    }

    // MARK: - 파일 이름 인코딩

    struct EncodedName {
        let bytes: [UInt8]
        let utf8: Bool
        let extra: Data
    }

    /// CP949에 없는 글자(이모지 등)를 _로 바꾼 이름
    static func cp949Spelling(_ name: String) -> String {
        String(name.precomposedStringWithCanonicalMapping.map { ch -> Character in
            String(ch).data(using: Encodings.cp949) == nil ? "_" : ch
        })
    }

    static func encodeName(_ path: String, as encoding: NameEncoding) -> EncodedName {
        switch encoding {
        case .macDefault:
            let s = path.decomposedStringWithCanonicalMapping
            return EncodedName(bytes: Array(s.utf8), utf8: false, extra: Data())

        case .windowsUTF8:
            let s = path.precomposedStringWithCanonicalMapping
            return EncodedName(bytes: Array(s.utf8), utf8: true, extra: Data())

        case .windowsCP949:
            let s = path.precomposedStringWithCanonicalMapping
            let bytes = cp949Spelling(s).flatMap { [UInt8](String($0).data(using: Encodings.cp949) ?? Data("_".utf8)) }
            // 7-Zip·반디집 등은 이 보조 필드(Info-ZIP Unicode Path)로 원래 이름을 복원한다.
            var extra = Data()
            if s.unicodeScalars.contains(where: { !$0.isASCII }) {
                let utf8 = Array(s.utf8)
                extra.le16(0x7075)
                extra.le16(UInt16(5 + utf8.count))
                extra.append(1)
                extra.le32(CRC32.checksum(bytes))
                extra.append(contentsOf: utf8)
            }
            return EncodedName(bytes: bytes, utf8: false, extra: extra)
        }
    }
}

/// 작업이 어떤 방식으로 진행됐는지.
public struct ZipStats: Sendable {
    /// 외장·네트워크 드라이브라서 순서대로 읽었는지
    public let sequentialIO: Bool
    public let threads: Int
    /// 실제로 만든 ZIP
    public let output: URL
}

/// 작은 쓰기를 모아서 한 번에 디스크에 쓴다. 이미 쓴 위치를 고쳐 쓰는 것(patch)도 지원.
final class BufferedWriter {
    private let handle: FileHandle
    private var buffer = Data()
    private var flushed: UInt64 = 0
    private let limit = 8 << 20

    init(_ handle: FileHandle) {
        self.handle = handle
        buffer.reserveCapacity(limit)
    }

    /// 지금까지 쓴 총 바이트 (= 다음에 쓸 위치)
    var position: UInt64 { flushed + UInt64(buffer.count) }

    func write(_ data: Data) throws {
        if data.count >= limit / 4 {
            try flush()
            try handle.write(contentsOf: data)
            flushed += UInt64(data.count)
            return
        }
        buffer.append(data)
        if buffer.count >= limit { try flush() }
    }

    func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        flushed += UInt64(buffer.count)
        buffer.removeAll(keepingCapacity: true)
    }

    func patch(at offset: UInt64, _ data: Data) throws {
        if offset >= flushed {
            let i = Int(offset - flushed)
            buffer.replaceSubrange(i..<(i + data.count), with: data)
        } else {
            try flush()
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: data)
            try handle.seekToEnd()
        }
    }
}
