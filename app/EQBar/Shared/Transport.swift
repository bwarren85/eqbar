/// How the panel shows a device's transport, from the identifier hw.rs reports ("usb",
/// "bluetooth"…). AirPods and headphones both arrive as "bluetooth", so the symbol also looks at
/// the device's name.
enum Transport {
    static func label(_ transport: String) -> String {
        switch transport {
        case "builtin": "Built-in"
        case "usb": "USB"
        case "bluetooth": "Bluetooth"
        case "hdmi": "HDMI"
        case "displayport": "DisplayPort"
        case "airplay": "AirPlay"
        case "thunderbolt": "Thunderbolt"
        case "pci": "PCI"
        case "firewire": "FireWire"
        case "avb": "AVB"
        case "aggregate": "Aggregate"
        case "virtual": "Virtual"
        default: "Other"
        }
    }

    static func symbol(_ transport: String, deviceName: String) -> String {
        let name = deviceName.lowercased()
        if name.contains("airpods max") { return "airpods.max" }
        // Pro 2 and Pro 3 share the name; the Pro 3 symbol (macOS 27) is the one owned here.
        if name.contains("airpods pro") { return "airpods.pro.gen3" }
        // Plain "airpods" draws the first, wired-looking generation.
        if name.contains("airpods") { return "airpods.gen4" }
        if name.contains("headphone") || name.contains("buds") { return "headphones" }
        switch transport {
        case "builtin": return "laptopcomputer"
        case "bluetooth": return "headphones"
        case "hdmi", "displayport": return "tv"
        case "airplay": return "airplayaudio"
        default: return "hifispeaker.fill"
        }
    }
}
