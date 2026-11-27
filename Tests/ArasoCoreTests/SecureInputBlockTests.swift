import Foundation
import Testing
@testable import ArasoCore

@Suite struct SecureInputBlockTests {
    @Test func holderIsAnotherProcessThanTheOneInFront() {
        #expect(SecureInputBlock.holder(secureInput: true, owner: 51123, frontmost: 28899) == 51123)
    }

    /// The app in front holding it is its own password field at work, where Araso still gets keys.
    @Test func appInFrontIsNoHolder() {
        #expect(SecureInputBlock.holder(secureInput: true, owner: 96855, frontmost: 96855) == nil)
    }

    @Test func nothingWhenItIsOffOrUnowned() {
        #expect(SecureInputBlock.holder(secureInput: false, owner: 51123, frontmost: 28899) == nil)
        #expect(SecureInputBlock.holder(secureInput: true, owner: nil, frontmost: 28899) == nil)
    }

    @Test func noticeOnceAWhileForTheSameHolder() {
        var notice = SecureInputNotice(interval: 300)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let shown = [0, 299, 300].map { notice.shouldShow(holder: 51123, now: start.addingTimeInterval($0)) }
        #expect(shown == [true, false, true])
    }

    @Test func noticeAgainForAnotherHolderOrAfterARelease() {
        var notice = SecureInputNotice(interval: 300)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let holders: [Int32?] = [51123, 79101, nil, 79101]
        let shown = holders.enumerated().map { notice.shouldShow(holder: $1, now: start.addingTimeInterval(Double($0) * 10)) }
        #expect(shown == [true, true, false, true])
    }
}
