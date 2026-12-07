import Foundation

struct PatchError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum MachSDK {
    static let target: UInt32 = 0x001B0100 // 27.1.0
    static func read(_ data: Data, _ i: Int) throws -> UInt32 {
        guard i >= 0, i <= data.count - 4 else { throw PatchError("Mach-O 数据不完整") }
        return UInt32(data[i]) | UInt32(data[i+1]) << 8 | UInt32(data[i+2]) << 16 | UInt32(data[i+3]) << 24
    }
    static func version(_ n: UInt32) -> String {
        "\(n >> 16).\((n >> 8) & 255).\(n & 255)"
    }
    static func patch(_ input: Data) throws -> (Data, UInt32, UInt32) {
        guard input.count >= 32, try read(input, 0) == 0xfeedfacf,
              try read(input, 4) == 0x0100000c, try read(input, 12) == 2 else {
            throw PatchError("测试版仅支持单架构 ARM64/ARM64e iOS 主程序")
        }
        let count = Int(try read(input, 16))
        let bytes = Int(try read(input, 20))
        guard count > 0, count <= 8192, bytes <= input.count - 32 else { throw PatchError("Mach-O 加载命令无效") }
        var pos = 32
        let end = 32 + bytes
        var sdkOffset: Int?
        for _ in 0..<count {
            guard pos <= end - 8 else { throw PatchError("加载命令越界") }
            let cmd = try read(input, pos)
            let size = Int(try read(input, pos+4))
            guard size >= 8, size % 8 == 0, size <= end - pos else { throw PatchError("加载命令长度无效") }
            if cmd == 0x21 || cmd == 0x2c {
                guard size >= 20, try read(input, pos+16) == 0 else {
                    throw PatchError("拒绝处理加密可执行文件")
                }
            }
            if cmd == 0x32 {
                guard size >= 24, sdkOffset == nil, try read(input, pos+8) == 2 else {
                    throw PatchError("仅支持有效的 iOS 设备 SDK 记录")
                }
                let tools = Int(try read(input, pos+20))
                guard tools <= (size - 24) / 8 else { throw PatchError("SDK 命令无效") }
                let minimum = try read(input, pos+12)
                let sdk = try read(input, pos+16)
                guard sdk >= minimum, sdk > 0 else { throw PatchError("原始 SDK 记录无效") }
                sdkOffset = pos+16
            }
            pos += size
        }
        guard pos == end, let offset = sdkOffset else { throw PatchError("未找到可修改的 iOS SDK 记录") }
        let old = try read(input, offset)
        let new = max(old, target)
        var output = input
        for i in 0..<4 { output[offset+i] = UInt8(truncatingIfNeeded: new >> (8*i)) }
        return (output, old, new)
    }
}
