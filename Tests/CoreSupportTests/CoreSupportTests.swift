@testable import CoreSupport
import Dispatch
import Foundation
import Testing

struct CoreSupportTests {
    @Test func trimmingWhitespace() {
        #expect("  BonDriver_PT-T.dll\t".trimmingWhitespace() == "BonDriver_PT-T.dll")
        #expect("\u{3000}字幕\u{3000}".trimmingWhitespace() == "字幕") // ideographic space
        #expect(" a b ".trimmingWhitespace() == "a b")
        #expect("   ".trimmingWhitespace() == "")
        #expect("".trimmingWhitespace() == "")
        // Newlines are not whitespace here (as with CharacterSet.whitespaces).
        #expect("\nx\n".trimmingWhitespace() == "\nx\n")
        #expect(("= value " as Substring).dropFirst().trimmingWhitespace() == "value")
        // The same set as Foundation's CharacterSet.whitespaces, for every scalar.
        #if canImport(Darwin)
        for v in 0...0x10FFFF {
            guard let u = Unicode.Scalar(v) else { continue }
            #expect(u.isHorizontalWhitespace == CharacterSet.whitespaces.contains(u), "U+\(v.hex(4))")
        }
        #endif
    }

    @Test func hex() {
        #expect(0x1B.hex(2) == "1B")
        #expect(5.hex(2) == "05")
        #expect(UInt16(0x400).hex(4) == "0400")
        #expect(0x12345.hex(2) == "12345")
    }

    @Test func conditionTimesOutAndWakes() {
        let c = Condition()
        c.lock()
        let start = Date()
        #expect(!c.wait(until: Date(timeIntervalSinceNow: 0.05)))
        #expect(Date().timeIntervalSince(start) >= 0.04)
        c.unlock()

        nonisolated(unsafe) var ready = false
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            c.lock(); ready = true; c.signal(); c.unlock()
        }
        c.lock()
        let deadline = Date(timeIntervalSinceNow: 5)
        while !ready { if !c.wait(until: deadline) { break } }
        c.unlock()
        #expect(ready)
    }

    @Test func recursiveLockReenters() {
        let l = RecursiveLock()
        l.lock(); l.lock()
        l.unlock(); l.unlock()
    }

    @Test func workerThreadRunsAndKnowsItself() {
        let go = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var insideIsCurrent = false
        nonisolated(unsafe) var thread: WorkerThread?
        let t = WorkerThread(name: "a name longer than fifteen bytes", highPriority: true) {
            go.wait() // until `thread` is set
            insideIsCurrent = thread?.isCurrent ?? false
            done.signal()
        }
        thread = t
        t.start()
        #expect(!t.isCurrent)
        go.signal()
        #expect(done.wait(timeout: .now() + 5) == .success)
        #expect(insideIsCurrent)
    }

    @Test func sleepWaits() {
        let start = Date()
        WorkerThread.sleep(seconds: 0.03)
        #expect(Date().timeIntervalSince(start) >= 0.025)
        WorkerThread.sleep(seconds: 0) // returns at once
    }
}
