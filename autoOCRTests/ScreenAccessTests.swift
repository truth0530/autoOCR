import ScreenCaptureKit
import Testing
@testable import autoOCR

struct ScreenAccessTests {
    @Test func missingPermissionDoesNotPromptOnChecks() {
        var access = ScreenAccess()
        for _ in 0..<5 { access.observe(false) }
        #expect(access.blocked && access.canRequest && !access.requested)
        let initial = access.beginRequest(); #expect(initial)
        for _ in 0..<5 {
            access.observe(false)
            let repeated = access.beginRequest(); #expect(!repeated)
        }
        access.observe(true)
        #expect(!access.blocked && !access.canRequest)
    }

    @Test func grantedAccessNeedsNoNewRequest() {
        var access = ScreenAccess()
        access.observe(true)
        let repeated = access.beginRequest(); #expect(!repeated)
        #expect(!access.blocked)
    }

    @Test func streamDenialStopsRecoveryEvenWithStalePreflight() {
        var access = ScreenAccess()
        access.deny()
        access.observe(true)
        #expect(access.blocked && !access.canRequest)
        access.observe(true, explicit: true)
        #expect(!access.blocked)
        let kind = CaptureStopKind.classify(domain: SCStreamErrorDomain,
                                             code: SCStreamError.Code.userDeclined.rawValue)
        #expect(kind == .accessDenied)
        #expect(!kind.restartsAutomatically)
    }

    @Test func unrelatedErrorsDoNotAskForPermission() {
        #expect(CaptureStopKind.classify(domain: SCStreamErrorDomain,
                     code: SCStreamError.Code.failedToStart.rawValue) != .accessDenied)
        #expect(CaptureStopKind.classify(domain: "other",
                     code: SCStreamError.Code.userDeclined.rawValue) != .accessDenied)
    }
}
