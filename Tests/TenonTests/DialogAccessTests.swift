// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
#if DEBUG
import Foundation
import Testing
@testable import Tenon

@MainActor
private final class SimulatedAccess {
    var trusted = false
    var requests = 0
    var resets = 0
    var resetSucceeds = true

    var client: DialogAccess {
        DialogAccess(isTrusted: { self.trusted }, request: { self.requests += 1 }, reset: {
            self.resets += 1
            return self.resetSucceeds
        })
    }
}

@MainActor
private func withAccessModel(_ check: (Model, SimulatedAccess) async -> Void) async {
    let domain = "local.tenon.test.\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let access = SimulatedAccess()
    let model = Model(preferences: preferences, dialogAccess: access.client)
    model.setLanguage(.chinese)
    model.preparePreview([], authorized: false)
    await check(model, access)
}

@MainActor
@Test func grantAndRevocationUpdateBothGuardsWithoutPrompting() async {
    await withAccessModel { model, access in
        #expect(model.needsDialogAccess)
        access.trusted = true
        model.refreshDialogAccess()
        #expect(!model.needsDialogAccess)
        #expect(model.finderStatus == "待命" && model.utilityStatus == "待命")
        model.refreshDialogAccess()
        #expect(model.activity.count == 1)

        access.trusted = false
        model.refreshDialogAccess()
        #expect(model.needsDialogAccess && model.alertActive && model.notice != nil)
        #expect(model.finderStatus == "权限未生效" && model.utilityStatus == "权限未生效")
        model.confirmAccessReset = true
        access.trusted = true
        model.refreshDialogAccess()
        #expect(!model.needsDialogAccess && !model.confirmAccessReset)
        #expect(!model.alertActive && model.notice == nil)
        #expect(access.requests == 0 && access.resets == 0)
    }
}

@MainActor
@Test func permissionActionsRecheckBeforePromptingOrResetting() async {
    await withAccessModel { model, access in
        access.trusted = true
        await model.resetDialogAccess()
        #expect(!model.needsDialogAccess && access.resets == 0)
        access.trusted = false
        model.refreshDialogAccess()
        access.trusted = true
        model.requestDialogAccess()
        #expect(!model.needsDialogAccess && access.requests == 0)
    }
}

@MainActor
@Test func onlySystemTrustRestoresProtectionAfterReset() async {
    await withAccessModel { model, access in
        access.resetSucceeds = false
        await model.resetDialogAccess()
        #expect(model.isError && model.needsDialogAccess && access.requests == 0)
        access.resetSucceeds = true
        await model.resetDialogAccess()
        #expect(access.resets == 2 && access.requests == 1)
        #expect(model.needsDialogAccess && !model.resettingAccess)
        #expect(model.notice == nil && !model.isError)
        access.trusted = true
        model.refreshDialogAccess()
        #expect(!model.needsDialogAccess && model.notice == nil)
    }
}

@MainActor
@Test func restoredAccessKeepsUnrelatedErrorsVisible() async {
    await withAccessModel { model, access in
        model.testVerifier = { _, finish in finish(false) }
        model.setFinderGuard(false)
        let previous = model.notice
        access.trusted = true
        model.refreshDialogAccess()
        #expect(previous != nil && model.notice == previous && model.isError)
    }
}

@MainActor
@Test func disablingOneGuardPreservesChecksForTheOther() async {
    await withAccessModel { model, access in
        model.testVerifier = { _, finish in finish(true) }
        model.setFinderGuard(false)
        #expect(model.needsDialogAccess && model.finderStatus == "未开启")
        model.setFeature(.diskUtility, to: false)
        #expect(!model.needsDialogAccess)
        model.requestDialogAccess()
        await model.resetDialogAccess()
        #expect(access.requests == 0 && access.resets == 0)
        model.setFinderGuard(true)
        #expect(model.needsDialogAccess && model.utilityStatus == "未开启")
        access.trusted = true
        model.refreshDialogAccess()
        #expect(!model.needsDialogAccess && model.finderStatus == "待命")
    }
}
#endif
