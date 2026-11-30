import Foundation

/// A measurement is evidence. Validation never discards it or invents a replacement perimeter.
public struct SurveyProblem: Equatable, Identifiable {
    public var id: String
    public var title: String
    public var edges: [Int]
    public init(_ id:String,_ title:String,edges:[Int]=[]) { self.id=id;self.title=title;self.edges=edges }
}

public struct SurveyAnalysis: Equatable {
    public var points:[[Double]]
    public var problems:[SurveyProblem]
    public var isBoundary:Bool
    public var canConfirm:Bool { problems.isEmpty }
    public var area:Double? { isBoundary && canConfirm ? Geometry.area(points):nil }
    public var highlightedSegments:[[[Double]]] {
        Array(Set(problems.flatMap(\.edges))).sorted().compactMap { i in
            guard points.indices.contains(i),points.count>1 else{return nil}
            return [points[i],points[(i+1)%points.count]]
        }
    }
}

public enum SurveyGeometry {
    public static func distance(_ a:[Double],_ b:[Double])->Double { hypot(a[0]-b[0],a[1]-b[1]) }
    public static func normalized(_ input:[[Double]],closed:Bool)->[[Double]] {
        // Normalize representation only, never remove a malformed coordinate silently.
        guard input.allSatisfy({$0.count==2 && $0.allSatisfy(\.isFinite)}) else{return input}
        var points:[[Double]]=[]
        for p in input where points.last.map({distance($0,p)>0.001}) ?? true { points.append(p) }
        if closed,points.count>1,distance(points[0],points.last!)<=0.001 { points.removeLast() }
        return points
    }
    public static func analyze(_ input:[[Double]],closed:Bool)->SurveyAnalysis {
        let p=normalized(input,closed:closed)
        var issues:[SurveyProblem]=[]
        guard p.count<=10000 else{return SurveyAnalysis(points:p,problems:[.init("limit","Слишком длинный контур. Разделите его на части; исходник сохранён.")],isBoundary:closed)}
        guard p.allSatisfy({$0.count==2 && $0.allSatisfy(\.isFinite) && $0.allSatisfy({abs($0)<=20_000_000})}) else {
            return SurveyAnalysis(points:p,problems:[.init("coordinates","Есть повреждённая координата. Исходник сохранён.")],isBoundary:closed)
        }
        guard p.count >= (closed ? 3:2) else {
            return SurveyAnalysis(points:p,problems:[.init("few","Для \(closed ? "границы нужны три разных угла":"линии нужны две разные точки"). Обход уже можно сохранить как черновик.")],isBoundary:closed)
        }
        if closed {
            let count=p.count
            let boxes=p.indices.map{EdgeBounds(p[$0],p[($0+1)%count])}
            let index=EdgeIndex(Array(p.indices),boxes:boxes)
            for i in 0..<count {
                let n=(i+1)%count
                if distance(p[i],p[n])<0.05 { issues.append(.init("short-\(i)","Две соседние точки почти совпадают.",edges:[i])) }
                _ = index.visit(boxes[i]) { j in
                    guard j>i,j != n,!(i==0 && j==count-1) else{return true}
                    let k=(j+1)%count
                    if intersects(p[i],p[n],p[j],p[k]) {
                        issues.append(.init("cross-\(i)-\(j)","Пересечение у участков \(i+1) и \(j+1).",edges:[i,j]))
                    }
                    return issues.count<24
                }
                if issues.count>=24 { break }
            }
            if Geometry.area(p)<=0.1 { issues.append(.init("area","Точки пока не образуют площадь.")) }
        }
        return SurveyAnalysis(points:p,problems:issues,isBoundary:closed)
    }
    private struct EdgeBounds {
        let lowX:Double,highX:Double,lowY:Double,highY:Double
        init(_ a:[Double],_ b:[Double]){lowX=min(a[0],b[0]);highX=max(a[0],b[0]);lowY=min(a[1],b[1]);highY=max(a[1],b[1])}
        init(_ indices:[Int],boxes:[EdgeBounds]){
            lowX=indices.map{boxes[$0].lowX}.min()!;highX=indices.map{boxes[$0].highX}.max()!
            lowY=indices.map{boxes[$0].lowY}.min()!;highY=indices.map{boxes[$0].highY}.max()!
        }
        func overlaps(_ b:EdgeBounds)->Bool{lowX<=b.highX+1e-8 && b.lowX<=highX+1e-8 && lowY<=b.highY+1e-8 && b.lowY<=highY+1e-8}
    }
    /// Bounding-box hierarchy avoids testing every pair of edges on long walks.
    /// It only prunes disjoint boxes; the exact crossing predicate is unchanged.
    private final class EdgeIndex {
        let bounds:EdgeBounds
        let edges:[Int]
        let left:EdgeIndex?,right:EdgeIndex?
        init(_ indices:[Int],boxes:[EdgeBounds]){
            let box=EdgeBounds(indices,boxes:boxes);bounds=box
            if indices.count<=8{edges=indices;left=nil;right=nil}
            else{
                edges=[];let x=box.highX-box.lowX>=box.highY-box.lowY
                let sorted=indices.sorted{a,b in x ? boxes[a].lowX+boxes[a].highX<boxes[b].lowX+boxes[b].highX:boxes[a].lowY+boxes[a].highY<boxes[b].lowY+boxes[b].highY}
                let middle=sorted.count/2
                left=EdgeIndex(Array(sorted[..<middle]),boxes:boxes);right=EdgeIndex(Array(sorted[middle...]),boxes:boxes)
            }
        }
        func visit(_ box:EdgeBounds,_ body:(Int)->Bool)->Bool{
            guard bounds.overlaps(box) else{return true}
            for edge in edges{if !body(edge){return false}}
            if let left,!left.visit(box,body){return false}
            if let right,!right.visit(box,body){return false}
            return true
        }
    }
    private static func intersects(_ a:[Double],_ b:[Double],_ c:[Double],_ d:[Double])->Bool {
        let e=1e-8
        guard max(min(a[0],b[0]),min(c[0],d[0]))<=min(max(a[0],b[0]),max(c[0],d[0]))+e,
              max(min(a[1],b[1]),min(c[1],d[1]))<=min(max(a[1],b[1]),max(c[1],d[1]))+e else{return false}
        func cross(_ p:[Double],_ q:[Double],_ r:[Double])->Double {(q[0]-p[0])*(r[1]-p[1])-(q[1]-p[1])*(r[0]-p[0])}
        let x=cross(a,b,c),y=cross(a,b,d),u=cross(c,d,a),v=cross(c,d,b)
        return ((x<=e && y >= -e)||(y<=e && x >= -e)) && ((u<=e && v >= -e)||(v<=e && u >= -e))
    }
    /// Explicit preview only. No convex hull, loop deletion or conversion of a bow tie to a filled polygon.
    public static func simplified(_ input:[[Double]],tolerance:Double,closed:Bool,preserveEndpoint:Bool=false)->[[Double]] {
        let p=normalized(input,closed:closed)
        func preservingEndpoint(_ result:[[Double]])->[[Double]]{
            guard closed,preserveEndpoint,let last=input.last,let end=result.last,last.count==2,end.count==2,last.allSatisfy(\.isFinite),distance(last,end)>0.001 else{return result}
            return result+[last]
        }
        guard p.count>3,p.allSatisfy({$0.count==2 && $0.allSatisfy(\.isFinite)}),tolerance.isFinite,tolerance>0 else{return preservingEndpoint(p)}
        if !closed {return simplifyOpen(p,tolerance:tolerance)}
        let far=p.indices.max(by:{distance(p[0],p[$0])<distance(p[0],p[$1])}) ?? 0
        guard far>0 else{return preservingEndpoint(p)}
        let a=simplifyOpen(Array(p[0...far]),tolerance:tolerance)
        let b=simplifyOpen(Array(p[far...])+[p[0]],tolerance:tolerance)
        let result=Array(a.dropLast())+Array(b.dropLast())
        // A ring representation may omit its closing fix. An editable GPS
        // measurement must retain the actual endpoint, or a fully walked edge
        // would incorrectly become a long, unmeasured closing gap.
        return preservingEndpoint(result.count>=3 ? result:p)
    }
    private static func simplifyOpen(_ p:[[Double]],tolerance:Double)->[[Double]] {
        guard p.count>2 else{return p}
        var keep:Set<Int>=[0,p.count-1],stack=[(0,p.count-1)]
        while let (first,last)=stack.popLast() {
            guard last>first+1 else{continue}
            var maxDistance=tolerance,index:Int?
            let a=p[first],b=p[last],dx=b[0]-a[0],dy=b[1]-a[1],length=dx*dx+dy*dy
            for i in (first+1)..<last {
                let t=length>0 ? max(0,min(1,((p[i][0]-a[0])*dx+(p[i][1]-a[1])*dy)/length)):0
                let d=hypot(p[i][0]-a[0]-t*dx,p[i][1]-a[1]-t*dy)
                if d>maxDistance {maxDistance=d;index=i}
            }
            if let i=index {keep.insert(i);stack.append((first,i));stack.append((i,last))}
        }
        return keep.sorted().map{p[$0]}
    }
}

public extension Observation {
    var isSurvey:Bool { ["boundary","road","path"].contains(kind) }
    var isConfirmedBoundary:Bool { kind=="boundary" && status=="complete" && (surveyState==nil || surveyState=="confirmed") }
    var surveyDisplayParts:[[[Double]]] {
        isConfirmedBoundary || segments.isEmpty ? [points]:segments
    }
}
