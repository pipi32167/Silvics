import Foundation

/// 造一份「只有 name 表」的最小 sfnt 字体文件。
///
/// `scripts/install-fonts.sh` 是按 sfnt 偏移表读 name 表来认字体族与字重的，
/// 所以夹具必须有真的表目录与真的 name 表；随便写几个 ASCII 字节过不了。
/// 这样的文件当然不是能渲染的字体，用途只有两件：脚本判定 + 报告解析。
enum FontFixture {
    struct NameEntry {
        var nameID: UInt16
        var text: String
        var platform: UInt16 = 3
        var encoding: UInt16 = 1
        var language: UInt16 = 0x0409

        static func family(_ text: String, platform: UInt16 = 3) -> NameEntry {
            NameEntry(nameID: 1, text: text, platform: platform, encoding: platform == 3 ? 1 : 0,
                      language: platform == 3 ? 0x0409 : 0)
        }

        static func subfamily(_ text: String, platform: UInt16 = 3) -> NameEntry {
            NameEntry(nameID: 2, text: text, platform: platform, encoding: platform == 3 ? 1 : 0,
                      language: platform == 3 ? 0x0409 : 0)
        }

        static func fullName(_ text: String, platform: UInt16 = 3) -> NameEntry {
            NameEntry(nameID: 4, text: text, platform: platform, encoding: platform == 3 ? 1 : 0,
                      language: platform == 3 ? 0x0409 : 0)
        }

        static func postscript(_ text: String, platform: UInt16 = 3) -> NameEntry {
            NameEntry(nameID: 6, text: text, platform: platform, encoding: platform == 3 ? 1 : 0,
                      language: platform == 3 ? 0x0409 : 0)
        }

        /// 排版族名（nameID 16）。中文字体常把它写成简繁两套。
        static func typographicFamily(_ text: String, platform: UInt16 = 3) -> NameEntry {
            NameEntry(nameID: 16, text: text, platform: platform, encoding: platform == 3 ? 1 : 0,
                      language: platform == 3 ? 0x0409 : 0)
        }
    }

    /// 一个常见组合：family / subfamily / full name / PostScript 四条记录。
    static func standard(
        family: String,
        postscript: String,
        weight: String = "Regular",
        extra: [NameEntry] = [],
        platform: UInt16 = 3
    ) -> [NameEntry] {
        [
            .family(family, platform: platform),
            .subfamily(weight, platform: platform),
            .fullName("\(family) \(weight)", platform: platform),
            .postscript(postscript, platform: platform),
        ] + extra
    }

    static func font(_ entries: [NameEntry], padding: Int = 0) -> Data {
        let table = nameTable(entries)
        var data = Data()
        data.appendUInt32(0x0001_0000)      // sfnt version
        data.appendUInt16(1)                // numTables
        data.appendUInt16(16)               // searchRange
        data.appendUInt16(0)                // entrySelector
        data.appendUInt16(0)                // rangeShift
        data.append(contentsOf: Array("name".utf8))
        data.appendUInt32(0)                // checksum（脚本不校验）
        data.appendUInt32(12 + 16)          // 表偏移：头 12 字节 + 一条 16 字节记录
        data.appendUInt32(UInt32(table.count))
        data.append(table)
        if padding > 0 { data.append(Data(count: padding)) }
        return data
    }

    /// 字体集合（ttcf）：一个 face，偏移 16。
    static func collection(_ entries: [NameEntry], padding: Int = 0) -> Data {
        let table = nameTable(entries)
        var data = Data()
        data.append(contentsOf: Array("ttcf".utf8))
        data.appendUInt32(0x0001_0000)
        data.appendUInt32(1)                // numFonts
        data.appendUInt32(16)               // 第一个 face 的偏移
        data.appendUInt32(0x0001_0000)
        data.appendUInt16(1)
        data.appendUInt16(16)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.append(contentsOf: Array("name".utf8))
        data.appendUInt32(0)
        data.appendUInt32(16 + 12 + 16)
        data.appendUInt32(UInt32(table.count))
        data.append(table)
        if padding > 0 { data.append(Data(count: padding)) }
        return data
    }

    /// 一个只存不压（store 方法）的 zip。
    ///
    /// 系统的 `/usr/bin/zip` 会把绝对路径前的 `/` 去掉，造不出 `../evil.ttf`、`/etc/evil.ttf` 这类边界条目，
    /// 所以字节自己写：本地文件头 + 数据 + 中央目录 + 结尾记录，CRC 是真算的（`unzip` 会校验）。
    static func zip(_ entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(out.count)

            out.appendLE32(0x0403_4b50)             // 本地文件头签名
            out.appendLE16(20)                      // 解压所需版本
            out.appendLE16(0)                       // 标志位
            out.appendLE16(0)                       // 压缩方法：store
            out.appendLE16(0)                       // 修改时间
            out.appendLE16(0x5021)                  // 修改日期：2020-01-01
            out.appendLE32(crc)
            out.appendLE32(UInt32(entry.data.count))
            out.appendLE32(UInt32(entry.data.count))
            out.appendLE16(UInt16(name.count))
            out.appendLE16(0)                       // extra 长度
            out.append(name)
            out.append(entry.data)

            central.appendLE32(0x0201_4b50)         // 中央目录签名
            central.appendLE16(20)                  // 制作版本
            central.appendLE16(20)                  // 解压所需版本
            central.appendLE16(0)
            central.appendLE16(0)
            central.appendLE16(0)
            central.appendLE16(0x5021)
            central.appendLE32(crc)
            central.appendLE32(UInt32(entry.data.count))
            central.appendLE32(UInt32(entry.data.count))
            central.appendLE16(UInt16(name.count))
            central.appendLE16(0)
            central.appendLE16(0)                   // 注释长度
            central.appendLE16(0)                   // 起始磁盘号
            central.appendLE16(0)                   // 内部属性
            central.appendLE32(0)                   // 外部属性
            central.appendLE32(offset)
            central.append(name)
        }

        let centralOffset = UInt32(out.count)
        out.append(central)
        out.appendLE32(0x0605_4b50)                 // 中央目录结尾
        out.appendLE16(0)
        out.appendLE16(0)
        out.appendLE16(UInt16(entries.count))
        out.appendLE16(UInt16(entries.count))
        out.appendLE32(UInt32(central.count))
        out.appendLE32(centralOffset)
        out.appendLE16(0)
        return out
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (0xedb8_8320 ^ (crc >> 1)) : (crc >> 1)
            }
        }
        return crc ^ 0xffff_ffff
    }

    static func nameTable(_ entries: [NameEntry]) -> Data {
        struct Encoded {
            var entry: NameEntry
            var data: Data
            var offset: Int
        }
        var encoded: [Encoded] = []
        var strings = Data()
        for entry in entries {
            let data: Data
            switch entry.platform {
            case 3:
                data = utf16BE(entry.text)
            default:
                data = Data(entry.text.utf8)   // 平台 1：夹具只放 ASCII，Mac Roman 与 ASCII 一致
            }
            encoded.append(Encoded(entry: entry, data: data, offset: strings.count))
            strings.append(data)
        }
        let header = Data()
        var table = header
        table.appendUInt16(0)                              // format
        table.appendUInt16(UInt16(encoded.count))          // count
        table.appendUInt16(UInt16(6 + 12 * encoded.count)) // stringOffset
        for item in encoded {
            table.appendUInt16(item.entry.platform)
            table.appendUInt16(item.entry.encoding)
            table.appendUInt16(item.entry.language)
            table.appendUInt16(item.entry.nameID)
            table.appendUInt16(UInt16(item.data.count))
            table.appendUInt16(UInt16(item.offset))
        }
        table.append(strings)
        return table
    }

    static func utf16BE(_ text: String) -> Data {
        var data = Data()
        for unit in text.utf16 {
            data.append(UInt8(unit >> 8))
            data.append(UInt8(unit & 0xff))
        }
        return data
    }
}

private extension Data {
    /// sfnt 是大端。
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xff))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }

    /// zip 是小端：签名与所有整数字段都要按小端写，写反了 `unzip` 连目录都找不到。
    mutating func appendLE16(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8(value >> 8))
    }

    mutating func appendLE32(_ value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }
}
