import XCTest
import CryptoKit
import FieldCore
@testable import FieldAtlas

/// Controlled HTTP transport; the payload is the real pinned world PMTiles file.
/// This verifies recovery/storage, not availability of the live website or city coverage.
final class MapDownloadTests:XCTestCase {
    @MainActor func testInterruptedDownloadResumesAndVerifiedMapSurvivesRelaunch()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let payload=try Data(contentsOf:XCTUnwrap(Bundle.main.url(forResource:"world-overview",withExtension:"pmtiles")))
        let sha=SHA256.hash(data:payload).map{String(format:"%02x",$0)}.joined()
        let fields:[String:Any]=["id":"controlled-download","title":"Контрольная подложка","revision":"1","dataDate":"test","bounds":[-180,-85,180,85],"bytes":payload.count,"sha256":sha,"url":"https://archiverf.ru/api/maps/files/"+sha+".pmtiles","maxZoom":3,"detail":"HTTP fixture; real pinned PMTiles bytes"]
        let package=try JSONDecoder().decode(MapPackage.self,from:JSONSerialization.data(withJSONObject:fields))
        _ = try package.validated()
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[ResumableMapProtocol.self]
        let session=URLSession(configuration:config);defer{session.invalidateAndCancel()}
        ResumableMapProtocol.reset()
        let maps=MapPackageStore(session:session,monitorNetwork:false,online:false);maps.load(root:root)
        let directory=root.appendingPathComponent("map-library")
        try payload.prefix(1024).write(to:directory.appendingPathComponent(sha+".part"))
        maps.start(package)
        for _ in 0..<200{if !maps.busy{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertFalse(maps.busy);XCTAssertTrue(maps.isCurrent(package),maps.message)
        XCTAssertTrue(ResumableMapProtocol.ranges().first?.hasPrefix("bytes=1024-")==true)
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(maps.localURL(package))),payload)
        let restarted=MapPackageStore(session:session,monitorNetwork:false,online:true);restarted.load(root:root)
        for _ in 0..<200{if restarted.checking.isEmpty{break};try await Task.sleep(for:.milliseconds(25))}
        XCTAssertTrue(restarted.isCurrent(package));XCTAssertEqual(restarted.installed[package.id]?.sha256,sha)
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(restarted.localURL(package))),payload)
        XCTAssertTrue(restarted.packages.contains(where:{$0.id==package.id}),"A verified downloaded map must remain discoverable when the online catalog changes")
        restarted.select(package);XCTAssertTrue(restarted.offlineReady);XCTAssertEqual(restarted.activeMapName,package.title)
    }
}

private final class ResumableMapProtocol:URLProtocol {
    private static let lock=NSLock()
    private static var requests:[String]=[]
    static func reset(){lock.lock();requests=[];lock.unlock()}
    static func ranges()->[String]{lock.lock();defer{lock.unlock()};return requests}
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){
        do{
            guard let range=request.value(forHTTPHeaderField:"Range"),range.hasPrefix("bytes="),let url=request.url,
                  let source=Bundle.main.url(forResource:"world-overview",withExtension:"pmtiles") else{throw URLError(.badServerResponse)}
            let values=range.dropFirst(6).split(separator:"-").compactMap{Int($0)},data=try Data(contentsOf:source)
            guard values.count==2,values[0]>=0,values[1]>=values[0],values[1]<data.count else{throw URLError(.badServerResponse)}
            Self.lock.lock();Self.requests.append(range);Self.lock.unlock()
            let bytes=data.subdata(in:values[0]..<(values[1]+1))
            let response=HTTPURLResponse(url:url,statusCode:206,httpVersion:"HTTP/1.1",headerFields:["Content-Range":"bytes \(values[0])-\(values[1])/\(data.count)","Content-Length":"\(bytes.count)","Content-Type":"application/vnd.pmtiles"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:bytes);client?.urlProtocolDidFinishLoading(self)
        }catch{client?.urlProtocol(self,didFailWithError:error)}
    }
    override func stopLoading(){}
}
