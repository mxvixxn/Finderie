import Foundation

/// 고친 뒤(또는 고치지 않았을 때) 받는 사람의 Windows 탐색기에 보일 모양.
/// 최종 이름은 실제로 고칠 때와 같은 계산(`SendPrep.plan`)을 쓴다.
extension SendPrep {
    public struct WindowsItem: Identifiable, Sendable {
        public let id: String
        /// Windows 탐색기에 보일 이름
        public let name: String
        /// 지금 Finder에 보이는 이름
        public let original: String
        public let isFolder: Bool
        /// 파일 크기. 폴더이거나 바뀌어서 크기를 모를 때(HEIC → JPG) nil
        public let size: UInt64?
        /// Mac 숨김 파일이라 빠지는 항목
        public let removed: Bool
        /// 펼칠 수 있는 폴더의 안쪽 (파일, 앱 같은 패키지는 nil)
        public let children: [WindowsItem]?

        /// 이름이 바뀌는지 (빠지는 항목은 아님)
        public var renamed: Bool { !removed && name != original }
    }

    /// fixes를 켜고 고쳤을 때의 모양. 빈 집합이면 고치지 않고 보냈을 때의 모양이다.
    public static func windowsView(_ report: Report, fixes: Set<Fix>) -> [WindowsItem] {
        items(report.tree, fixes: fixes)
    }

    private static func items(_ nodes: [Node], fixes: Set<Fix>) -> [WindowsItem] {
        let planned = plan(nodes, fixes: fixes)
        let list = nodes.map { node -> WindowsItem in
            let removed = node.isJunk && fixes.contains(.junk)
            let finalName = planned[ObjectIdentifier(node)]?.name ?? node.name
            let converted = node.isHEIC && fixes.contains(.heic)
            return WindowsItem(
                id: node.path,
                name: removed ? display(node.name) : windowsShown(finalName),
                original: display(node.name),
                isFolder: node.isDirectory,
                size: node.isDirectory || converted ? nil : node.size,
                removed: removed,
                children: node.walksInside && !removed ? items(node.children, fixes: fixes) : nil
            )
        }
        // 탐색기처럼: 빠지는 항목은 맨 뒤, 폴더가 먼저, 이름은 숫자를 숫자로 보고 정렬
        return list.sorted { a, b in
            if a.removed != b.removed { return !a.removed }
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Windows가 그 이름을 그리는 모양. 자모가 풀린(NFD) 한글은 Windows에서 낱자로 흩어져 보인다.
    static func windowsShown(_ stored: String) -> String {
        var out = String.UnicodeScalarView()
        for s in stored.unicodeScalars {
            out.append(compatibilityJamo(s) ?? s)
        }
        return String(out)
    }

    private static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)
    private static let finals = Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ".unicodeScalars)

    /// 이어 쓰는 자모(U+1100대)를 따로 쓰는 자모(U+3131대)로
    private static func compatibilityJamo(_ s: Unicode.Scalar) -> Unicode.Scalar? {
        switch s.value {
        case 0x1100...0x1112: return initials[Int(s.value - 0x1100)]
        case 0x1161...0x1175: return Unicode.Scalar(0x314F + s.value - 0x1161)
        case 0x11A8...0x11C2: return finals[Int(s.value - 0x11A8)]
        default: return nil
        }
    }

    /// 탐색기 "크기" 열: KB 단위로 올림, 세 자리마다 쉼표 (0바이트는 0KB)
    public static func windowsSize(_ bytes: UInt64) -> String {
        let kb = (bytes + 1023) / 1024
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return (f.string(from: NSNumber(value: kb)) ?? "\(kb)") + "KB"
    }

    /// 탐색기 "유형" 열 (간단히)
    public static func windowsType(_ item: WindowsItem) -> String {
        if item.isFolder { return "파일 폴더" }
        let ext = (item.name as NSString).pathExtension.lowercased()
        switch ext {
        case "": return "파일"
        case "txt": return "텍스트 문서"
        case "jpg", "jpeg": return "JPG 파일"
        case "zip": return "압축(ZIP) 폴더"
        default: return ext.uppercased() + " 파일"
        }
    }
}
