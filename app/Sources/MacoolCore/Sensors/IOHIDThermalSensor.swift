import Foundation

/// Snapshot of temperature readings collected via `IOHIDEventSystemClient` without root privileges.
public struct IOHIDReadings: Sendable, Equatable {
    public let tdieTemps: [Double]
    public let tdevTemps: [Double]
    public let batteryTemps: [Double]
    public let sensorCount: Int
    public let pollDurationMs: Double

    public init(
        tdieTemps: [Double],
        tdevTemps: [Double],
        batteryTemps: [Double],
        sensorCount: Int,
        pollDurationMs: Double
    ) {
        self.tdieTemps = tdieTemps
        self.tdevTemps = tdevTemps
        self.batteryTemps = batteryTemps
        self.sensorCount = sensorCount
        self.pollDurationMs = pollDurationMs
    }
}

/// Non-root `IOHIDEventSystemClient` fallback sensor reader for Apple Silicon Macs.
public final class IOHIDThermalSensor: @unchecked Sendable {
    // Use Unmanaged<AnyObject> for CoreFoundation Create/Copy functions so +1 retained objects are released by ARC.
    private typealias ClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias ClientSetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    private typealias ClientCopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias ServiceCopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<AnyObject>?
    private typealias ServiceCopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias EventGetFloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private static let kIOHIDEventTypeTemperature: Int64 = 15
    private static let kIOHIDEventFieldTemperatureLevel: Int32 = 15 << 16

    private struct Symbols {
        let clientCreate: ClientCreateFn
        let setMatching: ClientSetMatchingFn
        let copyServices: ClientCopyServicesFn
        let copyProperty: ServiceCopyPropertyFn
        let copyEvent: ServiceCopyEventFn
        let getFloatValue: EventGetFloatValueFn
    }

    private static let loadedSymbols: Symbols? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
            return nil
        }
        guard
            let pCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
            let pMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
            let pServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
            let pProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
            let pEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
            let pFloat = dlsym(handle, "IOHIDEventGetFloatValue")
        else {
            return nil
        }
        return Symbols(
            clientCreate: unsafeBitCast(pCreate, to: ClientCreateFn.self),
            setMatching: unsafeBitCast(pMatch, to: ClientSetMatchingFn.self),
            copyServices: unsafeBitCast(pServices, to: ClientCopyServicesFn.self),
            copyProperty: unsafeBitCast(pProp, to: ServiceCopyPropertyFn.self),
            copyEvent: unsafeBitCast(pEvent, to: ServiceCopyEventFn.self),
            getFloatValue: unsafeBitCast(pFloat, to: EventGetFloatValueFn.self)
        )
    }()

    private let lock = NSLock()
    private let symbols: Symbols
    private let client: AnyObject

    public init?() {
        guard let symbols = Self.loadedSymbols,
              let client = symbols.clientCreate(kCFAllocatorDefault)?.takeRetainedValue() else {
            return nil
        }
        let matching: NSDictionary = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 0x0005
        ]
        _ = symbols.setMatching(client, matching)
        self.symbols = symbols
        self.client = client
    }

    /// Reads all valid HID temperature sensors matching AppleVendor temperature usage.
    public func read() -> IOHIDReadings? {
        lock.lock()
        defer { lock.unlock() }

        let start = CFAbsoluteTimeGetCurrent()
        guard let cfArray = symbols.copyServices(client)?.takeRetainedValue() else {
            return nil
        }
        let services = cfArray as [AnyObject]

        var tdie: [Double] = []
        var tdev: [Double] = []
        var battery: [Double] = []
        var validCount = 0

        for svc in services {
            let cfSvc = svc as CFTypeRef
            guard let event = symbols.copyEvent(cfSvc, Self.kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let temp = symbols.getFloatValue(event, Self.kIOHIDEventFieldTemperatureLevel)
            // Exclude NaN (als-temp) and disconnected thermistor sentinels (-22.1°C tdev1).
            guard !temp.isNaN, temp.isFinite, temp > 10.0, temp < 115.0 else {
                continue
            }

            let name = (symbols.copyProperty(cfSvc, "Product" as CFString)?.takeRetainedValue() as? String) ?? ""
            validCount += 1

            if name.contains("tdie") {
                tdie.append(temp)
            } else if name.contains("tdev") {
                tdev.append(temp)
            } else if name.localizedCaseInsensitiveContains("battery") {
                battery.append(temp)
            }
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        guard validCount > 0 else { return nil }

        return IOHIDReadings(
            tdieTemps: tdie,
            tdevTemps: tdev,
            batteryTemps: battery,
            sensorCount: validCount,
            pollDurationMs: elapsedMs
        )
    }
}
