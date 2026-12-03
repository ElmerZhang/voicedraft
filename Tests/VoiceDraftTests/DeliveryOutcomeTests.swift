import XCTest
@testable import VoiceDraft
import VoiceDraftCore

/// A take returns to idle once Command-V is queued; the receipt outcome arrives
/// later and may only update the status of the run that sent it.
final class DeliveryOutcomeTests: XCTestCase {
    func testOutcomeForTheCurrentRunSetsTheFinalStatus() async {
        await MainActor.run {
            let state = AppState(preview: true)
            let id = state.generation
            state.applyDeliveryOutcome(.confirmed, id: id)
            XCTAssertEqual(state.status, "Text inserted")
            state.applyDeliveryOutcome(.sentToTerminal, id: id)
            XCTAssertEqual(state.status, "Paste sent to terminal")
            state.applyDeliveryOutcome(.sentWithoutConfirmation, id: id)
            XCTAssertEqual(state.status, "Paste sent · check the input field")
        }
    }

    func testStaleOutcomeIsIgnoredAfterANewerRunOrCancel() async {
        await MainActor.run {
            let state = AppState(preview: true)
            let stale = state.generation
            state.cancel()
            XCTAssertNotEqual(state.generation, stale)
            XCTAssertEqual(state.status, "Cancelled")
            state.applyDeliveryOutcome(.confirmed, id: stale)
            XCTAssertEqual(state.status, "Cancelled", "a late receipt must not overwrite a newer run's status")
        }
    }

    /// Paste unless proven otherwise: an opaque target cannot confirm the paste,
    /// so the result card stays up as the copy fallback and keeps its status.
    func testOpaquePasteKeepsTheResultCardAndItsStatus() async {
        await MainActor.run {
            let state = AppState(preview: true)
            var shown = 0, hidden = 0
            state.showHUD = { shown += 1 }; state.hideHUD = { hidden += 1 }
            let id = state.generation
            state.presentQueuedPaste("Synthetic dictation", offerCopy: true)
            XCTAssertEqual(state.hudKind, .result)
            XCTAssertEqual(state.hudText, "Synthetic dictation")
            XCTAssertEqual(state.status, "Paste sent · copy here if nothing appeared")
            XCTAssertTrue(state.hudPasteSent)
            XCTAssertEqual(shown, 1); XCTAssertEqual(hidden, 0)
            state.applyDeliveryOutcome(.sentWithoutConfirmation, id: id, offerCopy: true)
            XCTAssertEqual(state.status, "Paste sent · copy here if nothing appeared")
            XCTAssertTrue(state.hudPasteSent)
            XCTAssertTrue(state.handleEscape(hudVisible: true), "Escape closes the card")
            XCTAssertEqual(hidden, 1)
        }
    }

    @MainActor
    func testDirectPasteClosesAnExistingOpaquePasteCard() {
        let state = AppState(preview: true)
        state.presentQueuedPaste("First take", offerCopy: true, bundleID: "example.editor")
        var hidden = false
        state.hideHUD = { hidden = true }
        state.showHUD = { XCTFail("Re-inserting should not open the copy card") }

        state.presentDirectPaste()

        XCTAssertTrue(hidden)
        XCTAssertEqual(state.hudKind, .compact)
        XCTAssertNil(state.pasteConfirmationApp)
        XCTAssertEqual(state.status, "Paste sent · check the input field")
    }

    @MainActor
    func testBlockedInsertLastShortcutShowsOnlyTheError() async {
        let state = AppState(preview: true)
        let notice = expectation(description: "Insertion failure notice")
        state.showHUD = { notice.fulfill() }
        state.result = "Synthetic dictation"
        state.shortcutEvent(.insertLast, down: false)
        await fulfillment(of: [notice], timeout: 3)
        XCTAssertEqual(state.hudKind, .notice)
        XCTAssertTrue(state.hudText.isEmpty)
        XCTAssertFalse(state.error.isEmpty)
        XCTAssertEqual(state.result, "Synthetic dictation")
    }

    func testCopyFallbackAfterPostingWithUnrecognizedFocus() {
        let outcome = Task { TextInsertionOutcome.sentWithoutConfirmation }
        func delivery(editable: Bool, opaque: Bool = false, keyboard: Bool = false, secure: Bool = false) -> TextInsertionDelivery {
            let target = InputTarget(pid: 10, name: "Test", element: nil, window: nil, range: nil,
                selection: "", value: nil, secure: secure, editable: editable, keyboardSurface: keyboard,
                opaqueApplication: opaque)
            return TextInsertionDelivery(outcome: outcome, target: target)
        }
        XCTAssertTrue(TextInsertionDelivery(outcome: outcome, target: nil).needsCopyFallback)
        XCTAssertTrue(delivery(editable: false).needsCopyFallback) // e.g. Muse reporting AXButton.
        XCTAssertTrue(delivery(editable: false, secure: true).needsCopyFallback)
        XCTAssertTrue(delivery(editable: true, opaque: true, keyboard: true).needsCopyFallback)
        XCTAssertFalse(delivery(editable: true).needsCopyFallback)
        XCTAssertFalse(delivery(editable: true, keyboard: true).needsCopyFallback)
    }

    func testWritableOrTerminalPasteHidesTheHUD() async {
        await MainActor.run {
            let state = AppState(preview: true)
            var shown = 0, hidden = 0
            state.showHUD = { shown += 1 }; state.hideHUD = { hidden += 1 }
            let id = state.generation
            state.presentQueuedPaste("Synthetic dictation", offerCopy: false)
            XCTAssertEqual(state.hudKind, .compact)
            XCTAssertFalse(state.hudPasteSent)
            XCTAssertEqual(shown, 0); XCTAssertEqual(hidden, 1)
            state.applyDeliveryOutcome(.sentWithoutConfirmation, id: id, offerCopy: false)
            XCTAssertEqual(state.status, "Paste sent · check the input field")
        }
    }
}
