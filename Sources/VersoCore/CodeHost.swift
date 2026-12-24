public protocol PinSource: Sendable {
    func look(_ pins: [Pin]) async -> Pin.Answers
    func choices(_ text: String) async throws(Pin.Problem) -> [Pin]
    func pipelines(_ username: String) async throws(Pin.Problem) -> [Pin.Row]
    func jobs(_ rows: [Pin.Row]) async -> ([Pin.Row], Pin.Problem?)
    func requests(_ author: Pin.Author, search: String) async throws(Pin.Problem) -> [Pin.Row]
    func people() async throws(Pin.Problem) -> Pin.People
}

extension Pin.Source: PinSource {}
