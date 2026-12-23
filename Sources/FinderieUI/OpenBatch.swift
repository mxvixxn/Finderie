import Foundation

/// 한 번에 연 파일을 한 묶음으로 모은다.
///
/// macOS는 함께 연 파일을 이벤트 하나로 보내지만, SwiftUI는 첫 파일만 onOpenURL로 주고
/// 나머지는 바로 이어서 application(_:open:)로 준다. 오는 대로 처리하면 첫 파일로 작업이 시작돼서
/// 나머지가 버려진다. 둘은 같은 이벤트 안에서 불리므로, 그 이벤트가 끝난 뒤에 모아서 넘긴다.
@MainActor
public final class OpenBatch {
    private var waiting: [URL] = []
    private let deliver: @MainActor ([URL]) -> Void

    public init(deliver: @escaping @MainActor ([URL]) -> Void) {
        self.deliver = deliver
    }

    public func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let isFirst = waiting.isEmpty
        waiting += urls
        if isFirst { DispatchQueue.main.async { self.flush() } }
    }

    private func flush() {
        let urls = waiting
        waiting = []
        deliver(urls)
    }
}
