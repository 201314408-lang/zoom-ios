import Foundation

enum MainTab: Int, CaseIterable, Identifiable {
    case car, energy, profile
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .car: return "车辆"
        case .energy: return "能量"
        case .profile: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .car: return "car.side.fill"
        case .energy: return "bolt.fill"
        case .profile: return "person.fill"
        }
    }
}

/// 车辆实时状态。字段接真实接口前先用本地默认值占位。
struct CarState: Equatable {
    var vin: String = ""
    var soc: Int = 78
    var rangeKm: Int = 119
    var fuelLiter: Double = 17
    var fuelRangeKm: Int = 301
    var locked: Bool = true
    var acOn: Bool = false
    var acTemp: Int = 24
    var totalKm: Int = 1108
    var lastSync: String = "--:--"
    var tirePressure: Int = 269
    var location: String = "定位中"
}

/// 车辆列表项，宽松解析用
struct CarSummary: Identifiable {
    let id = UUID()
    var vin: String
    var nickname: String

    init?(json: [String: Any]) {
        let vin = (json["vin"] as? String)
            ?? (json["VIN"] as? String)
            ?? ""
        guard !vin.isEmpty else { return nil }
        self.vin = vin
        self.nickname = (json["nickName"] as? String)
            ?? (json["nickname"] as? String)
            ?? (json["carName"] as? String)
            ?? "我的车辆"
    }
}
