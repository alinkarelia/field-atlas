#if DEBUG
import Foundation

enum SurveyDebugFixtures {
    static func points(_ name:String)->[[Double]] {
        if name=="crossing"{return [[0,0],[40,40],[0,40],[40,0]]}
        if name=="gaps"{return [[0,0],[10,0],[40,5],[60,5]]}
        if name=="empty"{return []}
        // 263 synthetic fixes: square with a tiny loop at the beginning and an exact closing fix.
        var result:[[Double]]=[[0,0],[0.8,0.8],[0,0]]
        for i in 1...65{result.append([Double(i)*2,0.3*sin(Double(i))])}
        for i in 1...65{result.append([130+0.3*sin(Double(i)),Double(i)*2])}
        for i in 1...65{result.append([130-Double(i)*2,130+0.3*sin(Double(i))])}
        for i in 1...64{result.append([0.3*sin(Double(i)),130-Double(i)*2])}
        result.append([0,0]);return result
    }
}
#endif
