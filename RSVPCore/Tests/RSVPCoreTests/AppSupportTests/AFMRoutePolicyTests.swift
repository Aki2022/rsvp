import Testing
@testable import RSVPCore

@Suite("AFMRoutePolicy routing matrix")
struct AFMRoutePolicyTests {
    private static func decide(
        _ feature: PromptFeature,
        fits: Bool = true,
        cloudEnabled: Bool = true,
        macOS27: Bool = true,
        cloudAvailable: Bool = true
    ) -> AFMRouteDecision {
        AFMRoutePolicy.decide(
            feature: feature,
            fitsOnDevice: fits,
            cloudEnabled: cloudEnabled,
            isMacOS27OrLater: macOS27,
            cloudAvailable: cloudAvailable
        )
    }

    @Test(arguments: [
        (true, true, true, AFMRouteDecision.cloud),
        (true, true, false, .declinedDiagramCloudUnavailable),
        (true, false, true, .declinedDiagramCloudUnavailable),
        (false, true, true, .declinedDiagramCloudUnavailable),
        (false, false, false, .declinedDiagramCloudUnavailable),
    ])
    func diagramUsesCloudOnlyWhenEverythingIsAvailable(cloudEnabled: Bool, macOS27: Bool, cloudAvailable: Bool, expected: AFMRouteDecision) {
        let decision = Self.decide(.diagram, cloudEnabled: cloudEnabled, macOS27: macOS27, cloudAvailable: cloudAvailable)

        #expect(decision == expected)
    }

    @Test(arguments: [true, false])
    func diagramIgnoresWhetherTextFitsOnDevice(fits: Bool) {
        #expect(Self.decide(.diagram, fits: fits, cloudEnabled: false) == .declinedDiagramCloudUnavailable)
        #expect(Self.decide(.diagram, fits: fits) == .cloud)
    }

    @Test(arguments: [PromptFeature.summary, .quiz])
    func fittingTextStaysOnDeviceWhateverTheCloudState(feature: PromptFeature) {
        for cloudEnabled in [true, false] {
            for macOS27 in [true, false] {
                for cloudAvailable in [true, false] {
                    let decision = Self.decide(feature, fits: true, cloudEnabled: cloudEnabled, macOS27: macOS27, cloudAvailable: cloudAvailable)
                    #expect(decision == .onDevice)
                }
            }
        }
    }

    @Test(arguments: [PromptFeature.summary, .quiz])
    func oversizedTextGoesToCloudOnlyWhenFullyAvailable(feature: PromptFeature) {
        #expect(Self.decide(feature, fits: false) == .cloud)
        #expect(Self.decide(feature, fits: false, cloudEnabled: false) == .onDeviceChunked)
        #expect(Self.decide(feature, fits: false, macOS27: false) == .onDeviceChunked)
        #expect(Self.decide(feature, fits: false, cloudAvailable: false) == .onDeviceChunked)
    }

    @Test func fullMatrixNeverChunksDiagramsAndNeverSendsToCloudWithoutAllThreeConditions() {
        for feature in PromptFeature.allCases {
            for fits in [true, false] {
                for cloudEnabled in [true, false] {
                    for macOS27 in [true, false] {
                        for cloudAvailable in [true, false] {
                            let decision = Self.decide(feature, fits: fits, cloudEnabled: cloudEnabled, macOS27: macOS27, cloudAvailable: cloudAvailable)
                            let cloudUsable = cloudEnabled && macOS27 && cloudAvailable

                            if feature == .diagram {
                                #expect(decision != .onDeviceChunked)
                                #expect(decision != .onDevice)
                            }
                            if !cloudUsable {
                                #expect(decision != .cloud)
                            }
                        }
                    }
                }
            }
        }
    }
}
