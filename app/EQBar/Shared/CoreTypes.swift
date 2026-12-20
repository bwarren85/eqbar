import Foundation

extension Snapshot {
    /// What the panel shows before the core has reported anything.
    static let empty = Snapshot(devices: [], activeUid: nil, status: .off, limiter: true, notice: nil)
}

extension DeviceProfile {
    /// EQ on, no bands, no preamp: what Set Up EQ… creates.
    static let flatEnabled = DeviceProfile(enabled: true, preampDb: 0, bands: [])

    var enabledBandCount: Int { bands.filter(\.enabled).count }
}
