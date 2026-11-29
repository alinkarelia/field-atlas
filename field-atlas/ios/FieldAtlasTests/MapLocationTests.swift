import XCTest
import CoreLocation
import CryptoKit
import FieldCore
@testable import FieldAtlas

final class MapLocationTests:XCTestCase {
    @MainActor func testServerFailureFallsBackEvenWithInternetConnectivity()async throws{
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[UnavailableMapProtocol.self]
        let session=URLSession(configuration:config);defer{session.invalidateAndCancel()}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let maps=MapPackageStore(session:session,monitorNetwork:false,online:true);maps.load(root:root)
        for _ in 0..<100{if maps.offlineReady{break};try await Task.sleep(for:.milliseconds(20))}
        XCTAssertTrue(maps.networkAvailable);XCTAssertTrue(maps.offlineReady);XCTAssertEqual(maps.activeMapName,"Мир · обзор")
        XCTAssertTrue(maps.message.contains("недоступна"));XCTAssertNotNil(maps.styleURL)
        let style=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:XCTUnwrap(maps.styleURL))) as? [String:Any])
        let sources=try XCTUnwrap(style["sources"] as? [String:[String:Any]])
        XCTAssertTrue((sources["protomaps"]?["url"] as? String)?.hasPrefix("pmtiles://file:")==true)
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
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){client?.urlProtocol(self,didFailWithError:URLError(.timedOut))}
    override func stopLoading(){}
}
