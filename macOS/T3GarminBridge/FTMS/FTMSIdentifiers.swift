// Bluetooth SIG assigned numbers used by the Fitness Machine Service (FTMS v1.0).
// Kept as uppercase 16-bit strings so they compare equal to CBUUID.uuidString
// for SIG-assigned UUIDs and stay platform independent.

public enum GATTUUID {
    // Services
    public static let fitnessMachine = "1826"
    public static let deviceInformation = "180A"
    public static let battery = "180F"
    public static let heartRate = "180D"
    public static let runningSpeedAndCadence = "1814"
    public static let genericAccess = "1800"
    public static let genericAttribute = "1801"

    // FTMS characteristics
    public static let fitnessMachineFeature = "2ACC"
    public static let treadmillData = "2ACD"
    public static let crossTrainerData = "2ACE"
    public static let stepClimberData = "2ACF"
    public static let stairClimberData = "2AD0"
    public static let rowerData = "2AD1"
    public static let indoorBikeData = "2AD2"
    public static let trainingStatus = "2AD3"
    public static let supportedSpeedRange = "2AD4"
    public static let supportedInclinationRange = "2AD5"
    public static let supportedResistanceLevelRange = "2AD6"
    public static let supportedHeartRateRange = "2AD7"
    public static let supportedPowerRange = "2AD8"
    /// Fitness Machine Control Point. WRITING HERE CHANGES TREADMILL SPEED/INCLINE.
    /// This project never writes to it and never subscribes to it.
    public static let fitnessMachineControlPoint = "2AD9"
    public static let fitnessMachineStatus = "2ADA"

    // RSC (foot-pod style) characteristic, relevant for alternative architectures
    public static let rscMeasurement = "2A53"

    // Device Information characteristics (read-only, useful to identify the console)
    public static let manufacturerName = "2A29"
    public static let modelNumber = "2A24"
    public static let serialNumber = "2A25"
    public static let hardwareRevision = "2A27"
    public static let firmwareRevision = "2A26"
    public static let softwareRevision = "2A28"

    /// Client Characteristic Configuration Descriptor.
    public static let cccd = "2902"

    static let names: [String: String] = [
        fitnessMachine: "Fitness Machine Service",
        deviceInformation: "Device Information",
        battery: "Battery Service",
        heartRate: "Heart Rate",
        runningSpeedAndCadence: "Running Speed and Cadence",
        genericAccess: "Generic Access",
        genericAttribute: "Generic Attribute",
        fitnessMachineFeature: "Fitness Machine Feature",
        treadmillData: "Treadmill Data",
        crossTrainerData: "Cross Trainer Data",
        stepClimberData: "Step Climber Data",
        stairClimberData: "Stair Climber Data",
        rowerData: "Rower Data",
        indoorBikeData: "Indoor Bike Data",
        trainingStatus: "Training Status",
        supportedSpeedRange: "Supported Speed Range",
        supportedInclinationRange: "Supported Inclination Range",
        supportedResistanceLevelRange: "Supported Resistance Level Range",
        supportedHeartRateRange: "Supported Heart Rate Range",
        supportedPowerRange: "Supported Power Range",
        fitnessMachineControlPoint: "Fitness Machine Control Point",
        fitnessMachineStatus: "Fitness Machine Status",
        rscMeasurement: "RSC Measurement",
        manufacturerName: "Manufacturer Name String",
        modelNumber: "Model Number String",
        serialNumber: "Serial Number String",
        hardwareRevision: "Hardware Revision String",
        firmwareRevision: "Firmware Revision String",
        softwareRevision: "Software Revision String",
        cccd: "Client Characteristic Configuration",
        "2A00": "Device Name",
        "2A01": "Appearance",
        "2A05": "Service Changed",
        "2A19": "Battery Level",
        "2A50": "PnP ID",
        "2A54": "RSC Feature",
        "2A5D": "Sensor Location",
        "FE59": "Nordic Secure DFU Service",
        "2A37": "Heart Rate Measurement",
    ]

    /// Normalises "2acd", "0x2ACD" and the full SIG base form
    /// "00002ACD-0000-1000-8000-00805F9B34FB" to "2ACD". Vendor 128-bit UUIDs
    /// are returned uppercased and otherwise unchanged.
    public static func normalize(_ uuid: String) -> String {
        var u = uuid.uppercased()
        if u.hasPrefix("0X") { u.removeFirst(2) }
        let base = "-0000-1000-8000-00805F9B34FB"
        if u.count == 36, u.hasSuffix(base), u.hasPrefix("0000") {
            return String(u.dropFirst(4).prefix(4))
        }
        return u
    }

    public static func name(for uuid: String) -> String? { names[normalize(uuid)] }

    /// True for 16-bit (SIG-assigned) UUIDs.
    public static func isSIGAssigned(_ uuid: String) -> Bool { normalize(uuid).count == 4 }
}
