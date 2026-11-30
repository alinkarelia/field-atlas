import XCTest
import CoreLocation
import CryptoKit
import FieldCore
@testable import FieldAtlas

final class MapLocationTests:XCTestCase {
    @MainActor func testServerFailureFallsBackEvenWithInternetConnectivity()async throws{
        UnavailableMapProtocol.reset()
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[UnavailableMapProtocol.self]
        let session=URLSession(configuration:config);defer{session.invalidateAndCancel()}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let maps=MapPackageStore(session:session,monitorNetwork:false,online:true);maps.load(root:root)
        let primaryStyle=maps.styleURL
        for _ in 0..<100{if maps.mode == .communityOnline{break};try await Task.sleep(for:.milliseconds(20))}
        XCTAssertTrue(maps.networkAvailable);XCTAssertFalse(maps.offlineReady);XCTAssertEqual(maps.mode,.communityOnline)
        XCTAssertTrue(maps.message.contains("недоступен"));XCTAssertNotNil(maps.styleURL)
        let style=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:XCTUnwrap(maps.styleURL))) as? [String:Any])
        let sources=try XCTUnwrap(style["sources"] as? [String:[String:Any]])
        XCTAssertEqual(sources["osm"]?["type"] as? String,"raster")
        XCTAssertEqual(sources["osm"]?["tiles"] as? [String],["https://tile.openstreetmap.org/{z}/{x}/{y}.png"])
        maps.mapFailed(style:primaryStyle)
        XCTAssertEqual(maps.mode,.communityOnline,"A late primary error must not disable the replacement source")
        maps.mapFailed(style:maps.styleURL)
        XCTAssertEqual(maps.mode,.overview);XCTAssertTrue(maps.mode.caption.contains("Только обзор"))
        maps.updateContext(.init(lat:61.79,lon:34.35))
        XCTAssertEqual(maps.mode,.overview,"Panning must not start a retry loop")
        UnavailableMapProtocol.recover()
        maps.retryOnline()
        for _ in 0..<100{if UnavailableMapProtocol.requestCount>=2{break};try await Task.sleep(for:.milliseconds(20))}
        XCTAssertGreaterThanOrEqual(UnavailableMapProtocol.requestCount,2)
        XCTAssertFalse(maps.offlineReady);XCTAssertEqual(maps.mode,.archiveOnline)
        XCTAssertTrue(maps.message.isEmpty,"An old outage must not remain the current status after retry")
    }
    @MainActor func testOfflineStyleRefreshesBundleURLsAfterAppUpdate()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let first=MapPackageStore(monitorNetwork:false,online:false);first.load(root:root)
        let style=try XCTUnwrap(first.styleURL);var prior=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:style)) as? [String:Any])
        prior["glyphs"]="file:///removed-old-app-bundle/fonts/{fontstack}/{range}.pbf";try JSONSerialization.data(withJSONObject:prior).write(to:style,options:.atomic)
        let updated=MapPackageStore(monitorNetwork:false,online:false);updated.load(root:root)
        let value=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:XCTUnwrap(updated.styleURL))) as? [String:Any]);let fonts=try XCTUnwrap(value["glyphs"] as? String)
        XCTAssertFalse(fonts.contains("removed-old-app-bundle"));XCTAssertTrue(fonts.hasPrefix(Bundle.main.resourceURL!.absoluteString));XCTAssertTrue(updated.offlineReady)
    }
    @MainActor func testCoarseGPSIsVisibleWithoutCreatingSurveyOrigin(){
        let recorder=LocationRecorder();recorder.receive(CLLocation(coordinate:CLLocationCoordinate2D(latitude:61.79,longitude:34.35),altitude:0,horizontalAccuracy:80,verticalAccuracy:100,timestamp:Date()))
        XCTAssertEqual(recorder.visiblePosition,GeoOrigin(lat:61.79,lon:34.35));XCTAssertNil(recorder.origin);XCTAssertNil(recorder.freshPosition);XCTAssertTrue(recorder.message.contains("80"))
    }
    @MainActor func testManualUnanchoredGeometryIsNeverSilentlyMovedToGPS(){
        let recorder=LocationRecorder();recorder.begin(manual:true);recorder.addManual([10,20]);recorder.receive(CLLocation(coordinate:CLLocationCoordinate2D(latitude:61.79,longitude:34.35),altitude:0,horizontalAccuracy:4,verticalAccuracy:10,timestamp:Date()))
        XCTAssertNil(recorder.origin);XCTAssertEqual(recorder.points,[[10,20]]);XCTAssertNotNil(recorder.visiblePosition)
    }
    @MainActor func testOldAndInvalidFixesAreRejected(){
        let recorder=LocationRecorder();recorder.receive(CLLocation(coordinate:CLLocationCoordinate2D(latitude:61.79,longitude:34.35),altitude:0,horizontalAccuracy:4,verticalAccuracy:10,timestamp:Date().addingTimeInterval(-120)))
        XCTAssertNil(recorder.visiblePosition);XCTAssertNil(recorder.origin)
    }
    func testMapIntegrityRejectsTruncationAndChangedBytes()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        var data=Data([80,77,84,105,108,101,115,3]);data.append(Data(repeating:0,count:119));let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        let json:[String:Any]=["id":"test","title":"Тест","revision":"1","dataDate":"26.11.2026","bounds":[28,60,38,67],"bytes":127,"sha256":hash,"url":"https://archiverf.ru/api/maps/files/"+hash+".pmtiles","maxZoom":3,"detail":"Проверка"]
        let package=try JSONDecoder().decode(MapPackage.self,from:JSONSerialization.data(withJSONObject:json));let file=root.appendingPathComponent("map.pmtiles");try data.write(to:file);XCTAssertNoThrow(try MapPackageStore.verify(file,package))
        try data.dropLast().write(to:file);XCTAssertThrowsError(try MapPackageStore.verify(file,package));data[120]=1;try data.write(to:file);XCTAssertThrowsError(try MapPackageStore.verify(file,package))
    }
}

private final class UnavailableMapProtocol:URLProtocol {
    private static let lock=NSLock()
    private static var online=false
    private static var count=0
    static var requestCount:Int{lock.lock();defer{lock.unlock()};return count}
    static func reset(){lock.lock();online=false;count=0;lock.unlock()}
    static func recover(){lock.lock();online=true;lock.unlock()}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        Self.lock.lock();Self.count+=1;let online=Self.online;Self.lock.unlock()
        if online,let url=request.url,let response=HTTPURLResponse(url:url,statusCode:204,httpVersion:"HTTP/1.1",headerFields:nil){client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocolDidFinishLoading(self)}
        else{client?.urlProtocol(self,didFailWithError:URLError(.timedOut))}
    }
    override func stopLoading(){}
}
