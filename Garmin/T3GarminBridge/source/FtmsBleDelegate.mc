import Toybox.BluetoothLowEnergy;
import Toybox.Lang;

// Forwards Connect IQ BLE callbacks to the ConnectionManager.
class FtmsBleDelegate extends BluetoothLowEnergy.BleDelegate {
    hidden var _manager;

    function initialize(manager) {
        BleDelegate.initialize();
        _manager = manager;
    }

    function onProfileRegister(uuid, status) {
        _manager.onProfileRegister(uuid, status);
    }

    function onScanResults(scanResults) {
        _manager.onScanResults(scanResults);
    }

    function onConnectedStateChanged(device, state) {
        _manager.onConnectedStateChanged(device, state);
    }

    function onDescriptorWrite(descriptor, status) {
        _manager.onDescriptorWrite(descriptor, status);
    }

    function onCharacteristicChanged(characteristic, value) {
        _manager.onCharacteristicChanged(characteristic, value);
    }
}
