/// What a stream consumer has received so far.
actor Collected<Value> {
    private var values: [Value] = []

    var last: Value? {
        values.last
    }

    func append(_ value: Value) {
        values.append(value)
    }

    /// Appends the value unless it repeats the previous one.
    func appendDistinct(_ value: Value) where Value: Equatable {
        if value != values.last {
            values.append(value)
        }
    }

    /// Waits until `count` values arrived or the attempts run out.
    func waitForCount(_ count: Int) async -> [Value] {
        for _ in 0 ..< 100 where values.count < count {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return values
    }
}
