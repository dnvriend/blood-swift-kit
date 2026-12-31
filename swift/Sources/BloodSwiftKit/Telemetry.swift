import CoreWLAN
import Darwin
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

// MARK: - Native macOS Hardware Telemetry Collector (Zero Subprocesses, Zero Root)
//
// Collects live Apple Silicon & Intel macOS hardware telemetry directly via Mach,
// sysctl, IOKit (IOAccelerator, AppleSmartBattery, IOBlockStorageDriver, IOHID,
// AppleSMC, NVMeSMARTLib, Bluetooth HID), libIOReport, CoreWLAN, SystemConfiguration,
// getifaddrs, and libproc — using <1% CPU and zero subprocess forks.

public struct BSKTopProcess: Codable, Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var cpu_pct: Double
    public var mem_mb: Double
    public var disk_bps: Double

    public init(pid: Int32, name: String, cpu_pct: Double, mem_mb: Double, disk_bps: Double = 0) {
        self.pid = pid
        self.name = name
        self.cpu_pct = cpu_pct
        self.mem_mb = mem_mb
        self.disk_bps = disk_bps
    }

    private enum CodingKeys: String, CodingKey {
        case pid, name, cpu_pct, mem_mb, disk_bps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.pid = try c.decodeIfPresent(Int32.self, forKey: .pid) ?? 0
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.cpu_pct = try c.decodeIfPresent(Double.self, forKey: .cpu_pct) ?? 0
        self.mem_mb = try c.decodeIfPresent(Double.self, forKey: .mem_mb) ?? 0
        self.disk_bps = try c.decodeIfPresent(Double.self, forKey: .disk_bps) ?? 0
    }
}

public struct BSKDiskVolume: Codable, Sendable, Equatable {
    public var name: String
    public var mount: String
    public var total_gb: Double
    public var used_gb: Double
    public var free_gb: Double
    public var used_pct: Double
    public var is_internal: Bool

    public init(name: String, mount: String, total_gb: Double, used_gb: Double, free_gb: Double, used_pct: Double, is_internal: Bool) {
        self.name = name
        self.mount = mount
        self.total_gb = total_gb
        self.used_gb = used_gb
        self.free_gb = free_gb
        self.used_pct = used_pct
        self.is_internal = is_internal
    }
}

public struct BSKNetInterface: Codable, Sendable, Equatable {
    public var name: String
    public var ip: String
    public var rx_bps: Double
    public var tx_bps: Double
    public var is_wifi: Bool
    public var up: Bool

    public init(name: String = "", ip: String = "", rx_bps: Double = 0, tx_bps: Double = 0, is_wifi: Bool = false, up: Bool = false) {
        self.name = name
        self.ip = ip
        self.rx_bps = rx_bps
        self.tx_bps = tx_bps
        self.is_wifi = is_wifi
        self.up = up
    }

    private enum CodingKeys: String, CodingKey {
        case name, ip, rx_bps, tx_bps, is_wifi, up
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.ip = try c.decodeIfPresent(String.self, forKey: .ip) ?? ""
        self.rx_bps = try c.decodeIfPresent(Double.self, forKey: .rx_bps) ?? 0
        self.tx_bps = try c.decodeIfPresent(Double.self, forKey: .tx_bps) ?? 0
        self.is_wifi = try c.decodeIfPresent(Bool.self, forKey: .is_wifi) ?? false
        self.up = try c.decodeIfPresent(Bool.self, forKey: .up) ?? false
    }
}

public struct BSKBluetoothDevice: Codable, Sendable, Equatable {
    public var name: String
    public var battery_pct: Int
    public var transport: String
    public var battery_left: Int
    public var battery_right: Int
    public var battery_case: Int
    public var connected: Bool

    public init(
        name: String,
        battery_pct: Int,
        transport: String,
        battery_left: Int = -1,
        battery_right: Int = -1,
        battery_case: Int = -1,
        connected: Bool = true
    ) {
        self.name = name
        self.battery_pct = battery_pct
        self.transport = transport
        self.battery_left = battery_left
        self.battery_right = battery_right
        self.battery_case = battery_case
        self.connected = connected
    }

    private enum CodingKeys: String, CodingKey {
        case name, battery_pct, transport, battery_left, battery_right, battery_case, connected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.battery_pct = try c.decodeIfPresent(Int.self, forKey: .battery_pct) ?? 0
        self.transport = try c.decodeIfPresent(String.self, forKey: .transport) ?? "Bluetooth"
        self.battery_left = try c.decodeIfPresent(Int.self, forKey: .battery_left) ?? -1
        self.battery_right = try c.decodeIfPresent(Int.self, forKey: .battery_right) ?? -1
        self.battery_case = try c.decodeIfPresent(Int.self, forKey: .battery_case) ?? -1
        self.connected = try c.decodeIfPresent(Bool.self, forKey: .connected) ?? true
    }
}

public struct BSKSensorReading: Codable, Sendable, Equatable {
    public var key: String
    public var label: String
    public var value: Double
    public var unit: String

    public init(key: String, label: String, value: Double, unit: String) {
        self.key = key
        self.label = label
        self.value = value
        self.unit = unit
    }
}

public struct BSKSystemTelemetry: Codable, Sendable {
    public var host_name: String = ""
    public var os_version: String = ""
    public var arch: String = ""
    public var uptime_s: Int64 = 0

    // CPU
    public var cpu_model: String = ""
    public var cpu_logical_cores: Int = 0
    public var cpu_p_cores: Int = 0
    public var cpu_e_cores: Int = 0
    public var cpu_total_pct: Double = 0
    public var cpu_user_pct: Double = 0
    public var cpu_system_pct: Double = 0
    public var cpu_idle_pct: Double = 100
    public var cpu_per_core_pct: [Double] = []
    public var load_1: Double = 0
    public var load_5: Double = 0
    public var load_15: Double = 0

    // Apple Silicon Deep Sensors & Power (v0.16.0)
    public var cpu_temp_c: Double = 0
    public var gpu_temp_c: Double = 0
    public var soc_temp_c: Double = 0
    public var cpu_watts: Double = 0
    public var gpu_watts: Double = 0
    public var ane_watts: Double = 0
    public var package_watts: Double = 0
    public var p_core_freq_mhz: Int = 0
    public var e_core_freq_mhz: Int = 0

    // GPU
    public var gpu_model: String = ""
    public var gpu_util_pct: Double = 0
    public var gpu_renderer_pct: Double = 0
    public var gpu_tiler_pct: Double = 0
    public var gpu_mem_used_mb: Double = 0
    public var gpu_mem_alloc_mb: Double = 0

    // Memory
    public var ram_total_gb: Double = 0
    public var ram_used_gb: Double = 0
    public var ram_active_gb: Double = 0
    public var ram_wired_gb: Double = 0
    public var ram_compressed_gb: Double = 0
    public var ram_cached_gb: Double = 0
    public var ram_free_gb: Double = 0
    public var ram_used_pct: Double = 0
    public var swap_used_gb: Double = 0
    public var swap_total_gb: Double = 0
    public var ram_pressure: String = "normal"

    // Disk & NVMe SMART
    public var disk_read_bps: Double = 0
    public var disk_write_bps: Double = 0
    public var disk_total_read_gb: Double = 0
    public var disk_total_write_gb: Double = 0
    public var volumes: [BSKDiskVolume] = []
    public var disk_smart_status: String = ""
    public var disk_smart_wear_pct: Int = -1
    public var disk_smart_temp_c: Int = 0
    public var top_disk_procs: [BSKTopProcess] = []

    // Network & Wi-Fi Depth
    public var net_iface: String = ""
    public var net_local_ip: String = ""
    public var net_rx_bps: Double = 0
    public var net_tx_bps: Double = 0
    public var net_session_rx_mb: Double = 0
    public var net_session_tx_mb: Double = 0
    public var net_interfaces: [BSKNetInterface] = []
    public var wifi_ssid: String = ""
    public var wifi_rssi: Int = 0
    public var wifi_noise: Int = 0
    public var wifi_tx_rate_mbps: Double = 0
    public var wifi_channel: Int = 0
    public var wifi_band: String = ""
    public var net_dns_servers: [String] = []
    public var net_ping_ms: Double = -1
    public var net_online: Bool = false
    public var net_public_ip: String = ""
    public var net_public_country: String = ""

    // Battery & Extras
    public var battery_present: Bool = false
    public var battery_pct: Int = 0
    public var battery_charging: Bool = false
    public var battery_ac: Bool = true
    public var battery_cycles: Int = 0
    public var battery_health_pct: Int = 100
    public var battery_watts: Double = 0
    public var battery_voltage_v: Double = 0
    public var battery_temp_c: Double = 0
    public var battery_time_min: Int = 0
    public var battery_adapter_watts: Int = 0
    public var battery_low_power_mode: Bool = false
    public var battery_optimized_charging: Bool = false
    public var battery_fully_charged: Bool = false

    // Sensors & Fans
    public var thermal_state: String = "Nominal"
    public var sensors: [BSKSensorReading] = []
    public var fan_rpms: [Int] = []

    // Bluetooth HID Peripherals
    public var bluetooth_devices: [BSKBluetoothDevice] = []

    // Top Processes
    public var top_cpu_procs: [BSKTopProcess] = []
    public var top_mem_procs: [BSKTopProcess] = []

    public init() {}
}

// MARK: - Dynamic IOHID & IOReport Symbol Bridges

private struct IOHIDBridge {
    typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Void
    typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
    typealias CopyPropertyFn = @convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<CFTypeRef>?
    typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    typealias GetFloatValueFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double

    let create: CreateFn
    let setMatching: SetMatchingFn
    let copyServices: CopyServicesFn
    let copyProperty: CopyPropertyFn
    let copyEvent: CopyEventFn
    let getFloatValue: GetFloatValueFn

    static func load() -> IOHIDBridge? {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
            ?? dlopen(nil, RTLD_LAZY)
        guard let handle else { return nil }
        guard let sCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let sMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let sServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let sProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let sEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let sFloat = dlsym(handle, "IOHIDEventGetFloatValue") else {
            return nil
        }
        return IOHIDBridge(
            create: unsafeBitCast(sCreate, to: CreateFn.self),
            setMatching: unsafeBitCast(sMatch, to: SetMatchingFn.self),
            copyServices: unsafeBitCast(sServices, to: CopyServicesFn.self),
            copyProperty: unsafeBitCast(sProp, to: CopyPropertyFn.self),
            copyEvent: unsafeBitCast(sEvent, to: CopyEventFn.self),
            getFloatValue: unsafeBitCast(sFloat, to: GetFloatValueFn.self)
        )
    }
}

private struct IOReportBridge {
    typealias CopyChannelsFn = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    typealias CreateSubFn = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> UnsafeMutableRawPointer?
    typealias CreateSamplesFn = @convention(c) (UnsafeMutableRawPointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias CreateDeltaFn = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias IterateFn = @convention(c) (CFDictionary, @convention(block) (CFDictionary) -> Int32) -> Int32
    typealias GetStringFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias SimpleGetIntFn = @convention(c) (CFDictionary, Int32) -> Int64
    typealias StateGetCountFn = @convention(c) (CFDictionary) -> Int32
    typealias StateGetNameFn = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    typealias StateGetResidencyFn = @convention(c) (CFDictionary, Int32) -> Int64

    let copyChannels: CopyChannelsFn
    let createSubscription: CreateSubFn
    let createSamples: CreateSamplesFn
    let createSamplesDelta: CreateDeltaFn
    let iterate: IterateFn
    let getGroup: GetStringFn
    let getChannelName: GetStringFn
    let getUnitLabel: GetStringFn
    let simpleGetInt: SimpleGetIntFn
    let stateGetCount: StateGetCountFn?
    let stateGetName: StateGetNameFn?
    let stateGetResidency: StateGetResidencyFn?

    static func load() -> IOReportBridge? {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return nil }
        guard let sCopy = dlsym(handle, "IOReportCopyChannelsInGroup"),
              let sSub = dlsym(handle, "IOReportCreateSubscription"),
              let sSamp = dlsym(handle, "IOReportCreateSamples"),
              let sDelta = dlsym(handle, "IOReportCreateSamplesDelta"),
              let sIter = dlsym(handle, "IOReportIterate"),
              let sGrp = dlsym(handle, "IOReportChannelGetGroup"),
              let sName = dlsym(handle, "IOReportChannelGetChannelName"),
              let sUnit = dlsym(handle, "IOReportChannelGetUnitLabel"),
              let sInt = dlsym(handle, "IOReportSimpleGetIntegerValue") else {
            return nil
        }
        let sStateCnt = dlsym(handle, "IOReportStateGetCount")
        let sStateName = dlsym(handle, "IOReportStateGetNameForIndex")
        let sStateRes = dlsym(handle, "IOReportStateGetResidency")
        return IOReportBridge(
            copyChannels: unsafeBitCast(sCopy, to: CopyChannelsFn.self),
            createSubscription: unsafeBitCast(sSub, to: CreateSubFn.self),
            createSamples: unsafeBitCast(sSamp, to: CreateSamplesFn.self),
            createSamplesDelta: unsafeBitCast(sDelta, to: CreateDeltaFn.self),
            iterate: unsafeBitCast(sIter, to: IterateFn.self),
            getGroup: unsafeBitCast(sGrp, to: GetStringFn.self),
            getChannelName: unsafeBitCast(sName, to: GetStringFn.self),
            getUnitLabel: unsafeBitCast(sUnit, to: GetStringFn.self),
            simpleGetInt: unsafeBitCast(sInt, to: SimpleGetIntFn.self),
            stateGetCount: sStateCnt.map { unsafeBitCast($0, to: StateGetCountFn.self) },
            stateGetName: sStateName.map { unsafeBitCast($0, to: StateGetNameFn.self) },
            stateGetResidency: sStateRes.map { unsafeBitCast($0, to: StateGetResidencyFn.self) }
        )
    }
}

private struct BSKNVMeSMARTInterfaceLayout {
    var _reserved: UnsafeMutableRawPointer?
    var QueryInterface: (@convention(c) (UnsafeMutableRawPointer?, REFIID, UnsafeMutablePointer<UnsafeMutableRawPointer?>?) -> HRESULT)?
    var AddRef: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
    var Release: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
    var version: UInt16
    var revision: UInt16
    var SMARTReadData: (@convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> kern_return_t)?
}

// MARK: - Telemetry Sampler

public final class BSKTelemetrySampler: @unchecked Sendable {
    public static let shared = BSKTelemetrySampler()

    private let lock = NSLock()
    private let cacheLock = NSLock()
    private let bgQueue = DispatchQueue(label: "bsk.telemetry", qos: .utility)
    private var bgTimer: DispatchSourceTimer?
    private var cachedJSONData: Data = Data()

    // Static hardware identity (sampled ONCE on init)
    private let staticHostName: String
    private let staticOsVersion: String
    private let staticArch: String
    private let staticCpuModel: String
    private let staticCpuLogicalCores: Int
    private let staticCpuPCores: Int
    private let staticCpuECores: Int
    private let staticRamTotalBytes: UInt64
    private let staticRamTotalGB: Double
    private let staticPageSize: UInt64

    private var prevCoreTicks: [[UInt32]] = []
    private var prevDiskReadBytes: UInt64 = 0
    private var prevDiskWriteBytes: UInt64 = 0
    private var prevDiskTime: CFAbsoluteTime = 0
    private var prevNetRxBytes: UInt64 = 0
    private var prevNetTxBytes: UInt64 = 0
    private var baseNetRxBytes: UInt64 = 0
    private var baseNetTxBytes: UInt64 = 0
    private var prevNetTime: CFAbsoluteTime = 0
    private var prevIfRxBytes: [String: UInt64] = [:]
    private var prevIfTxBytes: [String: UInt64] = [:]
    private var prevProcCpuNs: [Int32: UInt64] = [:]
    private var prevProcDiskBytes: [Int32: UInt64] = [:]
    private var prevProcTime: CFAbsoluteTime = 0

    // Cached dynamic bridges & persistent subscriptions (zero sleep across ticks)
    private var iohidChecked = false
    private var iohidBridge: IOHIDBridge?
    private var iohidClient: UnsafeMutableRawPointer?

    private var ioreportChecked = false
    private var ioreportBridge: IOReportBridge?
    private var energySub: UnsafeMutableRawPointer?
    private var energySubbed: CFMutableDictionary?
    private var prevEnergySample: CFDictionary?
    private var prevEnergyTime: CFAbsoluteTime = 0
    private var cpuFreqSub: UnsafeMutableRawPointer?
    private var cpuFreqSubbed: CFMutableDictionary?
    private var prevCpuFreqSample: CFDictionary?
    private var eCoreFreqTableMHz: [Int] = []
    private var pCoreFreqTableMHz: [Int] = []
    private var pmgrChecked = false

    // Slow-tier caches (refreshed every 10s: mounted volumes, NVMe SMART, Bluetooth HID)
    private var lastSlowRefreshTime: CFAbsoluteTime = 0
    private var cachedVolumes: [BSKDiskVolume] = []
    private var cachedSmartStatus: String = ""
    private var cachedSmartWearPct: Int = -1
    private var cachedSmartTempC: Int = 0
    private var cachedBluetoothDevices: [BSKBluetoothDevice] = []

    // Medium-tier cache (refreshed every 2s: top processes, IOHID/SMC sensors; every 3s: CoreWLAN & DNS)
    private var lastProcRefreshTime: CFAbsoluteTime = 0
    private var cachedTopCpuProcs: [BSKTopProcess] = []
    private var cachedTopMemProcs: [BSKTopProcess] = []
    private var cachedTopDiskProcs: [BSKTopProcess] = []
    private var lastWifiRefreshTime: CFAbsoluteTime = 0
    private var cachedWifiIfaceName: String = ""
    private var cachedWifiSsid: String = ""
    private var cachedWifiRssi: Int = 0
    private var cachedWifiNoise: Int = 0
    private var cachedWifiTxRate: Double = 0
    private var cachedWifiChannel: Int = 0
    private var cachedWifiBand: String = ""
    private var cachedDnsServers: [String] = []
    private var lastSensorRefreshTime: CFAbsoluteTime = 0
    private var cachedHidSensors: [BSKSensorReading] = []
    private var cachedSmcSensors: [BSKSensorReading] = []
    private var cachedSmcFans: [Int] = []

    // Background connectivity ping & opt-in public IP (dedicated lock, never blocks sample())
    private let netProbeLock = NSLock()
    private var publicIpEnabled: Bool = false
    private var cachedPingMs: Double = -1
    private var cachedOnline: Bool = false
    private var cachedPublicIp: String = ""
    private var cachedPublicCountry: String = ""
    private var lastNetProbeTime: CFAbsoluteTime = 0
    private var netProbeInFlight: Bool = false

    private init() {
        var hbuf = [CChar](repeating: 0, count: 256)
        if gethostname(&hbuf, hbuf.count) == 0 {
            let prefix = hbuf.prefix { $0 != 0 }
            self.staticHostName = String(decoding: prefix.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        } else {
            self.staticHostName = "localhost"
        }
        let osv = ProcessInfo.processInfo.operatingSystemVersion
        self.staticOsVersion = "macOS \(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion)"
        #if arch(arm64)
        self.staticArch = "arm64"
        #else
        self.staticArch = "x86_64"
        #endif

        self.staticCpuModel = Self.readSysctlString("machdep.cpu.brand_string")
        self.staticCpuLogicalCores = Int(Self.readSysctlInt64("hw.ncpu"))
        self.staticCpuPCores = Int(Self.readSysctlInt64("hw.perflevel0.logicalcpu"))
        self.staticCpuECores = Int(Self.readSysctlInt64("hw.perflevel1.logicalcpu"))

        let totalBytes = UInt64(max(0, Self.readSysctlInt64("hw.memsize")))
        let gib = 1024.0 * 1024.0 * 1024.0
        self.staticRamTotalBytes = totalBytes
        self.staticRamTotalGB = ((Double(totalBytes) / gib) * 100.0).rounded() / 100.0

        let ps = Self.readSysctlInt64("hw.pagesize")
        self.staticPageSize = UInt64(ps > 0 ? ps : Int64(getpagesize()))
    }

    public func setPublicIpEnabled(_ enabled: Bool) {
        netProbeLock.lock()
        let changed = (publicIpEnabled != enabled)
        publicIpEnabled = enabled
        if !enabled {
            cachedPublicIp = ""
            cachedPublicCountry = ""
        } else if changed {
            lastNetProbeTime = 0
        }
        netProbeLock.unlock()

        if changed {
            cacheLock.lock()
            let running = (bgTimer != nil)
            cacheLock.unlock()
            if running {
                bgQueue.async { [weak self] in
                    guard let self else { return }
                    let data = self.sampleJSON()
                    self.cacheLock.lock()
                    self.cachedJSONData = data
                    self.cacheLock.unlock()
                }
            }
        }
    }

    public func isPublicIpEnabled() -> Bool {
        netProbeLock.lock()
        defer { netProbeLock.unlock() }
        return publicIpEnabled
    }

    /// Instant non-blocking cached telemetry JSON for `bsk_sys_telemetry_json()`.
    /// Performs one fast synchronous initial sample on the very first call, then starts a 1.0s
    /// background `DispatchSourceTimer` on `bsk.telemetry` (`qos: .utility`) so all subsequent calls
    /// simply copy cached `Data` under `cacheLock` (<0.05 ms, zero syscalls on main thread).
    public func cachedSampleJSON() -> Data {
        cacheLock.lock()
        if !cachedJSONData.isEmpty {
            let data = cachedJSONData
            if bgTimer == nil {
                startBackgroundTimerLocked()
            }
            cacheLock.unlock()
            return data
        }
        cacheLock.unlock()

        let initial = sampleJSON()

        cacheLock.lock()
        cachedJSONData = initial
        startBackgroundTimerLocked()
        let data = cachedJSONData
        cacheLock.unlock()
        return data
    }

    private func startBackgroundTimerLocked() {
        guard bgTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: bgQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            autoreleasepool {
                let data = self.sampleJSON()
                self.cacheLock.lock()
                self.cachedJSONData = data
                self.cacheLock.unlock()
            }
        }
        bgTimer = timer
        timer.resume()
    }

    public func sample() -> BSKSystemTelemetry {
        lock.lock()
        defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        var t = BSKSystemTelemetry()
        t.host_name = staticHostName
        t.os_version = staticOsVersion
        t.arch = staticArch
        t.uptime_s = Int64(ProcessInfo.processInfo.systemUptime)

        let refreshSlow = (lastSlowRefreshTime == 0 || (now - lastSlowRefreshTime) >= 10.0)

        sampleCPU(into: &t)
        sampleGPU(into: &t)
        sampleMemory(into: &t)
        sampleDisk(into: &t, now: now, refreshSlow: refreshSlow)
        sampleNetwork(into: &t)
        sampleBattery(into: &t)
        sampleSensors(into: &t)
        sampleIOReportPowerAndFreq(into: &t)
        sampleBluetoothHID(into: &t, refreshSlow: refreshSlow)
        if refreshSlow {
            lastSlowRefreshTime = now
        }
        sampleTopProcesses(into: &t, now: now)
        return t
    }

    public func sampleJSON() -> Data {
        let snap = sample()
        return BSKWire.encode(snap)
    }

    private static func ccharsToStringStatic(_ buf: [CChar]) -> String {
        let prefix = buf.prefix { $0 != 0 }
        return String(decoding: prefix.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private func ccharsToString(_ buf: [CChar]) -> String {
        Self.ccharsToStringStatic(buf)
    }

    // MARK: - Sysctl helpers

    private static func readSysctlString(_ name: String) -> String {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "" }
        return ccharsToStringStatic(buf)
    }

    private static func readSysctlInt64(_ name: String) -> Int64 {
        var val: Int64 = 0
        var size = MemoryLayout<Int64>.size
        if sysctlbyname(name, &val, &size, nil, 0) == 0 {
            return val
        }
        var val32: Int32 = 0
        var size32 = MemoryLayout<Int32>.size
        if sysctlbyname(name, &val32, &size32, nil, 0) == 0 {
            return Int64(val32)
        }
        return 0
    }

    private func sysctlString(_ name: String) -> String {
        Self.readSysctlString(name)
    }

    private func sysctlInt64(_ name: String) -> Int64 {
        Self.readSysctlInt64(name)
    }

    // MARK: - CPU (Mach host_processor_info + getloadavg)

    private func sampleCPU(into t: inout BSKSystemTelemetry) {
        t.cpu_model = staticCpuModel
        t.cpu_logical_cores = staticCpuLogicalCores
        t.cpu_p_cores = staticCpuPCores
        t.cpu_e_cores = staticCpuECores

        var loads: [Double] = [0, 0, 0]
        if getloadavg(&loads, 3) == 3 {
            t.load_1 = (loads[0] * 100.0).rounded() / 100.0
            t.load_5 = (loads[1] * 100.0).rounded() / 100.0
            t.load_15 = (loads[2] * 100.0).rounded() / 100.0
        }

        var numCPUs: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfoPtr,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let ptr = cpuInfoPtr else { return }
        defer {
            let byteCount = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: ptr), byteCount)
        }

        let coreCount = Int(numCPUs)
        var curTicks: [[UInt32]] = []
        curTicks.reserveCapacity(coreCount)

        var totalUser: UInt64 = 0
        var totalSys: UInt64 = 0
        var totalIdle: UInt64 = 0
        var totalNice: UInt64 = 0
        var perCore: [Double] = []
        perCore.reserveCapacity(coreCount)

        let stride = Int(CPU_STATE_MAX)
        for c in 0..<coreCount {
            let base = c * stride
            let u = UInt32(bitPattern: ptr[base + Int(CPU_STATE_USER)])
            let s = UInt32(bitPattern: ptr[base + Int(CPU_STATE_SYSTEM)])
            let i = UInt32(bitPattern: ptr[base + Int(CPU_STATE_IDLE)])
            let n = UInt32(bitPattern: ptr[base + Int(CPU_STATE_NICE)])
            curTicks.append([u, s, i, n])

            if c < prevCoreTicks.count {
                let prev = prevCoreTicks[c]
                let du = UInt64(u &- prev[0])
                let ds = UInt64(s &- prev[1])
                let di = UInt64(i &- prev[2])
                let dn = UInt64(n &- prev[3])
                let tot = du + ds + di + dn
                totalUser += du
                totalSys += ds
                totalIdle += di
                totalNice += dn
                let pct = tot > 0 ? (Double(du + ds + dn) / Double(tot)) * 100.0 : 0.0
                perCore.append((pct * 10.0).rounded() / 10.0)
            } else {
                let tot = UInt64(u) + UInt64(s) + UInt64(i) + UInt64(n)
                totalUser += UInt64(u)
                totalSys += UInt64(s)
                totalIdle += UInt64(i)
                totalNice += UInt64(n)
                let pct = tot > 0 ? (Double(UInt64(u) + UInt64(s) + UInt64(n)) / Double(tot)) * 100.0 : 0.0
                perCore.append((pct * 10.0).rounded() / 10.0)
            }
        }
        prevCoreTicks = curTicks
        t.cpu_per_core_pct = perCore

        let grand = totalUser + totalSys + totalIdle + totalNice
        if grand > 0 {
            t.cpu_user_pct = ((Double(totalUser + totalNice) / Double(grand)) * 1000.0).rounded() / 10.0
            t.cpu_system_pct = ((Double(totalSys) / Double(grand)) * 1000.0).rounded() / 10.0
            t.cpu_idle_pct = ((Double(totalIdle) / Double(grand)) * 1000.0).rounded() / 10.0
            t.cpu_total_pct = ((Double(totalUser + totalSys + totalNice) / Double(grand)) * 1000.0).rounded() / 10.0
        }
    }

    // MARK: - GPU (IOAccelerator PerformanceStatistics)

    private func sampleGPU(into t: inout BSKSystemTelemetry) {
        guard let matching = IOServiceMatching("IOAccelerator") else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            if let model = dict["model"] as? String, !model.isEmpty {
                t.gpu_model = model
            }
            if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                if let dev = (perf["Device Utilization %"] as? NSNumber)?.doubleValue {
                    t.gpu_util_pct = dev
                }
                if let ren = (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue {
                    t.gpu_renderer_pct = ren
                }
                if let til = (perf["Tiler Utilization %"] as? NSNumber)?.doubleValue {
                    t.gpu_tiler_pct = til
                }
                if let used = (perf["In use system memory"] as? NSNumber)?.doubleValue {
                    t.gpu_mem_used_mb = (used / (1024.0 * 1024.0)).rounded()
                }
                if let alloc = (perf["Alloc system memory"] as? NSNumber)?.doubleValue {
                    t.gpu_mem_alloc_mb = (alloc / (1024.0 * 1024.0)).rounded()
                }
                break
            }
        }
    }

    // MARK: - Memory (Mach VM64 + Swap + Pressure)

    private func sampleMemory(into t: inout BSKSystemTelemetry) {
        let totalBytes = staticRamTotalBytes
        let gib = 1024.0 * 1024.0 * 1024.0
        t.ram_total_gb = staticRamTotalGB

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { iptr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, iptr, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let pageSize = staticPageSize
            let active = UInt64(vmStats.active_count) * pageSize
            let wired = UInt64(vmStats.wire_count) * pageSize
            let compressed = UInt64(vmStats.compressor_page_count) * pageSize
            let internalPages = UInt64(vmStats.internal_page_count)
            let purgeable = UInt64(vmStats.purgeable_count)
            let app = (internalPages > purgeable ? internalPages - purgeable : 0) * pageSize
            let cached = (UInt64(vmStats.external_page_count) + purgeable) * pageSize
            let used = app + wired + compressed
            let free = totalBytes > used ? (totalBytes - used) : 0

            t.ram_used_gb = ((Double(used) / gib) * 100.0).rounded() / 100.0
            t.ram_active_gb = ((Double(active) / gib) * 100.0).rounded() / 100.0
            t.ram_wired_gb = ((Double(wired) / gib) * 100.0).rounded() / 100.0
            t.ram_compressed_gb = ((Double(compressed) / gib) * 100.0).rounded() / 100.0
            t.ram_cached_gb = ((Double(cached) / gib) * 100.0).rounded() / 100.0
            t.ram_free_gb = ((Double(free) / gib) * 100.0).rounded() / 100.0
            if totalBytes > 0 {
                t.ram_used_pct = ((Double(used) / Double(totalBytes)) * 1000.0).rounded() / 10.0
            }
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            t.swap_used_gb = ((Double(swap.xsu_used) / gib) * 100.0).rounded() / 100.0
            t.swap_total_gb = ((Double(swap.xsu_total) / gib) * 100.0).rounded() / 100.0
        }

        let pressure = sysctlInt64("kern.memorystatus_vm_pressure_level")
        if pressure >= 4 {
            t.ram_pressure = "critical"
        } else if pressure >= 2 {
            t.ram_pressure = "warn"
        } else {
            t.ram_pressure = "normal"
        }
    }

    // MARK: - Disk (IOBlockStorageDriver + POSIX statfs Volumes + NVMe SMART)

    private func sampleDisk(into t: inout BSKSystemTelemetry, now: CFAbsoluteTime, refreshSlow: Bool) {
        var readBytes: UInt64 = 0
        var writeBytes: UInt64 = 0
        if let matching = IOServiceMatching("IOBlockStorageDriver") {
            var iterator: io_iterator_t = 0
            if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
                defer { IOObjectRelease(iterator) }
                var entry = IOIteratorNext(iterator)
                while entry != 0 {
                    defer {
                        IOObjectRelease(entry)
                        entry = IOIteratorNext(iterator)
                    }
                    var propsRef: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let dict = propsRef?.takeRetainedValue() as? [String: Any],
                       let stats = dict["Statistics"] as? [String: Any] {
                        readBytes &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                        writeBytes &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
                    }
                }
            }
        }

        let gib = 1024.0 * 1024.0 * 1024.0
        t.disk_total_read_gb = ((Double(readBytes) / gib) * 10.0).rounded() / 10.0
        t.disk_total_write_gb = ((Double(writeBytes) / gib) * 10.0).rounded() / 10.0
        if prevDiskTime > 0 && now > prevDiskTime {
            let dt = now - prevDiskTime
            if readBytes >= prevDiskReadBytes {
                t.disk_read_bps = (Double(readBytes - prevDiskReadBytes) / dt).rounded()
            }
            if writeBytes >= prevDiskWriteBytes {
                t.disk_write_bps = (Double(writeBytes - prevDiskWriteBytes) / dt).rounded()
            }
        }
        prevDiskReadBytes = readBytes
        prevDiskWriteBytes = writeBytes
        prevDiskTime = now

        // Mounted volumes (POSIX statfs — ZERO CacheDelete XPC!) & NVMe SMART cached every 10s
        if refreshSlow {
            let metaKeys: [URLResourceKey] = [
                .volumeNameKey,
                .volumeIsInternalKey,
                .volumeIsLocalKey,
            ]
            if let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: metaKeys, options: [.skipHiddenVolumes]) {
                var vols: [BSKDiskVolume] = []
                for url in urls {
                    var st = statfs()
                    guard statfs(url.path, &st) == 0 else { continue }
                    let blockSize = UInt64(st.f_bsize)
                    let totalBytes = UInt64(st.f_blocks) &* blockSize
                    guard totalBytes > 0 else { continue }
                    let availBytes = UInt64(st.f_bavail) &* blockSize
                    let usedBytes = totalBytes > availBytes ? (totalBytes - availBytes) : 0
                    let rv = try? url.resourceValues(forKeys: Set(metaKeys))
                    let totGB = ((Double(totalBytes) / gib) * 10.0).rounded() / 10.0
                    let usedGB = ((Double(usedBytes) / gib) * 10.0).rounded() / 10.0
                    let freeGB = ((Double(availBytes) / gib) * 10.0).rounded() / 10.0
                    let pct = ((Double(usedBytes) / Double(totalBytes)) * 1000.0).rounded() / 10.0
                    vols.append(BSKDiskVolume(
                        name: rv?.volumeName ?? url.lastPathComponent,
                        mount: url.path,
                        total_gb: totGB,
                        used_gb: usedGB,
                        free_gb: freeGB,
                        used_pct: pct,
                        is_internal: rv?.volumeIsInternal ?? false
                    ))
                }
                cachedVolumes = vols
            }

            let smart = readNVMeSMART()
            cachedSmartStatus = smart.status
            cachedSmartWearPct = smart.wearPct
            cachedSmartTempC = smart.tempC
        }

        t.volumes = cachedVolumes
        t.disk_smart_status = cachedSmartStatus
        t.disk_smart_wear_pct = cachedSmartWearPct
        t.disk_smart_temp_c = cachedSmartTempC
    }

    private func readNVMeSMART() -> (status: String, wearPct: Int, tempC: Int) {
        var status = ""
        var wearPct = -1
        var tempC = 0

        let userClientUUID = CFUUIDGetConstantUUIDWithBytes(
            nil, 0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F,
            0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F
        )
        let plugInUUID = CFUUIDGetConstantUUIDWithBytes(
            nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )
        let smartInterfaceUUID = CFUUIDGetConstantUUIDWithBytes(
            nil, 0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF,
            0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6
        )

        // 1. Direct NVMe SMART log page via NVMeSMARTLib.plugin (zero root, works on Apple Silicon internal SSD)
        if let matching = IOServiceMatching("IOBlockStorageDevice") {
            var iterator: io_iterator_t = 0
            if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
                defer { IOObjectRelease(iterator) }
                var entry = IOIteratorNext(iterator)
                while entry != 0 {
                    defer {
                        IOObjectRelease(entry)
                        entry = IOIteratorNext(iterator)
                    }
                    var propsRef: Unmanaged<CFMutableDictionary>?
                    guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                          let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                        continue
                    }
                    let smartCapable = (dict["NVMe SMART Capable"] as? NSNumber)?.boolValue ?? false
                    guard smartCapable else { continue }
                    let proto = dict["Protocol Characteristics"] as? [String: Any]
                    let loc = (proto?["Physical Interconnect Location"] as? String) ?? ""
                    let isInternal = loc.isEmpty || loc == "Internal"
                    if !isInternal && !status.isEmpty { continue }

                    var plugInPtr: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
                    var score: Int32 = 0
                    let kr = IOCreatePlugInInterfaceForService(entry, userClientUUID, plugInUUID, &plugInPtr, &score)
                    if kr == KERN_SUCCESS, let plugIn = plugInPtr {
                        defer { IODestroyPlugInInterface(plugIn) }
                        if let vtable = plugIn.pointee, let qi = vtable.pointee.QueryInterface {
                            var rawIface: UnsafeMutableRawPointer?
                            let qres = qi(plugIn, CFUUIDGetUUIDBytes(smartInterfaceUUID), &rawIface)
                            if qres == S_OK, let rawIface {
                                let ifacePtrPtr = rawIface.assumingMemoryBound(to: UnsafeMutablePointer<BSKNVMeSMARTInterfaceLayout>?.self)
                                if let smartVtable = ifacePtrPtr.pointee {
                                    defer { _ = smartVtable.pointee.Release?(rawIface) }
                                    if let readFn = smartVtable.pointee.SMARTReadData {
                                        var buf = [UInt8](repeating: 0, count: 512)
                                        let rkr = buf.withUnsafeMutableBytes { rawBuf in
                                            readFn(rawIface, rawBuf.baseAddress)
                                        }
                                        if rkr == KERN_SUCCESS {
                                            let critWarn = buf[0]
                                            status = (critWarn == 0) ? "Verified" : "Warning"
                                            let tempK = UInt16(buf[1]) | (UInt16(buf[2]) << 8)
                                            if tempK > 273 && tempK < 400 {
                                                tempC = Int(tempK) - 273
                                            }
                                            wearPct = Int(buf[5])
                                            if isInternal { return (status, wearPct, tempC) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if status.isEmpty {
                        status = "Verified"
                    }
                }
            }
        }

        // 2. Fallback: inspect NVMe controller IORegistry properties
        if status.isEmpty || wearPct < 0 || tempC == 0 {
            for className in ["IONVMeController", "AppleANS3NVMeController", "AppleANS3CGv2Controller", "AppleNVMeController"] {
                guard let matching = IOServiceMatching(className) else { continue }
                var iterator: io_iterator_t = 0
                guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { continue }
                defer { IOObjectRelease(iterator) }
                var entry = IOIteratorNext(iterator)
                while entry != 0 {
                    defer {
                        IOObjectRelease(entry)
                        entry = IOIteratorNext(iterator)
                    }
                    var propsRef: Unmanaged<CFMutableDictionary>?
                    guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                          let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                        continue
                    }
                    if let smartDict = dict["SMART"] as? [String: Any] {
                        if let cw = (smartDict["Critical Warning"] as? NSNumber)?.intValue {
                            status = (cw == 0) ? "Verified" : "Warning"
                        }
                        if wearPct < 0, let pu = (smartDict["Percentage Used"] as? NSNumber)?.intValue {
                            wearPct = pu
                        }
                        if tempC == 0, let tp = (smartDict["Temperature"] as? NSNumber)?.intValue {
                            tempC = tp > 200 ? (tp - 273) : tp
                        }
                    }
                    if status.isEmpty, let nand = dict["AppleNANDStatus"] as? String, nand == "Ready" {
                        status = "Verified"
                    }
                }
            }
        }

        return (status, wearPct, tempC)
    }

    // MARK: - Network (getifaddrs + CoreWLAN + SystemConfiguration + Async Ping / Opt-In Public IP)

    private func sampleNetwork(into t: inout BSKSystemTelemetry) {
        // CoreWLAN Wi-Fi & DNS (cached 3s to avoid per-second airportd XPC churn)
        let nowNet = CFAbsoluteTimeGetCurrent()
        if lastWifiRefreshTime == 0 || (nowNet - lastWifiRefreshTime) >= 3.0 {
            lastWifiRefreshTime = nowNet
            cachedWifiIfaceName = ""
            cachedWifiSsid = ""
            cachedWifiRssi = 0
            cachedWifiNoise = 0
            cachedWifiTxRate = 0
            cachedWifiChannel = 0
            cachedWifiBand = ""
            if let wifi = CWWiFiClient.shared().interface() {
                cachedWifiIfaceName = wifi.interfaceName ?? ""
                cachedWifiSsid = wifi.ssid() ?? ""
                cachedWifiRssi = wifi.rssiValue()
                cachedWifiNoise = wifi.noiseMeasurement()
                cachedWifiTxRate = (wifi.transmitRate() * 10.0).rounded() / 10.0
                if let ch = wifi.wlanChannel() {
                    cachedWifiChannel = ch.channelNumber
                    switch ch.channelBand {
                    case .band2GHz: cachedWifiBand = "2.4 GHz"
                    case .band5GHz: cachedWifiBand = "5 GHz"
                    case .band6GHz: cachedWifiBand = "6 GHz"
                    case .bandUnknown: cachedWifiBand = ""
                    @unknown default: cachedWifiBand = ""
                    }
                }
            }
            if let rawDns = SCDynamicStoreCopyValue(nil, "State:/Network/Global/DNS" as CFString),
               let dnsDict = rawDns as? [String: Any],
               let servers = dnsDict["ServerAddresses"] as? [String] {
                cachedDnsServers = servers
            } else {
                cachedDnsServers = []
            }
        }
        let wifiIfaceName = cachedWifiIfaceName
        t.wifi_ssid = cachedWifiSsid
        t.wifi_rssi = cachedWifiRssi
        t.wifi_noise = cachedWifiNoise
        t.wifi_tx_rate_mbps = cachedWifiTxRate
        t.wifi_channel = cachedWifiChannel
        t.wifi_band = cachedWifiBand
        t.net_dns_servers = cachedDnsServers

        // Per-interface getifaddrs scan
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            copyCachedNetProbe(into: &t)
            return
        }
        defer { freeifaddrs(ifaddrPtr) }

        struct IfAccum {
            var ip: String = ""
            var rxBytes: UInt64 = 0
            var txBytes: UInt64 = 0
            var up: Bool = false
            var hasLink: Bool = false
        }

        var ifMap: [String: IfAccum] = [:]
        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0
        var activeIface = ""
        var activeIP = ""

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let ifa = cur.pointee
            let flags = Int32(ifa.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoop = (flags & IFF_LOOPBACK) != 0
            if !isLoop, let addr = ifa.ifa_addr {
                let name = String(cString: ifa.ifa_name)
                let family = Int32(addr.pointee.sa_family)
                let trackable = name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("bridge")
                if trackable {
                    var acc = ifMap[name] ?? IfAccum()
                    if isUp { acc.up = true }
                    if family == AF_LINK, let data = ifa.ifa_data {
                        let ifd = data.assumingMemoryBound(to: if_data.self).pointee
                        let ib = UInt64(ifd.ifi_ibytes)
                        let ob = UInt64(ifd.ifi_obytes)
                        acc.rxBytes &+= ib
                        acc.txBytes &+= ob
                        acc.hasLink = true
                        if isUp && name.hasPrefix("en") {
                            rxTotal &+= ib
                            txTotal &+= ob
                        }
                    } else if family == AF_INET && isUp {
                        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                            let ip = ccharsToString(host)
                            if !ip.hasPrefix("169.254.") {
                                if acc.ip.isEmpty { acc.ip = ip }
                                if name.hasPrefix("en") && activeIP.isEmpty {
                                    activeIface = name
                                    activeIP = ip
                                }
                            }
                        }
                    }
                    ifMap[name] = acc
                }
            }
            ptr = ifa.ifa_next
        }

        t.net_iface = activeIface.isEmpty ? (wifiIfaceName.isEmpty ? "en0" : wifiIfaceName) : activeIface
        t.net_local_ip = activeIP

        let now = CFAbsoluteTimeGetCurrent()
        let dt = (prevNetTime > 0 && now > prevNetTime) ? (now - prevNetTime) : 0.0
        if prevNetTime == 0 {
            baseNetRxBytes = rxTotal
            baseNetTxBytes = txTotal
        } else if dt > 0 {
            if rxTotal >= prevNetRxBytes {
                t.net_rx_bps = (Double(rxTotal - prevNetRxBytes) / dt).rounded()
            }
            if txTotal >= prevNetTxBytes {
                t.net_tx_bps = (Double(txTotal - prevNetTxBytes) / dt).rounded()
            }
        }
        prevNetRxBytes = rxTotal
        prevNetTxBytes = txTotal
        prevNetTime = now

        var nextIfRx: [String: UInt64] = [:]
        var nextIfTx: [String: UInt64] = [:]
        var ifList: [BSKNetInterface] = []
        for (name, acc) in ifMap {
            nextIfRx[name] = acc.rxBytes
            nextIfTx[name] = acc.txBytes
            // Keep physical `en*` that are up or have IP, and tunnels/bridges that have an active IP
            let include = (name.hasPrefix("en") && (acc.up || !acc.ip.isEmpty)) || (!acc.ip.isEmpty && acc.up)
            guard include else { continue }
            var ifRxBps = 0.0
            var ifTxBps = 0.0
            if dt > 0 {
                if let pRx = prevIfRxBytes[name], acc.rxBytes >= pRx {
                    ifRxBps = (Double(acc.rxBytes - pRx) / dt).rounded()
                }
                if let pTx = prevIfTxBytes[name], acc.txBytes >= pTx {
                    ifTxBps = (Double(acc.txBytes - pTx) / dt).rounded()
                }
            }
            let isWifi = !wifiIfaceName.isEmpty && name == wifiIfaceName
            ifList.append(BSKNetInterface(
                name: name,
                ip: acc.ip,
                rx_bps: ifRxBps,
                tx_bps: ifTxBps,
                is_wifi: isWifi,
                up: acc.up
            ))
        }
        prevIfRxBytes = nextIfRx
        prevIfTxBytes = nextIfTx

        ifList.sort { a, b in
            if a.is_wifi != b.is_wifi { return a.is_wifi }
            if a.ip.isEmpty != b.ip.isEmpty { return !a.ip.isEmpty }
            return a.name < b.name
        }
        t.net_interfaces = ifList

        let mib = 1024.0 * 1024.0
        if rxTotal >= baseNetRxBytes {
            t.net_session_rx_mb = ((Double(rxTotal - baseNetRxBytes) / mib) * 10.0).rounded() / 10.0
        }
        if txTotal >= baseNetTxBytes {
            t.net_session_tx_mb = ((Double(txTotal - baseNetTxBytes) / mib) * 10.0).rounded() / 10.0
        }

        copyCachedNetProbe(into: &t)
        triggerBackgroundNetProbeIfNeeded(now: now)
    }

    private func copyCachedNetProbe(into t: inout BSKSystemTelemetry) {
        netProbeLock.lock()
        t.net_ping_ms = cachedPingMs
        t.net_online = cachedOnline
        t.net_public_ip = publicIpEnabled ? cachedPublicIp : ""
        t.net_public_country = publicIpEnabled ? cachedPublicCountry : ""
        netProbeLock.unlock()
    }

    private func triggerBackgroundNetProbeIfNeeded(now: CFAbsoluteTime) {
        netProbeLock.lock()
        let shouldRun = !netProbeInFlight && (lastNetProbeTime == 0 || (now - lastNetProbeTime) >= 30.0)
        let fetchPublic = publicIpEnabled
        if shouldRun {
            netProbeInFlight = true
            lastNetProbeTime = now
        }
        netProbeLock.unlock()

        guard shouldRun else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let pingMs = Self.tcpConnectLatencyMs(host: "1.1.1.1", port: 443, timeoutMs: 2000)
            let online = pingMs >= 0

            self.netProbeLock.lock()
            self.cachedPingMs = pingMs
            self.cachedOnline = online
            self.netProbeLock.unlock()

            if fetchPublic && online {
                let (ip, country) = Self.fetchPublicIpSync()
                self.netProbeLock.lock()
                if self.publicIpEnabled {
                    if !ip.isEmpty { self.cachedPublicIp = ip }
                    if !country.isEmpty { self.cachedPublicCountry = country }
                }
                self.netProbeLock.unlock()
            }

            self.netProbeLock.lock()
            self.netProbeInFlight = false
            self.netProbeLock.unlock()
        }
    }

    /// Non-blocking POSIX TCP connect latency probe (`socket`/`connect`/`poll`) with bounded timeout.
    private static func tcpConnectLatencyMs(host: String, port: UInt16, timeoutMs: Int32) -> Double {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        defer { Darwin.close(fd) }

        let origFlags = Darwin.fcntl(fd, F_GETFL, 0)
        guard origFlags >= 0, Darwin.fcntl(fd, F_SETFL, origFlags | O_NONBLOCK) == 0 else {
            return -1
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard host.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
            return -1
        }

        let start = CFAbsoluteTimeGetCurrent()
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc == 0 {
            return ((CFAbsoluteTimeGetCurrent() - start) * 1000.0 * 10.0).rounded() / 10.0
        }
        if errno != EINPROGRESS {
            return -1
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pr = Darwin.poll(&pfd, 1, timeoutMs)
        guard pr > 0 && (pfd.revents & Int16(POLLOUT)) != 0 else {
            return -1
        }

        var soErr: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        guard Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &soLen) == 0, soErr == 0 else {
            return -1
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return (elapsedMs * 10.0).rounded() / 10.0
    }

    private static func fetchPublicIpSync() -> (String, String) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 3.0
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        func fetchJSON(_ urlStr: String) -> [String: Any]? {
            guard let url = URL(string: urlStr) else { return nil }
            let box = NetResultBox()
            let sem = DispatchSemaphore(value: 0)
            let task = session.dataTask(with: url) { data, resp, _ in
                if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode), let data {
                    box.data = data
                }
                sem.signal()
            }
            task.resume()
            _ = sem.wait(timeout: .now() + 3.2)
            guard let data = box.data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            return obj
        }

        if let dict = fetchJSON("https://ipwho.is/"),
           let ip = dict["ip"] as? String, !ip.isEmpty {
            let country = (dict["country"] as? String) ?? (dict["country_code"] as? String) ?? ""
            return (ip, country)
        }
        if let dict = fetchJSON("https://api.ipify.org?format=json"),
           let ip = dict["ip"] as? String, !ip.isEmpty {
            return (ip, "")
        }
        return ("", "")
    }

    private final class NetResultBox: @unchecked Sendable {
        var data: Data?
    }

    // MARK: - Battery (AppleSmartBattery IOKit + Low Power Mode)

    private func sampleBattery(into t: inout BSKSystemTelemetry) {
        t.battery_low_power_mode = ProcessInfo.processInfo.isLowPowerModeEnabled

        guard let matching = IOServiceMatching("AppleSmartBattery") else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        let entry = IOIteratorNext(iterator)
        guard entry != 0 else { return }
        defer { IOObjectRelease(entry) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return
        }

        t.battery_present = true
        t.battery_pct = (dict["CurrentCapacity"] as? NSNumber)?.intValue ?? 0
        t.battery_charging = (dict["IsCharging"] as? NSNumber)?.boolValue ?? false
        t.battery_ac = (dict["ExternalConnected"] as? NSNumber)?.boolValue ?? true
        t.battery_cycles = (dict["CycleCount"] as? NSNumber)?.intValue ?? 0
        t.battery_fully_charged = (dict["FullyCharged"] as? NSNumber)?.boolValue ?? false
        let optEngaged = (dict["OptimizedBatteryChargingEngaged"] as? NSNumber)?.boolValue ?? false
        let chgInhibit = (dict["ChargeInhibit"] as? NSNumber)?.boolValue ?? false
        t.battery_optimized_charging = optEngaged || chgInhibit

        let rawMax = (dict["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
            ?? (dict["NominalChargeCapacity"] as? NSNumber)?.doubleValue ?? 0
        let design = (dict["DesignCapacity"] as? NSNumber)?.doubleValue ?? 0
        if rawMax > 0 && design > 0 {
            t.battery_health_pct = min(100, max(1, Int(((rawMax / design) * 100.0).rounded())))
        } else {
            t.battery_health_pct = (dict["MaxCapacity"] as? NSNumber)?.intValue ?? 100
        }

        let mv = (dict["Voltage"] as? NSNumber)?.doubleValue ?? 0
        let ma = (dict["InstantAmperage"] as? NSNumber)?.int64Value ?? 0
        t.battery_voltage_v = ((mv / 1000.0) * 100.0).rounded() / 100.0
        t.battery_watts = (((mv * Double(abs(ma))) / 1_000_000.0) * 10.0).rounded() / 10.0

        if let rawTemp = (dict["Temperature"] as? NSNumber)?.doubleValue, rawTemp > 0 {
            t.battery_temp_c = ((rawTemp / 100.0) * 10.0).rounded() / 10.0
        }
        if let rem = (dict["TimeRemaining"] as? NSNumber)?.intValue, rem > 0, rem < 60000 {
            t.battery_time_min = rem
        }
        if let ad = dict["AdapterDetails"] as? [String: Any],
           let w = (ad["Watts"] as? NSNumber)?.intValue {
            t.battery_adapter_watts = w
        }
    }

    // MARK: - Sensors, Apple Silicon IOHID Die Temps & AppleSMC

    private func sampleSensors(into t: inout BSKSystemTelemetry) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: t.thermal_state = "Nominal"
        case .fair: t.thermal_state = "Fair"
        case .serious: t.thermal_state = "Serious"
        case .critical: t.thermal_state = "Critical"
        @unknown default: t.thermal_state = "Unknown"
        }

        var list: [BSKSensorReading] = []
        var seenKeys = Set<String>()
        func addSensor(_ r: BSKSensorReading) {
            if seenKeys.insert(r.key).inserted {
                list.append(r)
            }
        }

        if t.battery_present && t.battery_temp_c > 0 {
            addSensor(BSKSensorReading(key: "battery_temp", label: "Battery Temperature", value: t.battery_temp_c, unit: "°C"))
        }
        if t.battery_present && t.battery_voltage_v > 0 {
            addSensor(BSKSensorReading(key: "battery_voltage", label: "Battery Voltage", value: t.battery_voltage_v, unit: "V"))
        }
        if t.battery_present && t.battery_watts > 0 {
            addSensor(BSKSensorReading(key: "battery_power", label: "Battery Power", value: t.battery_watts, unit: "W"))
        }

        var cpuTemps: [Double] = []
        var gpuTemps: [Double] = []
        var socTemps: [Double] = []

        // 1 & 2. IOHID & AppleSMC temperature/fan sweeps (cached 2s to cut background CPU)
        let nowSens = CFAbsoluteTimeGetCurrent()
        if lastSensorRefreshTime == 0 || (nowSens - lastSensorRefreshTime) >= 2.0 {
            lastSensorRefreshTime = nowSens
            cachedHidSensors = readIOHIDTemperatureSensors()
            let (s, f) = readSMCSensorsAndFans()
            cachedSmcSensors = s
            cachedSmcFans = f
        }
        let hidSensors = cachedHidSensors
        for r in hidSensors {
            addSensor(r)
            let upper = r.label.uppercased()
            if upper.contains("PMU TDIE") || upper.contains("EACC") || upper.contains("PACC") || upper.contains("CPU") {
                cpuTemps.append(r.value)
            }
            if upper.contains("GPU") || upper.hasPrefix("TG") {
                gpuTemps.append(r.value)
            }
            if upper.contains("SOC") || upper.contains("PMU") {
                socTemps.append(r.value)
            }
        }

        let smcSensors = cachedSmcSensors
        let smcFans = cachedSmcFans
        for r in smcSensors {
            addSensor(r)
            if r.unit == "°C" {
                let k = r.key
                let upper = r.label.uppercased()
                if upper.contains("CPU") || k.hasPrefix("Tp") || k.hasPrefix("Te") || k.hasPrefix("Tf0") || k.hasPrefix("Tf4") || k == "TC0P" {
                    cpuTemps.append(r.value)
                } else if upper.contains("GPU") || k.hasPrefix("Tg") || k.hasPrefix("Tf1") || k.hasPrefix("Tf2") {
                    gpuTemps.append(r.value)
                } else if upper.contains("SOC") || k.hasPrefix("Ts") || k.hasPrefix("Tm") {
                    socTemps.append(r.value)
                }
            }
        }

        if !cpuTemps.isEmpty {
            let mean = cpuTemps.reduce(0.0, +) / Double(cpuTemps.count)
            t.cpu_temp_c = (mean * 10.0).rounded() / 10.0
        }
        if !gpuTemps.isEmpty {
            let mean = gpuTemps.reduce(0.0, +) / Double(gpuTemps.count)
            t.gpu_temp_c = (mean * 10.0).rounded() / 10.0
        }
        if !socTemps.isEmpty {
            let mean = socTemps.reduce(0.0, +) / Double(socTemps.count)
            t.soc_temp_c = (mean * 10.0).rounded() / 10.0
        } else if t.cpu_temp_c > 0 || t.gpu_temp_c > 0 {
            t.soc_temp_c = max(t.cpu_temp_c, t.gpu_temp_c)
        }

        t.sensors = list
        t.fan_rpms = smcFans
    }

    private func readIOHIDTemperatureSensors() -> [BSKSensorReading] {
        if !iohidChecked {
            iohidChecked = true
            iohidBridge = IOHIDBridge.load()
            if let bridge = iohidBridge, let client = bridge.create(kCFAllocatorDefault) {
                let matching: [String: Any] = [
                    "PrimaryUsagePage": 0xff00,
                    "PrimaryUsage": 5,
                ]
                bridge.setMatching(client, matching as CFDictionary)
                iohidClient = client
            }
        }
        guard let bridge = iohidBridge, let client = iohidClient else { return [] }
        guard let servicesArr = bridge.copyServices(client)?.takeRetainedValue() else { return [] }

        let count = CFArrayGetCount(servicesArr)
        guard count > 0 else { return [] }

        let kIOHIDEventTypeTemperature: Int64 = 15
        let kIOHIDEventFieldTemperatureLevel: UInt32 = 15 << 16
        var out: [BSKSensorReading] = []
        out.reserveCapacity(min(count, 48))

        for i in 0..<count {
            guard let rawSvc = CFArrayGetValueAtIndex(servicesArr, i) else { continue }
            let svc = UnsafeMutableRawPointer(mutating: rawSvc)
            guard let prodRef = bridge.copyProperty(svc, "Product" as CFString)?.takeRetainedValue(),
                  let name = prodRef as? String, !name.isEmpty else {
                continue
            }
            guard let ev = bridge.copyEvent(svc, kIOHIDEventTypeTemperature, 0, 0) else {
                continue
            }
            let temp = bridge.getFloatValue(ev, kIOHIDEventFieldTemperatureLevel)
            Unmanaged<AnyObject>.fromOpaque(ev).release()

            guard temp.isFinite && temp >= 10.0 && temp <= 120.0 else { continue }
            let rounded = (temp * 10.0).rounded() / 10.0
            let key = "hid_" + name.lowercased().replacingOccurrences(of: " ", with: "_")
            out.append(BSKSensorReading(key: key, label: name, value: rounded, unit: "°C"))
        }
        return out
    }

    // MARK: - Apple Silicon Power & P/E Frequencies (libIOReport.dylib + pmgr)

    private func loadPmgrFreqTablesIfNeeded() {
        guard !pmgrChecked else { return }
        pmgrChecked = true

        guard let matching = IOServiceMatching("AppleARMIODevice") else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        func parseVoltageStatesMHz(_ data: Data) -> [Int] {
            var freqs: [Int] = []
            let count = data.count / 8
            freqs.reserveCapacity(count)
            data.withUnsafeBytes { raw in
                for i in 0..<count {
                    let f = raw.loadUnaligned(fromByteOffset: i * 8, as: UInt32.self).littleEndian
                    if f == 0 { continue }
                    let mhz: Int
                    if f > 100_000_000 {
                        mhz = Int(f / 1_000_000)
                    } else if f > 100_000 {
                        mhz = Int(f / 1_000)
                    } else {
                        mhz = Int(f)
                    }
                    if mhz >= 200 && mhz <= 8000 {
                        freqs.append(mhz)
                    }
                }
            }
            return freqs
        }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var nameBuf = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry, &nameBuf) == KERN_SUCCESS else { continue }
            if ccharsToString(nameBuf) != "pmgr" { continue }

            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                break
            }
            if let eData = dict["voltage-states1-sram"] as? Data {
                eCoreFreqTableMHz = parseVoltageStatesMHz(eData)
            }
            if let pData = dict["voltage-states5-sram"] as? Data {
                pCoreFreqTableMHz = parseVoltageStatesMHz(pData)
            }
            break
        }
    }

    private func setupIOReportIfNeeded() {
        guard !ioreportChecked else { return }
        ioreportChecked = true
        guard let bridge = IOReportBridge.load() else { return }
        ioreportBridge = bridge

        // 1. Energy Model subscription
        if let rawCh = bridge.copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
           let mutCh = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawCh) {
            var subbedOut: Unmanaged<CFMutableDictionary>?
            if let sub = bridge.createSubscription(nil, mutCh, &subbedOut, 0, nil),
               let subbed = subbedOut?.takeRetainedValue() {
                energySub = sub
                energySubbed = subbed
            }
        }

        // 2. CPU Core Performance States subscription (for live P-core & E-core MHz)
        if bridge.stateGetCount != nil, bridge.stateGetName != nil, bridge.stateGetResidency != nil,
           let rawCh = bridge.copyChannels("CPU Stats" as CFString, "CPU Core Performance States" as CFString, 0, 0, 0)?.takeRetainedValue(),
           let mutCh = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawCh) {
            var subbedOut: Unmanaged<CFMutableDictionary>?
            if let sub = bridge.createSubscription(nil, mutCh, &subbedOut, 0, nil),
               let subbed = subbedOut?.takeRetainedValue() {
                cpuFreqSub = sub
                cpuFreqSubbed = subbed
            }
        }
    }

    private func sampleIOReportPowerAndFreq(into t: inout BSKSystemTelemetry) {
        loadPmgrFreqTablesIfNeeded()
        setupIOReportIfNeeded()
        guard let bridge = ioreportBridge else { return }

        let now = CFAbsoluteTimeGetCurrent()

        // 1. Power watts from Energy Model delta (zero sleep — uses prevEnergySample across ticks)
        if let sub = energySub, let subbed = energySubbed,
           let curSample = bridge.createSamples(sub, subbed, nil)?.takeRetainedValue() {
            if let prev = prevEnergySample, prevEnergyTime > 0, (now - prevEnergyTime) > 0.05 {
                let dt = now - prevEnergyTime
                if let delta = bridge.createSamplesDelta(prev, curSample, nil)?.takeRetainedValue() {
                    var cpuW = 0.0
                    var gpuW = 0.0
                    var aneW = 0.0
                    var dramW = 0.0
                    var explicitPkgW = 0.0

                    _ = bridge.iterate(delta) { ch in
                        let group = (bridge.getGroup(ch)?.takeUnretainedValue() as String?) ?? ""
                        guard group == "Energy Model" else { return 0 }
                        let name = (bridge.getChannelName(ch)?.takeUnretainedValue() as String?) ?? ""
                        let unit = ((bridge.getUnitLabel(ch)?.takeUnretainedValue() as String?) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let rawVal = bridge.simpleGetInt(ch, 0)
                        guard rawVal > 0 else { return 0 }

                        let watts: Double
                        switch unit {
                        case "mJ": watts = Double(rawVal) / (dt * 1_000.0)
                        case "uJ": watts = Double(rawVal) / (dt * 1_000_000.0)
                        case "nJ": watts = Double(rawVal) / (dt * 1_000_000_000.0)
                        case "J": watts = Double(rawVal) / dt
                        default: return 0
                        }
                        guard watts.isFinite && watts >= 0.0 && watts < 300.0 else { return 0 }

                        if name == "CPU Energy" {
                            cpuW = watts
                        } else if name == "GPU Energy" {
                            gpuW = watts
                        } else if name.hasPrefix("ANE") {
                            aneW += watts
                        } else if name == "DRAM" || name == "GPU SRAM" {
                            dramW += watts
                        } else if name == "Package Energy" || name == "SOC Energy" {
                            explicitPkgW = watts
                        }
                        return 0
                    }

                    t.cpu_watts = (cpuW * 100.0).rounded() / 100.0
                    t.gpu_watts = (gpuW * 100.0).rounded() / 100.0
                    t.ane_watts = (aneW * 100.0).rounded() / 100.0
                    let pkg = explicitPkgW > 0 ? explicitPkgW : (cpuW + gpuW + aneW + dramW)
                    t.package_watts = (pkg * 100.0).rounded() / 100.0
                }
            }
            prevEnergySample = curSample
            prevEnergyTime = now
        }

        // 2. Live P-core & E-core residency-weighted MHz from CPU Core Performance States
        if let sub = cpuFreqSub, let subbed = cpuFreqSubbed,
           let stateCountFn = bridge.stateGetCount,
           let stateNameFn = bridge.stateGetName,
           let stateResFn = bridge.stateGetResidency,
           let curSample = bridge.createSamples(sub, subbed, nil)?.takeRetainedValue() {
            if let prev = prevCpuFreqSample,
               let delta = bridge.createSamplesDelta(prev, curSample, nil)?.takeRetainedValue() {
                var eWeighted = 0.0
                var eTotalRes = 0.0
                var pWeighted = 0.0
                var pTotalRes = 0.0

                let eTable = eCoreFreqTableMHz
                let pTable = pCoreFreqTableMHz

                _ = bridge.iterate(delta) { ch in
                    let name = (bridge.getChannelName(ch)?.takeUnretainedValue() as String?) ?? ""
                    let isE = name.hasPrefix("ECPU")
                    let isP = name.hasPrefix("PCPU")
                    guard isE || isP else { return 0 }
                    let table = isE ? eTable : pTable
                    guard !table.isEmpty else { return 0 }

                    let sc = Int(stateCountFn(ch))
                    var activeIdx = 0
                    for idx in 0..<sc {
                        let sname = (stateNameFn(ch, Int32(idx))?.takeUnretainedValue() as String?) ?? ""
                        let up = sname.uppercased()
                        if up.isEmpty || up == "IDLE" || up == "OFF" || up == "DOWN" {
                            continue
                        }
                        let res = stateResFn(ch, Int32(idx))
                        let freqMHz = table[min(activeIdx, table.count - 1)]
                        activeIdx += 1
                        if res > 0 {
                            if isE {
                                eWeighted += Double(freqMHz) * Double(res)
                                eTotalRes += Double(res)
                            } else {
                                pWeighted += Double(freqMHz) * Double(res)
                                pTotalRes += Double(res)
                            }
                        }
                    }
                    return 0
                }

                if eTotalRes > 0 {
                    t.e_core_freq_mhz = Int((eWeighted / eTotalRes).rounded())
                }
                if pTotalRes > 0 {
                    t.p_core_freq_mhz = Int((pWeighted / pTotalRes).rounded())
                }
            }
            prevCpuFreqSample = curSample
        }
    }

    // MARK: - AppleSMC Helpers

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
        var pad: UInt16 = 0
    }

    private struct SMCKeyDataPLimit {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var pad0: UInt8 = 0
        var pad1: UInt8 = 0
        var pad2: UInt8 = 0
    }

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimit()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    private func fourCC(_ s: String) -> UInt32 {
        var v: UInt32 = 0
        for b in s.utf8.prefix(4) {
            v = (v << 8) | UInt32(b)
        }
        return v
    }

    private func readSMCValue(_ conn: io_connect_t, key: String) -> Double? {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC(key)
        input.data8 = 9 // kSMCGetKeyInfo
        let inSize = MemoryLayout<SMCKeyData>.stride
        var outSize = MemoryLayout<SMCKeyData>.stride
        guard IOConnectCallStructMethod(conn, 2, &input, inSize, &output, &outSize) == KERN_SUCCESS else {
            return nil
        }
        let dataSize = output.keyInfo.dataSize
        let dataType = output.keyInfo.dataType
        guard dataSize > 0 && dataSize <= 32 else { return nil }

        input.keyInfo.dataSize = dataSize
        input.data8 = 5 // kSMCReadKey
        outSize = MemoryLayout<SMCKeyData>.stride
        guard IOConnectCallStructMethod(conn, 2, &input, inSize, &output, &outSize) == KERN_SUCCESS else {
            return nil
        }

        let b0 = output.bytes.0
        let b1 = output.bytes.1
        let b2 = output.bytes.2
        let b3 = output.bytes.3

        if dataType == fourCC("flt ") && dataSize == 4 {
            let bits = UInt32(b0) | (UInt32(b1) << 8) | (UInt32(b2) << 16) | (UInt32(b3) << 24)
            let f = Double(Float(bitPattern: bits))
            return f.isFinite ? f : nil
        }
        if dataType == fourCC("sp78") && dataSize == 2 {
            let raw = Int16(bitPattern: (UInt16(b0) << 8) | UInt16(b1))
            return Double(raw) / 256.0
        }
        if dataType == fourCC("fpe2") && dataSize == 2 {
            let raw = (UInt16(b0) << 8) | UInt16(b1)
            return Double(raw) / 4.0
        }
        if dataType == fourCC("ui8 ") && dataSize == 1 {
            return Double(b0)
        }
        return nil
    }

    private func readSMCSensorsAndFans() -> ([BSKSensorReading], [Int]) {
        guard let matching = IOServiceMatching("AppleSMC") else { return ([], []) }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return ([], []) }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else {
            return ([], [])
        }
        defer { IOServiceClose(conn) }

        var fans: [Int] = []
        if let fnum = readSMCValue(conn, key: "FNum"), fnum >= 1 && fnum <= 6 {
            for i in 0..<Int(fnum) {
                if let rpm = readSMCValue(conn, key: "F\(i)Ac"), rpm >= 0 && rpm < 15000 {
                    fans.append(Int(rpm.rounded()))
                }
            }
        }

        let probeKeys: [(String, String, String)] = [
            // Apple Silicon M1–M4 & Intel CPU thermal diodes
            ("Tp01", "CPU Core 1", "°C"),
            ("Tp05", "CPU Core 2", "°C"),
            ("Tp09", "CPU Performance Core", "°C"),
            ("Tp0D", "CPU Core 3", "°C"),
            ("Te05", "CPU Efficiency Core 1", "°C"),
            ("Te0S", "CPU Efficiency Core 2", "°C"),
            ("TC0P", "CPU Proximity", "°C"),
            // Apple Silicon M1–M4 GPU thermal diodes
            ("Tg04", "GPU Core 1", "°C"),
            ("Tg05", "GPU Cluster 1", "°C"),
            ("Tg0K", "GPU Core 2", "°C"),
            ("Tg0L", "GPU Cluster 2", "°C"),
            ("Tg0d", "GPU Core 3", "°C"),
            ("Tg0f", "GPU Core", "°C"),
            ("Tg0j", "GPU Core 4", "°C"),
            // SoC / Chassis / NAND / Power
            ("Ts0P", "Palm Rest", "°C"),
            ("Ts0S", "SoC Proximity", "°C"),
            ("TH0a", "NAND Flash", "°C"),
            ("PSTR", "System Total Power", "W"),
        ]
        var readings: [BSKSensorReading] = []
        for (k, label, unit) in probeKeys {
            if let v = readSMCValue(conn, key: k) {
                if unit == "°C" && (v < 10.0 || v > 120.0) { continue }
                if unit == "W" && (v < 0.0 || v > 300.0) { continue }
                readings.append(BSKSensorReading(key: k, label: label, value: (v * 10.0).rounded() / 10.0, unit: unit))
            }
        }
        return (readings, fans)
    }

    // MARK: - Bluetooth HID & AirPods Peripherals (Zero TCC prompt via IOKit + Bluetooth plist, cached 10s)

    private func sampleBluetoothHID(into t: inout BSKSystemTelemetry, refreshSlow: Bool) {
        guard refreshSlow else {
            t.bluetooth_devices = cachedBluetoothDevices
            return
        }
        var devicesByName: [String: BSKBluetoothDevice] = [:]
        var order: [String] = []

        func mergeDevice(_ dev: BSKBluetoothDevice) {
            let key = dev.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return }
            if var existing = devicesByName[key] {
                if existing.battery_pct <= 0 && dev.battery_pct > 0 { existing.battery_pct = dev.battery_pct }
                if existing.battery_left < 0 && dev.battery_left >= 0 { existing.battery_left = dev.battery_left }
                if existing.battery_right < 0 && dev.battery_right >= 0 { existing.battery_right = dev.battery_right }
                if existing.battery_case < 0 && dev.battery_case >= 0 { existing.battery_case = dev.battery_case }
                existing.connected = existing.connected || dev.connected
                devicesByName[key] = existing
            } else {
                devicesByName[key] = dev
                order.append(key)
            }
        }

        // 1. IOKit HID & Bluetooth device classes
        let ioClasses = [
            "AppleDeviceManagementHIDEventService",
            "AppleBluetoothHIDDevice",
            "BNBMouseDevice",
            "BNBTrackpadDevice",
            "BNBAppleKeyboardDevice",
            "IOBluetoothDevice",
        ]
        for className in ioClasses {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }

            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                defer {
                    IOObjectRelease(entry)
                    entry = IOIteratorNext(iterator)
                }
                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                    continue
                }
                let pctSingle = (dict["BatteryPercent"] as? NSNumber)?.intValue
                    ?? (dict["BatteryPercentSingle"] as? NSNumber)?.intValue
                let pctLeft = (dict["BatteryPercentLeft"] as? NSNumber)?.intValue ?? -1
                let pctRight = (dict["BatteryPercentRight"] as? NSNumber)?.intValue ?? -1
                let pctCase = (dict["BatteryPercentCase"] as? NSNumber)?.intValue ?? -1
                let hasAnyBatt = (pctSingle != nil) || pctLeft >= 0 || pctRight >= 0 || pctCase >= 0
                guard hasAnyBatt else { continue }

                let name = (dict["Product"] as? String)
                    ?? (dict["Name"] as? String)
                    ?? (dict["BTTTYName"] as? String)
                    ?? "Bluetooth Device"
                let transport = (dict["Transport"] as? String) ?? "Bluetooth"
                let summaryPct = pctSingle ?? Self.summarizeBudBattery(left: pctLeft, right: pctRight, casePct: pctCase)
                mergeDevice(BSKBluetoothDevice(
                    name: name,
                    battery_pct: summaryPct,
                    transport: transport,
                    battery_left: pctLeft,
                    battery_right: pctRight,
                    battery_case: pctCase,
                    connected: true
                ))
            }
        }

        // 2. Read-only /Library/Preferences/com.apple.Bluetooth.plist DeviceCache (AirPods L/R/Case, zero TCC)
        if let plist = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.Bluetooth.plist") as? [String: Any],
           let cache = plist["DeviceCache"] as? [String: [String: Any]] {
            for (_, devDict) in cache {
                guard let name = devDict["Name"] as? String, !name.isEmpty else { continue }
                let pctSingle = (devDict["BatteryPercentSingle"] as? NSNumber)?.intValue
                    ?? (devDict["BatteryPercentCombined"] as? NSNumber)?.intValue
                    ?? (devDict["BatteryPercent"] as? NSNumber)?.intValue
                let pctLeft = (devDict["BatteryPercentLeft"] as? NSNumber)?.intValue ?? -1
                let pctRight = (devDict["BatteryPercentRight"] as? NSNumber)?.intValue ?? -1
                let pctCase = (devDict["BatteryPercentCase"] as? NSNumber)?.intValue ?? -1
                let hasAnyBatt = (pctSingle != nil) || pctLeft >= 0 || pctRight >= 0 || pctCase >= 0
                guard hasAnyBatt else { continue }

                let connected = (devDict["Connected"] as? NSNumber)?.boolValue ?? false
                let summaryPct = pctSingle ?? Self.summarizeBudBattery(left: pctLeft, right: pctRight, casePct: pctCase)
                mergeDevice(BSKBluetoothDevice(
                    name: name,
                    battery_pct: summaryPct,
                    transport: "Bluetooth",
                    battery_left: pctLeft,
                    battery_right: pctRight,
                    battery_case: pctCase,
                    connected: connected
                ))
            }
        }

        cachedBluetoothDevices = order.compactMap { devicesByName[$0] }
        t.bluetooth_devices = cachedBluetoothDevices
    }

    private static func summarizeBudBattery(left: Int, right: Int, casePct: Int) -> Int {
        if left >= 0 && right >= 0 { return min(left, right) }
        if left >= 0 { return left }
        if right >= 0 { return right }
        if casePct >= 0 { return casePct }
        return 0
    }

    // MARK: - Top Processes (In-Process libproc + proc_pid_rusage RUSAGE_INFO_V4 — Zero ps Spawn, cached 2s)

    private func sampleTopProcesses(into t: inout BSKSystemTelemetry, now: CFAbsoluteTime) {
        if lastProcRefreshTime > 0 && (now - lastProcRefreshTime) < 2.0 {
            t.top_cpu_procs = cachedTopCpuProcs
            t.top_mem_procs = cachedTopMemProcs
            t.top_disk_procs = cachedTopDiskProcs
            return
        }
        let dtSec = (prevProcTime > 0 && now > prevProcTime) ? (now - prevProcTime) : 0.0
        let dtNs = dtSec * 1_000_000_000.0

        let bufBytes = proc_listallpids(nil, 0)
        guard bufBytes > 0 else { return }
        let cap = Int(bufBytes) + 64
        var pids = [pid_t](repeating: 0, count: cap)
        let actualBytes = proc_listallpids(&pids, Int32(cap * MemoryLayout<pid_t>.stride))
        guard actualBytes > 0 else { return }
        let count = min(cap, Int(actualBytes))

        var newCpuNs: [Int32: UInt64] = [:]
        newCpuNs.reserveCapacity(count)
        var newDiskBytes: [Int32: UInt64] = [:]
        newDiskBytes.reserveCapacity(count)
        var items: [BSKTopProcess] = []
        items.reserveCapacity(128)

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
        var nameBuf = [CChar](repeating: 0, count: 256)

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }
            var ti = proc_taskinfo()
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, taskInfoSize)
            if res != taskInfoSize { continue }

            let totalNs = ti.pti_total_user &+ ti.pti_total_system
            newCpuNs[pid] = totalNs

            var cpuPct = 0.0
            if dtNs > 10_000_000.0, let prev = prevProcCpuNs[pid], totalNs >= prev {
                cpuPct = ((Double(totalNs - prev) / dtNs) * 1000.0).rounded() / 10.0
            }
            let memMb = ((Double(ti.pti_resident_size) / (1024.0 * 1024.0)) * 10.0).rounded() / 10.0

            var diskBps = 0.0
            var ruv4 = rusage_info_v4()
            let rRes = withUnsafeMutablePointer(to: &ruv4) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rptr)
                }
            }
            if rRes == 0 {
                let totalDisk = ruv4.ri_diskio_bytesread &+ ruv4.ri_diskio_byteswritten
                newDiskBytes[pid] = totalDisk
                if dtSec > 0.01, let prevD = prevProcDiskBytes[pid], totalDisk >= prevD {
                    diskBps = (Double(totalDisk - prevD) / dtSec).rounded()
                }
            }

            if cpuPct < 0.2 && memMb < 32.0 && diskBps < 1024.0 { continue }

            let nlen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let pname = nlen > 0 ? ccharsToString(nameBuf) : "pid-\(pid)"
            items.append(BSKTopProcess(pid: pid, name: pname, cpu_pct: cpuPct, mem_mb: memMb, disk_bps: diskBps))
        }

        prevProcCpuNs = newCpuNs
        prevProcDiskBytes = newDiskBytes
        prevProcTime = now
        lastProcRefreshTime = now

        cachedTopCpuProcs = Array(items.sorted { $0.cpu_pct > $1.cpu_pct }.prefix(6))
        cachedTopMemProcs = Array(items.sorted { $0.mem_mb > $1.mem_mb }.prefix(6))
        cachedTopDiskProcs = Array(items.filter { $0.disk_bps > 0 }.sorted { $0.disk_bps > $1.disk_bps }.prefix(6))

        t.top_cpu_procs = cachedTopCpuProcs
        t.top_mem_procs = cachedTopMemProcs
        t.top_disk_procs = cachedTopDiskProcs
    }
}

/// Sample native macOS hardware telemetry as JSON (`bsk_read_result` retrieves the bytes).
/// Backed by a lazy 1.0s background `DispatchSourceTimer` so main-thread calls copy cached JSON in <0.05 ms.
@_cdecl("bsk_sys_telemetry_json")
public func bsk_sys_telemetry_json() -> UInt64 {
    autoreleasepool {
        let data = BSKTelemetrySampler.shared.cachedSampleJSON()
        MainActor.assumeIsolated {
            BSKHost.shared.lastResultData = data
        }
        return UInt64(data.count)
    }
}

/// Enable (`enabled != 0`) or disable (`enabled == 0`) opt-in background public IP lookup in `bsk_sys_telemetry_json`.
@_cdecl("bsk_set_public_ip_enabled")
public func bsk_set_public_ip_enabled(_ enabled: UInt8) {
    BSKTelemetrySampler.shared.setPublicIpEnabled(enabled != 0)
}
