import XCTest
@testable import T3Core

final class ConnectionStateMachineTests: XCTestCase {
    typealias M = ConnectionStateMachine

    private func connectedMachine(_ config: M.Configuration = M.Configuration()) -> M {
        var m = M(configuration: config)
        m.handle(.start(targetID: nil))
        m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: true))
        m.handle(.subscribed)
        m.handle(.dataReceived)
        return m
    }

    func testHappyPath() {
        var m = M()
        XCTAssertEqual(m.handle(.start(targetID: nil)), [.startScan, .setTimer(.scan, seconds: 30)])
        XCTAssertEqual(m.state, .scanning)

        XCTAssertEqual(m.handle(.discovered(deviceID: "bike", advertisesTreadmill: false)), [], "non-treadmill ignored")
        XCTAssertEqual(m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true)),
                       [.stopScan, .connect(deviceID: "T3"), .setTimer(.connect, seconds: 10)])
        XCTAssertEqual(m.handle(.connected), [.discoverServices, .setTimer(.discovery, seconds: 10)])
        XCTAssertEqual(m.handle(.servicesDiscovered(hasTreadmillData: true)), [.subscribe, .setTimer(.subscribe, seconds: 5)])
        XCTAssertEqual(m.handle(.subscribed), [.setTimer(.firstData, seconds: 10)])
        XCTAssertEqual(m.state, .waitingForData)
        XCTAssertEqual(m.handle(.dataReceived), [.setTimer(.stale, seconds: 3)])
        XCTAssertEqual(m.state, .streaming)
        XCTAssertEqual(m.connectedDeviceID, "T3")
    }

    func testTargetIDRestrictsWhichDeviceIsUsed() {
        var m = M()
        m.handle(.start(targetID: "mine"))
        XCTAssertEqual(m.handle(.discovered(deviceID: "other-treadmill", advertisesTreadmill: true)), [])
        XCTAssertEqual(m.handle(.discovered(deviceID: "mine", advertisesTreadmill: false)).first, .stopScan)
    }

    func testConnectionTimeoutTriggersBackoffReconnect() {
        var m = M()
        m.handle(.start(targetID: nil))
        m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true))
        XCTAssertEqual(m.handle(.timerFired(.connect)),
                       [.cancelConnection(deviceID: "T3"), .setTimer(.reconnect, seconds: 1)])
        XCTAssertEqual(m.state, .reconnecting(attempt: 1, delaySeconds: 1))
        XCTAssertEqual(m.handle(.timerFired(.reconnect)), [.startScan, .setTimer(.scan, seconds: 30)])
    }

    func testBackoffSequenceIsExponentialAndCapped() {
        let m = M()
        XCTAssertEqual((1 ... 8).map(m.reconnectDelay(forAttempt:)), [1, 2, 4, 8, 16, 30, 30, 30])
    }

    func testRepeatedFailuresWalkTheBackoffAndGiveUpAtLimit() {
        var c = M.Configuration(); c.maxReconnectAttempts = 3
        var m = M(configuration: c)
        m.handle(.start(targetID: nil))
        var delays: [Double] = []
        for _ in 0 ..< 4 {
            m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true))
            m.handle(.connectFailed(reason: "boom"))
            if case let .reconnecting(_, d) = m.state { delays.append(d); m.handle(.timerFired(.reconnect)) }
        }
        XCTAssertEqual(delays, [1, 2, 4])
        XCTAssertEqual(m.state, .failed(reason: "Gave up after 3 reconnect attempts"))
    }

    func testDisconnectWhileStreamingReconnectsToSameDevice() {
        var m = connectedMachine()
        XCTAssertEqual(m.handle(.disconnected(reason: "link loss")), [.setTimer(.reconnect, seconds: 1)])
        m.handle(.timerFired(.reconnect))
        XCTAssertEqual(m.targetID, "T3", "remembered device")
        XCTAssertEqual(m.handle(.discovered(deviceID: "another", advertisesTreadmill: true)), [])
        XCTAssertEqual(m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true)).dropFirst().first, .connect(deviceID: "T3"))
    }

    func testSuccessfulDataResetsBackoff() {
        var m = connectedMachine()
        m.handle(.disconnected(reason: nil))
        m.handle(.timerFired(.reconnect))
        m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: true))
        m.handle(.subscribed)
        m.handle(.dataReceived)
        XCTAssertEqual(m.reconnectAttempt, 0)
        m.handle(.disconnected(reason: nil))
        XCTAssertEqual(m.state, .reconnecting(attempt: 1, delaySeconds: 1))
    }

    func testStaleThenRecovers() {
        var m = connectedMachine()
        XCTAssertEqual(m.handle(.timerFired(.stale)), [.setTimer(.dataLost, seconds: 12)])
        XCTAssertEqual(m.state, .stale)
        XCTAssertEqual(m.handle(.dataReceived), [.setTimer(.stale, seconds: 3)])
        XCTAssertEqual(m.state, .streaming)
    }

    func testDataLostDropsLinkAndReconnects() {
        var m = connectedMachine()
        m.handle(.timerFired(.stale))
        XCTAssertEqual(m.handle(.timerFired(.dataLost)), [.cancelConnection(deviceID: "T3"), .setTimer(.reconnect, seconds: 1)])
        // The disconnect callback that follows cancelConnection must not double-schedule.
        XCTAssertEqual(m.handle(.disconnected(reason: nil)), [])
    }

    func testFirstDataTimeoutReconnects() {
        var m = M()
        m.handle(.start(targetID: nil))
        m.handle(.discovered(deviceID: "T3", advertisesTreadmill: true))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: true))
        m.handle(.subscribed)
        XCTAssertEqual(m.handle(.timerFired(.firstData)).first, .cancelConnection(deviceID: "T3"))
        XCTAssertEqual(m.state, .reconnecting(attempt: 1, delaySeconds: 1))
    }

    func testDeviceWithoutTreadmillDataFailsWithoutRetryLoop() {
        var m = M()
        m.handle(.start(targetID: nil))
        m.handle(.discovered(deviceID: "X", advertisesTreadmill: true))
        m.handle(.connected)
        XCTAssertEqual(m.handle(.servicesDiscovered(hasTreadmillData: false)), [.cancelTimer, .cancelConnection(deviceID: "X")])
        guard case .failed = m.state else { return XCTFail("expected failed, got \(m.state)") }
        XCTAssertEqual(m.handle(.disconnected(reason: nil)), [])
    }

    func testDeviceWithoutTreadmillDataIsInspectedWhenEnabled() {
        var c = M.Configuration(); c.inspectDevicesWithoutTreadmillData = true
        var m = M(configuration: c)
        m.handle(.start(targetID: "X"))
        m.handle(.discovered(deviceID: "X", advertisesTreadmill: false))
        m.handle(.connected)
        XCTAssertEqual(m.handle(.servicesDiscovered(hasTreadmillData: false)), [.cancelTimer, .subscribe])
        XCTAssertEqual(m.state, .inspecting)
        XCTAssertFalse(m.state.isLive)
        XCTAssertEqual(m.handle(.dataReceived), [], "vendor data does not make it 'streaming'")
        XCTAssertEqual(m.state, .inspecting)
        XCTAssertEqual(m.handle(.disconnected(reason: nil)), [], "no reconnect loop while inspecting")
        XCTAssertEqual(m.state, .idle)
    }

    func testStopWhileInspectingCancelsConnection() {
        var c = M.Configuration(); c.inspectDevicesWithoutTreadmillData = true
        var m = M(configuration: c)
        m.handle(.start(targetID: "X"))
        m.handle(.discovered(deviceID: "X", advertisesTreadmill: false))
        m.handle(.connected)
        m.handle(.servicesDiscovered(hasTreadmillData: false))
        XCTAssertEqual(m.handle(.stop), [.cancelTimer, .stopScan, .cancelConnection(deviceID: "X")])
    }

    func testStaleTimerKindsAreIgnored() {
        var m = connectedMachine()
        XCTAssertEqual(m.handle(.timerFired(.connect)), [])
        XCTAssertEqual(m.handle(.timerFired(.discovery)), [])
        XCTAssertEqual(m.handle(.timerFired(.reconnect)), [])
        XCTAssertEqual(m.state, .streaming)
    }

    func testBluetoothOffAndOn() {
        var m = connectedMachine()
        XCTAssertEqual(m.handle(.bluetoothAvailability(available: false, reason: "poweredOff")), [.cancelTimer])
        XCTAssertEqual(m.state, .bluetoothUnavailable(reason: "poweredOff"))
        XCTAssertEqual(m.handle(.disconnected(reason: nil)), [])
        XCTAssertEqual(m.handle(.bluetoothAvailability(available: true, reason: "")), [.startScan, .setTimer(.scan, seconds: 30)])
    }

    func testStartWhileBluetoothOffWaits() {
        var m = M()
        m.handle(.bluetoothAvailability(available: false, reason: "unauthorized"))
        XCTAssertEqual(m.handle(.start(targetID: nil)), [.cancelTimer])
        guard case .bluetoothUnavailable = m.state else { return XCTFail() }
    }

    func testStopCancelsEverything() {
        var m = connectedMachine()
        XCTAssertEqual(m.handle(.stop), [.cancelTimer, .stopScan, .cancelConnection(deviceID: "T3")])
        XCTAssertEqual(m.state, .idle)
        XCTAssertEqual(m.handle(.disconnected(reason: nil)), [], "user-initiated disconnect does not reconnect")
    }

    func testAutoReconnectDisabled() {
        var c = M.Configuration(); c.autoReconnect = false
        var m = connectedMachine(c)
        m.handle(.disconnected(reason: "gone"))
        XCTAssertEqual(m.state, .failed(reason: "Connection lost"))
    }

    func testScanTimeoutBacksOffAndRescans() {
        var m = M()
        m.handle(.start(targetID: nil))
        XCTAssertEqual(m.handle(.timerFired(.scan)), [.stopScan, .setTimer(.reconnect, seconds: 1)])
    }
}
