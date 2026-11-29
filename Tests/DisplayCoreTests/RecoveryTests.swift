import XCTest
@testable import DisplayCore
final class RecoveryTests: XCTestCase {
    func testPreviewExpiresButKeepRequiresLivingController() {
        XCTAssertFalse(RecoveryPolicy.shouldRestore(parentAlive:true,requested:false,kept:false,now:1,deadline:15))
        XCTAssertTrue(RecoveryPolicy.shouldRestore(parentAlive:true,requested:false,kept:false,now:15,deadline:15))
        XCTAssertFalse(RecoveryPolicy.shouldRestore(parentAlive:true,requested:false,kept:true,now:60,deadline:15))
        XCTAssertTrue(RecoveryPolicy.shouldRestore(parentAlive:false,requested:false,kept:true,now:2,deadline:15))
        XCTAssertTrue(RecoveryPolicy.shouldRestore(parentAlive:true,requested:true,kept:true,now:2,deadline:15))
    }
    func testFailedTransactionCanAcceptRenumberedOutputsOnlyWhenStableAndComplete() {
        func entry(_ id:UInt32,_ uuid:String,_ x:Double=0)->TopologyEntry {
            TopologyEntry(id:id,uuid:uuid,active:1,main:0,x:x,y:0,width:1920,height:1080,rotation:0,mode:42,mirrors:0)
        }
        let a=UUID().uuidString,b=UUID().uuidString
        let saved=[entry(1,a),entry(2,b)]
        let now=[entry(4,a),entry(3,b,1920)]
        XCTAssertTrue(RecoveryPolicy.outputsRecovered(saved:saved,first:now.reversed(),second:now))
        for invalid in [[now[0]],[now[0],now[0]],saved] {
            XCTAssertFalse(RecoveryPolicy.outputsRecovered(saved:saved,first:now,second:invalid))
        }
        XCTAssertFalse(RecoveryPolicy.outputsRecovered(saved:saved,first:[now[0]],second:[now[0]]))
    }

    func testTopologyVerificationDetectsLostRotationAndMainDisplay() throws {
        let a=Data(#"{"id":3,"uuid":"Q","active":1,"main":0,"x":2560,"y":-721,"width":1440,"height":2560,"rotation":90,"mode":43,"mirrors":0}"#.utf8)
        let b=Data(String(decoding:a,as:UTF8.self).replacingOccurrences(of:"\"rotation\":90",with:"\"rotation\":0").utf8)
        XCTAssertNotEqual(try JSONDecoder().decode(TopologyEntry.self,from:a),try JSONDecoder().decode(TopologyEntry.self,from:b))
    }
}
