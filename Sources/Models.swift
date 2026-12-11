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

/// 车辆实时状态。全部为可选值：接口没返回的字段显示「—」，不再用假数据占位。
struct VehicleState {
    var carId: String = ""
    var vin: String = ""

    var soc: Int?               // 电量 %
    var rangeKm: Int?           // 纯电续航 km
    var fuelPercent: Int?       // 油量 %
    var fuelLiter: Double?      // 油量 L
    var fuelRangeKm: Int?       // 油续航 km

    var locked: Bool?           // 车门锁
    var acOn: Bool?             // 空调开关
    var acTemp: Int?            // 设定温度
    var acWind: Int?            // 风量档位

    var totalKm: Int?           // 总里程
    var charging: Bool?         // 是否充电中
    var chargeStatus: Int?      // 原始充电状态码

    var lat: Double?
    var lng: Double?
    var address: String?

    var lastSync: Date?
}

/// 车辆列表项
struct CarSummary: Identifiable, Hashable {
    var id: String { carId.isEmpty ? vin : carId }
    var carId: String
    var vin: String
    var name: String
    var series: String
    var plate: String
    var isNev: Bool

    init?(json: [String: Any]) {
        let carId = JK.str(json, ["carId", "id", "car_id", "vehicleId"]) ?? ""
        let vin = JK.str(json, ["vin", "VIN"]) ?? ""
        guard !vin.isEmpty || !carId.isEmpty else { return nil }
        self.carId = carId
        self.vin = vin
        self.name = JK.str(json, ["carName", "nickName", "nickname", "name"]) ?? "我的车辆"
        self.series = JK.str(json, ["seriesName", "series"]) ?? ""
        self.plate = JK.str(json, ["plate", "plateNumber", "carPlate"]) ?? ""
        let nev = JK.str(json, ["isNev", "nev"]) ?? "0"
        self.isNev = nev == "1" || nev.lowercased() == "true"
    }
}
