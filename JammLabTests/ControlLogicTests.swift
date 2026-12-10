import AppKit
import XCTest
@testable import JammLab

final class ControlLogicTests: XCTestCase {
    @MainActor
    func testNumberFieldEmitsOneDragLifecycleAndIgnoresClicks() throws {
        let field = AbletonNumberFieldNSView()
        field.configure(value: 60, configuration: .init(minValue: 40, maxValue: 240,
            defaultValue: 120, step: 1, sensitivity: 1, precision: 0),
            colors: .default, isEnabled: true, accessibilityLabel: "Tempo")
        var events: [String] = []
        field.onNumberEditingChanged = { events.append($0 ? "begin" : "end") }
        field.onValueChanged = { events.append(String(Int($0))) }
        func mouse(_ type: NSEvent.EventType, _ y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: 0, y: y),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        field.mouseDown(with: try mouse(.leftMouseDown, 0))
        field.mouseDragged(with: try mouse(.leftMouseDragged, 1))
        field.mouseUp(with: try mouse(.leftMouseUp, 1))
        XCTAssertTrue(events.isEmpty)
        field.mouseDown(with: try mouse(.leftMouseDown, 0))
        field.configure(value: 100, configuration: .init(minValue: 40, maxValue: 240,
            defaultValue: 120, step: 1, sensitivity: 1, precision: 0),
            colors: .default, isEnabled: true, accessibilityLabel: "Tempo")
        field.mouseDragged(with: try mouse(.leftMouseDragged, 30))
        field.mouseDragged(with: try mouse(.leftMouseDragged, 60))
        field.mouseUp(with: try mouse(.leftMouseUp, 60))
        XCTAssertEqual(events, ["begin", "130", "160", "end"])
    }

    @MainActor
    func testNumberFieldEndsKeyboardEditsWithoutWritingCancelledOrInvalidInput() throws {
        let field = AbletonNumberFieldNSView()
        field.configure(value: 300, configuration: .init(minValue: 40, maxValue: 240,
            defaultValue: 120, step: 1, precision: 1),
            colors: .default, isEnabled: true, accessibilityLabel: "Tempo")
        var events: [String] = []
        field.onNumberEditingChanged = { events.append($0 ? "begin" : "end") }
        field.onValueChanged = { events.append(String(Int($0))) }
        func key(_ text: String, _ code: UInt16) throws {
            field.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code)))
        }
        try key("8", 28)
        try key("", 53)
        try key(".", 47)
        try key("", 36)
        try key("85", 28)
        XCTAssertTrue(field.resignFirstResponder())
        XCTAssertEqual(events, ["begin", "end", "begin", "end", "begin", "85", "end"])
    }

    func testAbletonNumberFieldLogicClampsAndResetsDefault() {
        let config = AbletonNumberFieldConfiguration(
            minValue: 40,
            maxValue: 240,
            defaultValue: 300,
            step: 1,
            precision: 0
        )

        XCTAssertEqual(AbletonNumberFieldLogic.clamp(20, configuration: config), 40, accuracy: 0.0001)
        XCTAssertEqual(AbletonNumberFieldLogic.clamp(300, configuration: config), 240, accuracy: 0.0001)
        XCTAssertEqual(AbletonNumberFieldLogic.resetValue(configuration: config), 240, accuracy: 0.0001)
    }

    func testAbletonNumberFieldLogicSnapsToIntegerAndFractionalSteps() {
        let integerConfig = AbletonNumberFieldConfiguration(
            minValue: 40,
            maxValue: 240,
            defaultValue: 120,
            step: 1,
            precision: 0
        )
        let fractionalConfig = AbletonNumberFieldConfiguration(
            minValue: -1,
            maxValue: 1,
            defaultValue: 0,
            step: 0.25,
            precision: 2
        )

        XCTAssertEqual(AbletonNumberFieldLogic.snapToStep(120.4, configuration: integerConfig), 120, accuracy: 0.0001)
        XCTAssertEqual(AbletonNumberFieldLogic.snapToStep(120.6, configuration: integerConfig), 121, accuracy: 0.0001)
        XCTAssertEqual(AbletonNumberFieldLogic.snapToStep(0.38, configuration: fractionalConfig), 0.5, accuracy: 0.0001)
    }

    func testAbletonNumberFieldLogicFormatsPrecision() {
        let integerConfig = AbletonNumberFieldConfiguration(
            minValue: 0,
            maxValue: 200,
            defaultValue: 120,
            step: 1,
            precision: 0
        )
        let decimalConfig = AbletonNumberFieldConfiguration(
            minValue: 0,
            maxValue: 2,
            defaultValue: 1,
            step: 0.01,
            precision: 2
        )
        let tempoConfig = AbletonNumberFieldConfiguration(
            minValue: 40,
            maxValue: 240,
            defaultValue: 120,
            step: 0.01,
            precision: 2
        )

        XCTAssertEqual(AbletonNumberFieldLogic.format(119.6, configuration: integerConfig), "120")
        XCTAssertEqual(AbletonNumberFieldLogic.format(1.235, configuration: decimalConfig), "1.24")
        XCTAssertEqual(AbletonNumberFieldLogic.format(120, configuration: tempoConfig), "120.00")
        XCTAssertEqual(AbletonNumberFieldLogic.format(240, configuration: tempoConfig), "240.00")
    }

    func testAbletonNumberFieldLogicParsesDecimalSeparatorsAndNegativeRules() {
        let positiveConfig = AbletonNumberFieldConfiguration(
            minValue: 0,
            maxValue: 200,
            defaultValue: 120,
            step: 0.1,
            precision: 1
        )
        let negativeConfig = AbletonNumberFieldConfiguration(
            minValue: -12,
            maxValue: 12,
            defaultValue: 0,
            step: 0.5,
            precision: 1
        )
        let hundredthsConfig = AbletonNumberFieldConfiguration(
            minValue: 40,
            maxValue: 240,
            defaultValue: 120,
            step: 0.01,
            precision: 2
        )

        XCTAssertEqual(try XCTUnwrap(AbletonNumberFieldLogic.parse("123,4", configuration: positiveConfig)), 123.4, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AbletonNumberFieldLogic.parse("123.45", configuration: positiveConfig)), 123.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AbletonNumberFieldLogic.parse("123.45", configuration: hundredthsConfig)), 123.45, accuracy: 0.0001)
        XCTAssertNil(AbletonNumberFieldLogic.parse("-1", configuration: positiveConfig))
        XCTAssertEqual(try XCTUnwrap(AbletonNumberFieldLogic.parse("-1.2", configuration: negativeConfig)), -1, accuracy: 0.0001)
        XCTAssertNil(AbletonNumberFieldLogic.parse("abc", configuration: negativeConfig))
    }

    func testAppKitDragThresholdUsesVerticalDistanceForNumberField() {
        XCTAssertFalse(AppKitDragThreshold.exceedsVerticalThreshold(deltaY: 2.9, threshold: 3))
        XCTAssertTrue(AppKitDragThreshold.exceedsVerticalThreshold(deltaY: 3, threshold: 3))
        XCTAssertTrue(AppKitDragThreshold.exceedsVerticalThreshold(deltaY: -3.1, threshold: 3))
    }

    func testAppKitDragThresholdUsesDominantAxisForValueSlider() {
        XCTAssertFalse(AppKitDragThreshold.exceedsDominantAxisThreshold(deltaX: 2.9, deltaY: 1, threshold: 3))
        XCTAssertTrue(AppKitDragThreshold.exceedsDominantAxisThreshold(deltaX: 3, deltaY: 1, threshold: 3))
        XCTAssertTrue(AppKitDragThreshold.exceedsDominantAxisThreshold(deltaX: 1, deltaY: -3.1, threshold: 3))
        XCTAssertTrue(AppKitDragThreshold.exceedsDominantAxisThreshold(deltaX: -2, deltaY: 4, threshold: 3))
    }
}
