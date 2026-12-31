import Darwin
import Foundation
import IOKit
import IOKit.ps

// MARK: - Native macOS Hardware Telemetry Collector (Zero Subprocesses, Zero Root)
//
// Collects live Apple Silicon & Intel macOS hardware telemetry directly via Mach,
// sysctl, IOKit (IOAccelerator, AppleSmartBattery, IOBlockStorageDriver, HID),
// getifaddrs, and libproc — using <1% CPU and zero subprocess forks.

public struct BSKTopProcess: Codable, Sendable {
    public var pid: Int32
    public var name: String
    public var cpu_pct: Double
    public var mem_mb: Double
}

public struct BSKDiskVolume: Codable, Sendable {
    public var name: String
    public var mount: String
    public var total_gb: Double
    public var used_gb: Double
    public var free_gb: Double
    public var used_pct: Double
    public var is_internal: Bool
}

public struct BSKBluetoothDevice: Codable, Sendable {
    public var name: String
    public var battery_pct: Int
    public var transport: String
}

public struct BSKSensorReading: Codable, Sendable {
    public var key: String
    public var label: String
    public var value: Double
    public var unit: String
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

    // Disk
    public var disk_read_bps: Double = 0
    public var disk_write_bps: Double = 0
    public var disk_total_read_gb: Double = 0
    public var disk_total_write_gb: Double = 0
    public var volumes: [BSKDiskVolume] = []

    // Network
    public var net_iface: String = ""
    public var net_local_ip: String = ""
    public var net_rx_bps: Double = 0
    public var net_tx_bps: Double = 0
    public var net_session_rx_mb: Double = 0
    public var net_session_tx_mb: Double = 0

    // Battery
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

    // Sensors & Fans
    public var thermal_state: String = "Nominal"
    public var sensors: [BSKSensorReading] = []
    public var fan_rpms: [Int] = []

    // Bluetooth HID Peripherals
    public var bluetooth_devices: [BSKBluetoothDevice] = []

    // Top Processes
    public var top_cpu_procs: [BSKTopProcess] = []
    public var top_mem_procs: [BSKTopProcess] = []
}

public final class BSKTelemetrySampler: @unchecked Sendable {
    public static let shared = BSKTelemetrySampler()

    private let lock = NSLock()
    private var prevCoreTicks: [[UInt32]] = []
    private var prevDiskReadBytes: UInt64 = 0
    private var prevDiskWriteBytes: UInt64 = 0
    private var prevDiskTime: CFAbsoluteTime = 0
    private var prevNetRxBytes: UInt64 = 0
    private var prevNetTxBytes: UInt64 = 0
    private var baseNetRxBytes: UInt64 = 0
    private var baseNetTxBytes: UInt64 = 0
    private var prevNetTime: CFAbsoluteTime = 0
    private var prevProcCpuNs: [Int32: UInt64] = [:]
    private var prevProcTime: CFAbsoluteTime = 0

    private init() {}

    public func sample() -> BSKSystemTelemetry {
        lock.lock()
        defer { lock.unlock() }

        var t = BSKSystemTelemetry()
        let pi = ProcessInfo.processInfo
        t.host_name = pi.hostName
        let osv = pi.operatingSystemVersion
        t.os_version = "macOS \(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion)"
        #if arch(arm64)
        t.arch = "arm64"
        #else
        t.arch = "x86_64"
        #endif
        t.uptime_s = Int64(pi.systemUptime)

        sampleCPU(into: &t)
        sampleGPU(into: &t)
        sampleMemory(into: &t)
        sampleDisk(into: &t)
        sampleNetwork(into: &t)
        sampleBattery(into: &t)
        sampleSensors(into: &t)
        sampleBluetoothHID(into: &t)
        sampleTopProcesses(into: &t)
        return t
    }

    public func sampleJSON() -> Data {
        let snap = sample()
        return BSKWire.encode(snap)
    }

    private func ccharsToString(_ buf: [CChar]) -> String {
        let prefix = buf.prefix { $0 != 0 }
        return String(decoding: prefix.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: - Sysctl helpers

    private func sysctlString(_ name: String) -> String {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "" }
        return ccharsToString(buf)
    }

    private func sysctlInt64(_ name: String) -> Int64 {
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

    // MARK: - CPU (Mach host_processor_info + getloadavg)

    private func sampleCPU(into t: inout BSKSystemTelemetry) {
        t.cpu_model = sysctlString("machdep.cpu.brand_string")
        t.cpu_logical_cores = Int(sysctlInt64("hw.ncpu"))
        t.cpu_p_cores = Int(sysctlInt64("hw.perflevel0.logicalcpu"))
        t.cpu_e_cores = Int(sysctlInt64("hw.perflevel1.logicalcpu"))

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
        let totalBytes = UInt64(max(0, sysctlInt64("hw.memsize")))
        let gib = 1024.0 * 1024.0 * 1024.0
        t.ram_total_gb = ((Double(totalBytes) / gib) * 100.0).rounded() / 100.0

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { iptr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, iptr, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let ps = sysctlInt64("hw.pagesize")
            let pageSize = UInt64(ps > 0 ? ps : Int64(getpagesize()))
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

    // MARK: - Disk (IOBlockStorageDriver + Mounted Volumes)

    private func sampleDisk(into t: inout BSKSystemTelemetry) {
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

        let now = CFAbsoluteTimeGetCurrent()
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

        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
        ]
        if let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) {
            var vols: [BSKDiskVolume] = []
            for url in urls {
                guard let rv = try? url.resourceValues(forKeys: Set(keys)),
                      let tot = rv.volumeTotalCapacity, tot > 0 else { continue }
                let availImportant = rv.volumeAvailableCapacityForImportantUsage
                let avail = availImportant.map { Int($0) } ?? (rv.volumeAvailableCapacity ?? 0)
                let used = max(0, tot - avail)
                let totGB = ((Double(tot) / gib) * 10.0).rounded() / 10.0
                let usedGB = ((Double(used) / gib) * 10.0).rounded() / 10.0
                let freeGB = ((Double(avail) / gib) * 10.0).rounded() / 10.0
                let pct = ((Double(used) / Double(tot)) * 1000.0).rounded() / 10.0
                vols.append(BSKDiskVolume(
                    name: rv.volumeName ?? url.lastPathComponent,
                    mount: url.path,
                    total_gb: totGB,
                    used_gb: usedGB,
                    free_gb: freeGB,
                    used_pct: pct,
                    is_internal: rv.volumeIsInternal ?? false
                ))
            }
            t.volumes = vols
        }
    }

    // MARK: - Network (getifaddrs AF_LINK + AF_INET)

    private func sampleNetwork(into t: inout BSKSystemTelemetry) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return }
        defer { freeifaddrs(ifaddrPtr) }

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
            if isUp && !isLoop, let addr = ifa.ifa_addr {
                let name = String(cString: ifa.ifa_name)
                let family = Int32(addr.pointee.sa_family)
                if family == AF_LINK && name.hasPrefix("en"), let data = ifa.ifa_data {
                    let ifd = data.assumingMemoryBound(to: if_data.self).pointee
                    rxTotal &+= UInt64(ifd.ifi_ibytes)
                    txTotal &+= UInt64(ifd.ifi_obytes)
                } else if family == AF_INET && name.hasPrefix("en") && activeIP.isEmpty {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = ccharsToString(host)
                        if !ip.hasPrefix("169.254.") {
                            activeIface = name
                            activeIP = ip
                        }
                    }
                }
            }
            ptr = ifa.ifa_next
        }

        t.net_iface = activeIface.isEmpty ? "en0" : activeIface
        t.net_local_ip = activeIP

        let now = CFAbsoluteTimeGetCurrent()
        if prevNetTime == 0 {
            baseNetRxBytes = rxTotal
            baseNetTxBytes = txTotal
        } else if now > prevNetTime {
            let dt = now - prevNetTime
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

        let mib = 1024.0 * 1024.0
        if rxTotal >= baseNetRxBytes {
            t.net_session_rx_mb = ((Double(rxTotal - baseNetRxBytes) / mib) * 10.0).rounded() / 10.0
        }
        if txTotal >= baseNetTxBytes {
            t.net_session_tx_mb = ((Double(txTotal - baseNetTxBytes) / mib) * 10.0).rounded() / 10.0
        }
    }

    // MARK: - Battery (AppleSmartBattery IOKit)

    private func sampleBattery(into t: inout BSKSystemTelemetry) {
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

    // MARK: - Sensors & Thermal State

    private func sampleSensors(into t: inout BSKSystemTelemetry) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: t.thermal_state = "Nominal"
        case .fair: t.thermal_state = "Fair"
        case .serious: t.thermal_state = "Serious"
        case .critical: t.thermal_state = "Critical"
        @unknown default: t.thermal_state = "Unknown"
        }

        var list: [BSKSensorReading] = []
        if t.battery_present && t.battery_temp_c > 0 {
            list.append(BSKSensorReading(key: "battery_temp", label: "Battery Temperature", value: t.battery_temp_c, unit: "°C"))
        }
        if t.battery_present && t.battery_voltage_v > 0 {
            list.append(BSKSensorReading(key: "battery_voltage", label: "Battery Voltage", value: t.battery_voltage_v, unit: "V"))
        }
        if t.battery_present && t.battery_watts > 0 {
            list.append(BSKSensorReading(key: "battery_power", label: "Battery Power", value: t.battery_watts, unit: "W"))
        }

        // Read-only AppleSMC probe for fan RPM & thermal sensors (gracefully skipped if unavailable)
        let (smcSensors, smcFans) = readSMCSensorsAndFans()
        list.append(contentsOf: smcSensors)
        t.sensors = list
        t.fan_rpms = smcFans
    }

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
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
    }

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimit()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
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
            ("Tp09", "CPU Performance Core", "°C"),
            ("Tp01", "CPU Efficiency Core", "°C"),
            ("TC0P", "CPU Proximity", "°C"),
            ("Tg0f", "GPU Core", "°C"),
            ("Tg05", "GPU Cluster", "°C"),
            ("Ts0P", "Palm Rest", "°C"),
            ("PSTR", "System Total Power", "W"),
        ]
        var readings: [BSKSensorReading] = []
        for (k, label, unit) in probeKeys {
            if let v = readSMCValue(conn, key: k) {
                if unit == "°C" && (v < 5.0 || v > 125.0) { continue }
                if unit == "W" && (v < 0.0 || v > 300.0) { continue }
                readings.append(BSKSensorReading(key: k, label: label, value: (v * 10.0).rounded() / 10.0, unit: unit))
            }
        }
        return (readings, fans)
    }

    // MARK: - Bluetooth HID Peripherals (Zero TCC prompt via IOKit)

    private func sampleBluetoothHID(into t: inout BSKSystemTelemetry) {
        guard let matching = IOServiceMatching("AppleDeviceManagementHIDEventService") else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        var seen = Set<String>()
        var out: [BSKBluetoothDevice] = []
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
            guard let pct = (dict["BatteryPercent"] as? NSNumber)?.intValue else { continue }
            let name = (dict["Product"] as? String) ?? "Bluetooth Device"
            let transport = (dict["Transport"] as? String) ?? "Bluetooth"
            if seen.insert(name).inserted {
                out.append(BSKBluetoothDevice(name: name, battery_pct: pct, transport: transport))
            }
        }
        t.bluetooth_devices = out
    }

    // MARK: - Top Processes (In-Process libproc — Zero ps Spawn)

    private func sampleTopProcesses(into t: inout BSKSystemTelemetry) {
        let now = CFAbsoluteTimeGetCurrent()
        let dtNs = prevProcTime > 0 && now > prevProcTime ? (now - prevProcTime) * 1_000_000_000.0 : 0.0

        let bufBytes = proc_listallpids(nil, 0)
        guard bufBytes > 0 else { return }
        let cap = Int(bufBytes) + 64
        var pids = [pid_t](repeating: 0, count: cap)
        let actualBytes = proc_listallpids(&pids, Int32(cap * MemoryLayout<pid_t>.stride))
        guard actualBytes > 0 else { return }
        let count = min(cap, Int(actualBytes))

        var newCpuNs: [Int32: UInt64] = [:]
        newCpuNs.reserveCapacity(count)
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
            if cpuPct < 0.2 && memMb < 32.0 { continue }

            let nlen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let pname = nlen > 0 ? ccharsToString(nameBuf) : "pid-\(pid)"
            items.append(BSKTopProcess(pid: pid, name: pname, cpu_pct: cpuPct, mem_mb: memMb))
        }

        prevProcCpuNs = newCpuNs
        prevProcTime = now

        t.top_cpu_procs = Array(items.sorted { $0.cpu_pct > $1.cpu_pct }.prefix(6))
        t.top_mem_procs = Array(items.sorted { $0.mem_mb > $1.mem_mb }.prefix(6))
    }
}

/// Sample native macOS hardware telemetry as JSON (`bsk_read_result` retrieves the bytes).
@_cdecl("bsk_sys_telemetry_json")
public func bsk_sys_telemetry_json() -> UInt64 {
    autoreleasepool {
        let data = BSKTelemetrySampler.shared.sampleJSON()
        MainActor.assumeIsolated {
            BSKHost.shared.lastResultData = data
        }
        return UInt64(data.count)
    }
}
