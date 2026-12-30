import Foundation
import IOKit

/// GPU-Auslastung und Arbeitsspeicher dieses Macs, ohne root und ohne Zusatzprogramme.
public struct SystemMetrics: Codable, Sendable, Equatable {
    /// GPU-Auslastung (0…1), falls der Treiber sie meldet.
    public let gpuUsage: Double?
    public let ramUsed: Int64?
    public let ramTotal: Int64

    public static func read() -> SystemMetrics {
        SystemMetrics(gpuUsage: gpuUsage(), ramUsed: usedMemory(),
                      ramTotal: Int64(ProcessInfo.processInfo.physicalMemory))
    }

    private static func gpuUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let property = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                           kCFAllocatorDefault, 0)
            if let values = property?.takeRetainedValue() as? [String: Any],
               let percent = values["Device Utilization %"] as? Int {
                return min(1, max(0, Double(percent) / 100))
            }
        }
        return nil
    }

    private static let hostPort = mach_host_self()

    /// Entspricht „Verwendeter Speicher“ der Aktivitätsanzeige: App-Speicher + reserviert + komprimiert.
    private static func usedMemory() -> Int64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let pages = app + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        return pages * Int64(sysconf(_SC_PAGESIZE))
    }
}
