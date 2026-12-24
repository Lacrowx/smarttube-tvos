import Foundation
import Testing

@testable import SmartTubeTV

@Suite("Activation code")
struct ActivationInfoTests {
    @Test("The approval page has the code filled in")
    func approvalPageHasTheCode() throws {
        let info = AuthService.ActivationInfo(
            userCode: "ABCD-1234",
            verificationURL: try #require(URL(string: "https://www.google.com/device")),
            expiresAt: .distantFuture)
        #expect(info.approvalURL.absoluteString == "https://www.google.com/device?user_code=ABCD-1234")
    }
}
