import Foundation

/// A framework callback may arrive late, twice, or never. Only the current
/// request can finish; a previous session must never stop a new camera session.
@MainActor final class CaptureCompletionDeadline {
    private var active:UUID?
    private var timer:Task<Void,Never>?
    func begin(seconds:Double=12,onTimeout:@escaping()->Void)->UUID {
        cancel()
        let token=UUID();active=token
        timer=Task{[weak self] in
            do{try await Task.sleep(for:.seconds(seconds))}catch{return}
            guard let self,self.active==token else{return}
            self.active=nil;self.timer=nil;onTimeout()
        }
        return token
    }
    @discardableResult func complete(_ token:UUID)->Bool {
        guard active==token else{return false}
        cancel();return true
    }
    func cancel(){active=nil;timer?.cancel();timer=nil}
}
