import Foundation
import MapLibre

/// Configure before the first map. OSM is an interactive fallback only:
/// regional/offline downloads use our separately produced PMTiles packages.
final class MapNetworking:NSObject,MLNNetworkConfigurationDelegate {
    static let shared=MapNetworking()
    static let userAgent="Archiverf-FieldAtlas/0.8 (+https://archiverf.ru)"
    private static let configured:Void = {
        let config=URLSessionConfiguration.default
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache=URLCache(memoryCapacity:32*1024*1024,diskCapacity:256*1024*1024,diskPath:"atlas-interactive-tiles")
        config.httpAdditionalHeaders=["User-Agent":userAgent]
        config.timeoutIntervalForRequest=15
        MLNNetworkConfiguration.sharedManager.sessionConfiguration=config
        MLNNetworkConfiguration.sharedManager.delegate=shared
    }()
    static func configure(){_ = configured}
    @objc(willSendRequest:)
    func atlasRequest(_ request:NSMutableURLRequest)->NSMutableURLRequest {
        request.setValue(Self.userAgent,forHTTPHeaderField:"User-Agent")
        // Do not add cache-bypass headers: respect server expiry and ETags.
        return request
    }
}
