import Foundation

/// 宽松 JSON 取值工具：车厂返回的字段名有多套别名，且数值有时是字符串、有时是数字，
/// 这里统一按「候选键 + 类型兜底」的方式读，取值逻辑对齐反编译源码 Y2/x0.smali 里的 fallback 链。
enum JK {

    /// 剥掉外层信封，并把常见的嵌套层摊平（对应原版 L3/a->p）
    static func payload(_ json: [String: Any]) -> [String: Any] {
        var base = (json["data"] as? [String: Any]) ?? json
        for key in ["carCondition", "carData", "condition", "detail", "carInfo"] {
            if let nested = base[key] as? [String: Any] {
                base = base.merging(nested) { current, _ in current }
            }
        }
        return base
    }

    static func sub(_ d: [String: Any], _ key: String) -> [String: Any] {
        (d[key] as? [String: Any]) ?? [:]
    }

    static func str(_ d: [String: Any], _ keys: [String]) -> String? {
        for k in keys {
            if let v = d[k] as? String, !v.isEmpty { return v }
            if let v = d[k] as? Int { return String(v) }
            if let v = d[k] as? Double { return trimNumber(v) }
        }
        return nil
    }

    static func int(_ d: [String: Any], _ keys: [String]) -> Int? {
        for k in keys {
            if let v = d[k] as? Int { return v }
            if let v = d[k] as? Bool { return v ? 1 : 0 }
            if let v = d[k] as? Double, v.isFinite { return Int(v.rounded()) }
            if let v = d[k] as? String, let n = Double(v) { return Int(n.rounded()) }
        }
        return nil
    }

    static func dbl(_ d: [String: Any], _ keys: [String]) -> Double? {
        for k in keys {
            if let v = d[k] as? Double, v.isFinite { return v }
            if let v = d[k] as? Int { return Double(v) }
            if let v = d[k] as? String, let n = Double(v) { return n }
        }
        return nil
    }

    static func bool(_ d: [String: Any], _ keys: [String]) -> Bool? {
        for k in keys {
            if let v = d[k] as? Bool { return v }
            if let v = d[k] as? Int { return v != 0 }
            if let v = d[k] as? String {
                switch v.lowercased() {
                case "true", "1", "on", "yes": return true
                case "false", "0", "off", "no": return false
                default: break
                }
            }
        }
        return nil
    }

    /// 在任意层级里找出「一批含 vin/carId 的字典」，用作车辆列表
    static func carDicts(in any: Any, depth: Int = 0) -> [[String: Any]] {
        guard depth < 8 else { return [] }
        if let list = any as? [[String: Any]] {
            let hits = list.filter { $0["vin"] != nil || $0["VIN"] != nil || $0["carId"] != nil }
            if !hits.isEmpty { return hits }
            for item in list {
                let found = carDicts(in: item, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        if let dict = any as? [String: Any] {
            if dict["vin"] != nil && dict["carId"] != nil { return [dict] }
            for value in dict.values {
                let found = carDicts(in: value, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    /// 找出「一批带 vin 的字典」，用于 current/user 里的 vehicleUserRelations
    static func listWithVin(in any: Any, depth: Int = 0) -> [[String: Any]] {
        guard depth < 8 else { return [] }
        if let list = any as? [[String: Any]] {
            let hits = list.filter { $0["vin"] != nil }
            if !hits.isEmpty { return hits }
            for item in list {
                let found = listWithVin(in: item, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        if let dict = any as? [String: Any] {
            for value in dict.values {
                let found = listWithVin(in: value, depth: depth + 1)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    /// 打印成可读 JSON，供调试页展示
    static func pretty(_ any: Any, limit: Int = 6000) -> String {
        guard JSONSerialization.isValidJSONObject(any),
              let data = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: any)
        }
        return text.count > limit ? String(text.prefix(limit)) + "\n…（已截断）" : text
    }

    static func trimNumber(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}
