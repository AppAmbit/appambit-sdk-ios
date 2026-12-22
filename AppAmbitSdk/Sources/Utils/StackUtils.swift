import Foundation
import Darwin

enum StackUtils {

    struct Frame {
        let module: String
        let symbol: String

        var className: String? { StackUtils.className(of: self) }
    }

    private static let sdkSymbolPrefix = "$s8AppAmbit"

    private static let frameRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^\s*\d+\s+(\S+)\s+0x[0-9a-fA-F]+\s+(.+?)(?:\s+\+\s+\d+)?\s*$"#)
    }()

    // Call synchronously from the public entry point, before any queue hop.
    static func callerStack() -> [String] {
        dropLeadingSdkFrames(Thread.callStackSymbols)
    }

    // Bounded: on a stack overflow Thread.callStackSymbols would walk tens of thousands of frames.
    static func boundedCurrentStack(maxFrames: Int = 256) -> [String] {
        var buffer = [UnsafeMutableRawPointer?](repeating: nil, count: maxFrames)
        let count = backtrace(&buffer, Int32(maxFrames))
        guard count > 0, let symbols = backtrace_symbols(&buffer, count) else { return [] }
        defer { free(symbols) }
        return (0..<Int(count)).compactMap { symbols[$0].map { String(cString: $0) } }
    }

    static func dropLeadingSdkFrames(_ frames: [String]) -> [String] {
        guard let firstOutside = frames.firstIndex(where: { !isSdkFrame($0) }) else { return frames }
        return Array(frames[firstOutside...])
    }

    static func parse(_ line: String) -> Frame? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = frameRegex.firstMatch(in: line, range: range),
              let moduleRange = Range(match.range(at: 1), in: line),
              let symbolRange = Range(match.range(at: 2), in: line) else { return nil }
        return Frame(module: String(line[moduleRange]), symbol: String(line[symbolRange]))
    }

    static func isSdkFrame(_ line: String) -> Bool {
        guard let frame = parse(line) else { return false }
        return frame.symbol.hasPrefix(sdkSymbolPrefix) || frame.module.hasPrefix("AppAmbit_-")
    }

    static func firstAppFrame(_ frames: [String]) -> Frame? {
        frames.lazy
            .filter { !isSdkFrame($0) }
            .compactMap(parse)
            .first { !isSystemModule($0.module) }
    }

    private static func className(of frame: Frame) -> String? {
        let symbol = frame.symbol
        if symbol.hasPrefix("-[") || symbol.hasPrefix("+[") {
            let body = symbol.dropFirst(2)
            let end = body.firstIndex(where: { $0 == " " || $0 == "(" }) ?? body.endIndex
            return String(body[..<end])
        }
        guard let demangled = demangle(symbol) else { return nil }
        var path = demangled
        if let range = path.range(of: " in ", options: .backwards) { path = String(path[range.upperBound...]) }
        for prefix in ["static ", "@objc ", "merged ", "partial apply for "] where path.hasPrefix(prefix) {
            path = String(path.dropFirst(prefix.count))
        }
        if let paren = path.firstIndex(of: "(") { path = String(path[..<paren]) }
        var components = path.split(separator: ".").map(String.init)
        guard components.count >= 2 else { return nil }
        components.removeLast()
        return components.joined(separator: ".")
    }

    private static func isSystemModule(_ module: String) -> Bool {
        let prefixes = ["lib", "Foundation", "CoreFoundation", "UIKit", "SwiftUI", "GraphicsServices",
                        "dyld", "???", "AttributeGraph", "QuartzCore", "CFNetwork"]
        return prefixes.contains { module.hasPrefix($0) }
    }

    private typealias SwiftDemangle = @convention(c) (
        UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32
    ) -> UnsafeMutablePointer<CChar>?

    private static let swiftDemangle: SwiftDemangle? = {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "swift_demangle") else { return nil }
        return unsafeBitCast(sym, to: SwiftDemangle.self)
    }()

    private static func demangle(_ symbol: String) -> String? {
        guard symbol.hasPrefix("$s") || symbol.hasPrefix("_$s"), let swiftDemangle else { return nil }
        return symbol.withCString { cString in
            guard let result = swiftDemangle(cString, strlen(cString), nil, nil, 0) else { return nil }
            defer { free(result) }
            return String(cString: result)
        }
    }
}
