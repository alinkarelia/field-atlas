import XCTest
import CryptoKit
import MapLibre
import FieldCore
@testable import FieldAtlas

final class MapImportTests:XCTestCase {
    @MainActor private func fixture()throws->(URL,URL,MapPackage,Data){
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library=root.appendingPathComponent("map-library")
        try FileManager.default.createDirectory(at:library,withIntermediateDirectories:true)
        let data=try Data(contentsOf:XCTUnwrap(Bundle.main.url(forResource:"world-overview",withExtension:"pmtiles")))
        let sha=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        let fields:[String:Any]=["id":"import-fixture","title":"Проверка импорта","revision":"1","dataDate":"test","bounds":[28,60,38,67],"bytes":data.count,"sha256":sha,"url":"https://archiverf.ru/api/maps/files/"+sha+".pmtiles","maxZoom":3,"detail":"Controlled import; world overview bytes"]
        let package=try JSONDecoder().decode(MapPackage.self,from:JSONSerialization.data(withJSONObject:fields))
        try JSONSerialization.data(withJSONObject:["schemaVersion":1,"revision":"test","packages":[fields]]).write(to:library.appendingPathComponent("catalog.json"))
        let source=root.appendingPathComponent("Renamed-by-file-provider.pmtiles");try data.write(to:source)
        return(root,source,package,data)
    }
    @MainActor func testImportFromFilesPreservesOriginalAndWorksAfterRelaunch()async throws{
        let (root,source,package,data)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let maps=MapPackageStore(monitorNetwork:false,online:false);maps.load(root:root);maps.importFile(source)
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertFalse(maps.busy);XCTAssertTrue(maps.isCurrent(package),maps.message)
        XCTAssertEqual(try Data(contentsOf:source),data,"The file provider's original is never moved or removed")
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(maps.localURL(package))),data)
        let restarted=MapPackageStore(monitorNetwork:false,online:false);restarted.load(root:root)
        for _ in 0..<200{if restarted.checking.isEmpty{break};try await Task.sleep(for:.milliseconds(25))}
        restarted.select(package);XCTAssertTrue(restarted.offlineReady);XCTAssertTrue(restarted.isCurrent(package))
    }
    @MainActor func testDamagedFileCannotReplaceVerifiedMap()async throws{
        let (root,source,package,data)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let maps=MapPackageStore(monitorNetwork:false,online:false);maps.load(root:root);maps.importFile(source)
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        var damaged=data;damaged[150] ^= 1;try damaged.write(to:source)
        maps.importFile(source)
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertTrue(maps.message.contains("не прошёл проверку"));XCTAssertTrue(maps.isCurrent(package))
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(maps.localURL(package))),data)
        let leftovers=try FileManager.default.contentsOfDirectory(atPath:root.appendingPathComponent("map-library").path).filter{$0.hasPrefix("import-")}
        XCTAssertTrue(leftovers.isEmpty)
    }
    @MainActor func testUnknownAndCancelledImportsLeaveExistingDataAlone()async throws{
        let (root,source,package,_)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let maps=MapPackageStore(monitorNetwork:false,online:false);maps.load(root:root)
        maps.importFile(source);maps.pause()
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertFalse(maps.isCurrent(package));XCTAssertTrue(maps.message.contains("отменён"))
        try Data("not a map".utf8).write(to:source);maps.importFile(source)
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertTrue(maps.message.contains("не совпадает"),maps.message);XCTAssertFalse(maps.isCurrent(package))
    }
    func testMapRequestsIdentifyTheAppAndRespectHTTPFreshness(){
        MapNetworking.configure()
        let request=NSMutableURLRequest(url:URL(string:"https://tile.openstreetmap.org/12/2400/1160.png")!)
        request.setValue("GenericSDK",forHTTPHeaderField:"User-Agent")
        let result=MapNetworking.shared.willSend(request)
        XCTAssertEqual(result.value(forHTTPHeaderField:"User-Agent"),MapNetworking.userAgent)
        XCTAssertNil(result.value(forHTTPHeaderField:"Cache-Control"));XCTAssertNil(result.value(forHTTPHeaderField:"Pragma"))
        XCTAssertEqual(MLNNetworkConfiguration.sharedManager.sessionConfiguration.requestCachePolicy,.useProtocolCachePolicy)
        XCTAssertTrue(MapNetworking.shared.responds(to:NSSelectorFromString("willSendRequest:")))
    }
}
