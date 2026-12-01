import CoreGraphics
import Foundation
import IOKit

private let viewportKey = "X2G2TouchViewport" as CFString

// Read the live mirror geometry; 3:2 is the internal panel's physical aspect.
private func viewport() -> UInt32 {
    var displays = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success,
          let panel = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
          CGDisplayIsInMirrorSet(panel) != 0 else { return 0 }

    let bounds = CGDisplayBounds(panel)
    guard bounds.width > 0, bounds.height > 0 else { return 0 }
    let turns = Int((CGDisplayRotation(panel) / 90).rounded())
    let panelAspect = turns.isMultiple(of: 2) ? 3.0 / 2.0 : 2.0 / 3.0
    let imageAspect = bounds.width / bounds.height
    let horizontal = imageAspect < panelAspect
    let fraction = horizontal ? imageAspect / panelAspect : panelAspect / imageAspect
    guard fraction >= 0.5, fraction < 0.999 else { return 0 }
    return UInt32((fraction * 65536).rounded()) | (horizontal ? 1 << 17 : 0)
}

private func updateTouchViewport() {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault,
        IOServiceMatching("VoodooI2CTouchscreenHIDEventDriver"), &iterator) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(iterator) }

    let desired = viewport()
    while true {
        let service = IOIteratorNext(iterator)
        if service == 0 { break }
        defer { IOObjectRelease(service) }
        let current = IORegistryEntryCreateCFProperty(service, viewportKey, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber
        guard (current?.uint32Value ?? 0) != desired else { continue }
        let result = IORegistryEntrySetCFProperty(service, viewportKey, NSNumber(value: desired))
        if result != KERN_SUCCESS {
            NSLog("FBDisplayHelper: viewport update failed: %08x", UInt32(bitPattern: result))
        }
    }
}

updateTouchViewport()
let timer = Timer(timeInterval: 1, repeats: true) { _ in updateTouchViewport() }
RunLoop.main.add(timer, forMode: .common)
RunLoop.main.run()
