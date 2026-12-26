import Testing
@testable import GustaveCore

@Test func beforeChosenAppsTrustMeansEveryApp() {
    #expect(AccessScope(trusted: true, trustedForAllApps: nil) == .allApps)
    #expect(AccessScope(trusted: false, trustedForAllApps: nil) == .none)
}

@Test func chosenAppsAreToldFromAllApps() {
    #expect(AccessScope(trusted: true, trustedForAllApps: true) == .allApps)
    #expect(AccessScope(trusted: true, trustedForAllApps: false) == .chosenApps)
    #expect(AccessScope(trusted: false, trustedForAllApps: false) == .none)
    #expect(AccessScope.chosenApps.isGranted)
    #expect(!AccessScope.none.isGranted)
}

@Test func lessAccessIsOfferedOnceAndOnlyWhereItExists() {
    #expect(AccessScope.allApps.shouldOfferLess(canChooseApps: true, wasOffered: false))
    #expect(!AccessScope.allApps.shouldOfferLess(canChooseApps: true, wasOffered: true))
    #expect(!AccessScope.allApps.shouldOfferLess(canChooseApps: false, wasOffered: false))
    #expect(!AccessScope.chosenApps.shouldOfferLess(canChooseApps: true, wasOffered: false))
    #expect(!AccessScope.none.shouldOfferLess(canChooseApps: true, wasOffered: false))
}

@Test func chosenAppsGetOneScrollTapEach() {
    #expect(ScrollTapTarget.targets(scope: .allApps, allowedPIDs: []) == [.everyApp])
    #expect(ScrollTapTarget.targets(scope: .chosenApps, allowedPIDs: [10, 11]) == [.app(10), .app(11)])
    #expect(ScrollTapTarget.targets(scope: .chosenApps, allowedPIDs: []).isEmpty)
    #expect(ScrollTapTarget.targets(scope: .none, allowedPIDs: [10]).isEmpty)
}

@Test func tapRecoveryGivesUpOnARefusalAndForgetsOldOnes() {
    var recovery = TapRecovery()
    let answers = [100.0, 100, 100, 101, 111].map { recovery.shouldRecover(now: $0) }
    #expect(answers == [true, true, true, false, true])
}
